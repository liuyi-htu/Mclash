import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/main.dart';
import 'package:mclash/pages/home_page.dart';
import 'package:mclash/shared/glass_bottom_bar.dart';
import 'package:mclash/pages/proxy_panel_page.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/single_page_config.dart';
import 'package:mclash/shared/proxy_group_icon.dart';
import 'package:mclash/shared/mclash_refresh_indicator.dart';

class _Controller extends HttpOverrides {
  final writes = <Map<String, Object>>[];
  int proxyReads = 0;
  bool includeGlobalGroup = false;
  String? configuredGroupIcon;
  String runtimeConfig = '';
  String savedDelays = '{}';
  int measuredDelay = 50;
  late final group = Completer<void>();
  int groupCalls = 0;
  int nodeCalls = 0;
  bool includeSiblingGroup = false;
  bool singlePageFixture = false;

  static const singlePageProfile = """
# Mclash 手动节点: ["Node A"]
proxies:
- {name: Node A, type: http, server: a.example, port: 8080}
- {name: Node B, type: http, server: b.example, port: 8080}
- {name: Node C, type: http, server: c.example, port: 8080}
proxy-groups:
- {name: 🌍 国外, type: select, proxies: [Node A, Node B, Node C]}
rules: [MATCH,DIRECT]
""";

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  Map<String, Object> respond(String method, Uri url, String body) {
    if (method == 'PATCH' || method == 'PUT') {
      writes
          .add({'method': method, 'path': url.path, 'body': jsonDecode(body)});
      return {};
    }
    if (url.path == '/configs') return {'mode': 'rule'};
    if (url.path == '/proxies') {
      proxyReads++;
      return {
        'proxies': {
          'Node A': {
            'type': 'VMess',
            'server': 'exit.example',
            'port': 443,
            'dialer-proxy': 'Front',
            'uuid': 'private-credential'
          },
          'Node B': {'type': 'Http', 'server': 'other.example', 'port': 80},
          'Front': {'type': 'Socks5'},
          if (includeGlobalGroup)
            'GLOBAL': {
              'type': 'Selector',
              'now': 'Node A',
              'all': ['Node A', 'Node B'],
            },
          if (includeSiblingGroup)
            'Other group': {
              'type': 'Selector',
              'now': 'Node B',
              'all': ['Node A', 'Node B'],
              'icon':
                  'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGM4oRHwHwAFPAJA8rL+IgAAAABJRU5ErkJggg==',
            },
          if (singlePageFixture) ...{
            '🌍 国外': {
              'type': 'Selector',
              'now': 'Node A',
              'all': ['Node A', 'Node B', 'Node C'],
            },
          },
          'Test group': {
            'type': 'Selector',
            if (configuredGroupIcon case final icon?) 'icon': icon,
            'now': 'Node A',
            'all': ['Node A', 'Node B'],
          },
        },
      };
    }
    if (url.path.endsWith('/delay')) return {'delay': measuredDelay};
    return {};
  }
}

class _Client extends Fake implements HttpClient {
  _Client(this.controller);
  final _Controller controller;
  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  set findProxy(String Function(Uri)? callback) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(controller, method, url);
  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {
  final values = <String, Object>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value;
  }

  @override
  set contentType(ContentType? type) {}
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.controller, this.method, this.url);
  final _Controller controller;
  @override
  final String method;
  final Uri url;
  final body = StringBuffer();
  @override
  final _Headers headers = _Headers();
  @override
  void write(Object? value) => body.write(value);
  @override
  Future<HttpClientResponse> close() async {
    expect(url.host, '127.0.0.1');
    expect(url.port, 9191);
    expect(headers.values[HttpHeaders.authorizationHeader],
        'Bearer runtime-test-secret');
    if (url.path.startsWith('/group/') && url.path.endsWith('/delay')) {
      controller.groupCalls++;
      await controller.group.future;
      return _Response({'Node A': 77, 'Node B': 85, 'Node C': 321});
    }
    if (url.path.endsWith('/delay')) controller.nodeCalls++;
    return _Response(controller.respond(method, url, body.toString()));
  }
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.data);
  final Map<String, Object> data;
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream.value(utf8.encode(jsonEncode(data))).listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const channel = MethodChannel('mclash/native');
  late _Controller controller;
  HttpOverrides? previous;
  var running = true;
  var trafficReads = 0;
  var statusReads = 0;

  final dispatcher =
      TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher;
  setUp(() {
    dispatcher.localesTestValue = [const Locale('zh', 'CN')];
    running = true;
    trafficReads = statusReads = 0;
    previous = HttpOverrides.current;
    controller = _Controller();
    HttpOverrides.global = controller;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setDelayResults') {
        controller.savedDelays = call.arguments['json'];
      }
      if (call.method == 'getTrafficStats') trafficReads++;
      if (call.method == 'getProxyStatus') statusReads++;
      return switch (call.method) {
        'getRunningCoreConnectionSettings' => {
            'controller': '0.0.0.0:9191',
            'secret': 'runtime-test-secret',
            'mixedPort': 7892
          },
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => false,
        'getConfigInfo' => <String, Object?>{'exists': true},
        'getConfigs' => [
            if (controller.singlePageFixture)
              {
                'id': 'example',
                'name': 'Test airport',
                'type': 'subscription',
                'active': true,
                'exists': true,
                'url': 'https://airport.example/sub',
                'subscriptionUserInfo':
                    'upload=0; download=1024; total=4096; expire=0',
              },
          ],
        'getConfigContent' => _Controller.singlePageProfile,
        'prepareVpn' => true,
        'start' => (() {
            running = true;
            return null;
          })(),
        'getProxyStatus' => running ? 'running' : 'stopped',
        'isRunning' => running,
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        'getDelayResults' => controller.savedDelays,
        'getProxyGroupOrder' => <String>[],
        'getRuntimeConfigContent' => controller.runtimeConfig,
        _ => null,
      };
    });
  });

  tearDown(() {
    dispatcher.clearLocalesTestValue();
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
      'switching node joins its running group probe without locking selection',
      (tester) async {
    controller.singlePageFixture = true;
    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(AppearanceScope(
      controller: appearance,
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        theme: appearance.themeFor(Brightness.light),
        home: const HomePage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(PulseBottomBar), findsNothing);
    expect(find.text('Node A'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('single-page-category-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('single-page-more-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试当前组延迟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(controller.groupCalls, 1);
    await tester.tap(find.text('Node C'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(controller.writes.last['body'], {'name': 'Node C'});
    expect(controller.nodeCalls, 0);
    controller.group.complete();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 650));
    expect(find.text('321 ms'), findsOneWidget);
    expect(jsonDecode(controller.savedDelays)['results']['Node C'], 321);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'old group result after stop and restart cannot replace a newer probe',
      (tester) async {
    controller.singlePageFixture = true;
    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    Future<void> show(bool enabled) async {
      running = enabled;
      await tester.pumpWidget(AppearanceScope(
        controller: appearance,
        child: MaterialApp(
            home: ProxyPanelPage(
          proxyRunning: enabled,
          onSinglePageToggle: () {},
          singlePageSettings: const SizedBox(),
          singlePage: SinglePageConfig(
            profileId: 'example',
            categories: const [
              SinglePageCategory(
                  index: 0, label: 'test', nodes: ['Node A', 'Node C'])
            ],
            addButton: const SizedBox(),
            management: const [],
            onRefresh: () async {},
            groupMembers: const {
              '🌍 国外': {'Node A', 'Node C'}
            },
          ),
        )),
      ));
      await tester.pumpAndSettle();
    }

    await show(true);
    await tester.tap(find.byKey(const ValueKey('single-page-more-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试当前组延迟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.groupCalls, 1);
    await show(false);
    await show(true);
    await tester.tap(find.text('Node C'));
    await tester.pumpAndSettle();
    expect(controller.nodeCalls, 1);
    expect(find.text('50 ms'), findsOneWidget);
    controller.group.complete();
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pumpAndSettle();
    expect(find.text('50 ms'), findsOneWidget);
    expect(jsonDecode(controller.savedDelays)['results']['Node C'], 50);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'single page switches the real foreign selector and keeps node actions',
      (tester) async {
    controller.singlePageFixture = true;
    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(AppearanceScope(
      controller: appearance,
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        theme: appearance.themeFor(Brightness.light),
        home: const HomePage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(PulseBottomBar), findsNothing);
    expect(find.text('Node A'), findsOneWidget);
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    for (final label in ['修改 Host', '链式节点', '代理组管理', '规则管理', '查看当前运行配置']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('节点管理'), findsNothing);
    expect(find.text('修改配置名称'), findsNothing);
    final drawer = tester.state<ScaffoldState>(find.byType(Scaffold));
    drawer.closeDrawer();
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('添加配置'));
    await tester.pumpAndSettle();
    for (final label in ['添加节点', '扫描二维码', '从粘贴板导入', '添加机场配置']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('添加本地配置'), findsNothing);
    Navigator.of(tester.element(find.text('添加节点'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('single-page-category-1')));
    await tester.pumpAndSettle();
    expect(controller.writes, isEmpty);
    expect(find.textContaining('剩余流量'), findsOneWidget);
    expect(find.textContaining('到期时间'), findsOneWidget);
    expect(find.byTooltip('更新机场'), findsOneWidget);
    expect(find.text('Node A'), findsNothing);
    await tester.tap(find.text('Node C'));
    await tester.pumpAndSettle();
    expect(controller.writes.last, {
      'method': 'PUT',
      'path': Uri(pathSegments: ['', 'proxies', '🌍 国外']).path,
      'body': {'name': 'Node C'},
    });
    expect(find.text('50 ms'), findsOneWidget);

    final row = find.byKey(const ValueKey('single-page-node-Node C'));
    expect(find.descendant(of: row, matching: find.byTooltip('编辑')),
        findsOneWidget);
    expect(find.descendant(of: row, matching: find.byTooltip('复制节点链接')),
        findsOneWidget);
    expect(find.descendant(of: row, matching: find.byTooltip('删除')),
        findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('single page applies an offline selection after startup',
      (tester) async {
    controller.singlePageFixture = true;
    running = false;
    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(AppearanceScope(
      controller: appearance,
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        theme: appearance.themeFor(Brightness.light),
        home: const HomePage(),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('single-page-category-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Node C'));
    await tester.pumpAndSettle();
    expect(controller.writes, isEmpty);
    await tester.tap(find.byKey(const ValueKey('single-page-service-toggle')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.writes.map((write) => write['body']), [
      {'name': 'Node C'},
    ]);
    expect(find.text('运行中'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'traffic samples only the running visible home tab and pauses in background',
      (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    expect(trafficReads, greaterThan(0));
    await tester.tap(find.text('代理'));
    await tester.pumpAndSettle();
    final panelReads = trafficReads;
    await tester.pump(const Duration(seconds: 4));
    expect(trafficReads, panelReads);
    // Status remains necessary on visible tabs for external stop / reconnect.
    final visibleStatusReads = statusReads;
    await tester.pump(const Duration(seconds: 1));
    expect(statusReads, greaterThan(visibleStatusReads));
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(trafficReads, greaterThan(panelReads));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    final backgroundTraffic = trafficReads;
    final backgroundStatus = statusReads;
    await tester.pump(const Duration(seconds: 10));
    expect(trafficReads, backgroundTraffic);
    expect(statusReads, backgroundStatus);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final resumedReads = trafficReads;
    await tester.pump(const Duration(seconds: 1));
    expect(trafficReads - resumedReads, 1); // no duplicate timer after resume
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a full page pauses home sampling and pop resumes one timer',
      (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    final navigator =
        tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Covered')))));
    await tester.pumpAndSettle();
    final coveredTraffic = trafficReads;
    final coveredStatus = statusReads;
    await tester.pump(const Duration(seconds: 10));
    expect(trafficReads, coveredTraffic);
    expect(statusReads, coveredStatus);
    navigator.pop();
    await tester.pumpAndSettle();
    final afterPop = trafficReads;
    await tester.pump(const Duration(seconds: 1));
    expect(trafficReads - afterPop, 1);
    running = false;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final stoppedReads = trafficReads;
    await tester.pump(const Duration(seconds: 3));
    expect(trafficReads, stoppedReads);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('single page skips traffic polling while keeping status checks',
      (tester) async {
    controller.singlePageFixture = true;
    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(AppearanceScope(
      controller: appearance,
      child: MaterialApp(
        locale: const Locale('zh', 'CN'),
        theme: appearance.themeFor(Brightness.light),
        home: const HomePage(),
      ),
    ));
    await tester.pumpAndSettle();
    final initialStatus = statusReads;
    trafficReads = 0;
    await tester.pump(const Duration(seconds: 3));
    expect(trafficReads, 0);
    expect(statusReads, greaterThan(initialStatus));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open panel follows an external stop and reconnect',
      (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    await tester.tap(find.text('代理'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        true);
    running = false;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        false);
    running = true;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        true);
    expect(find.text('Test group'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'expanded selector shows only one line for chain or selected node',
      (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: ProxyPanelPage(proxyRunning: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(find.text('SELECT · 1/2'), findsOneWidget);
    expect(find.text('Front → Node A'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Front → Node A')).maxLines, 1);
    expect(find.textContaining('服务器：'), findsNothing);
    expect(find.textContaining('来源：'), findsNothing);
    expect(find.textContaining('选择路径：'), findsNothing);
    expect(find.textContaining('private-credential'), findsNothing);
    await tester.tap(find.text('Node B').last);
    await tester.pumpAndSettle();
    expect(find.text('SELECT · 2/2'), findsOneWidget);
    expect(find.text('Front → Node A'), findsNothing);
    expect(
        find.descendant(of: find.byType(Dialog), matching: find.text('Node B')),
        findsNWidgets(2));
    expect(find.textContaining('服务器：'), findsNothing);
    expect(controller.writes.single['body'], {'name': 'Node B'});
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('phone group and node cards stay in two columns at large text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in [
      const Size(320, 640),
      const Size(390, 844),
      const Size(844, 390)
    ]) {
      tester.view.physicalSize = size;
      for (final scale in [1.0, 1.8]) {
        controller.includeGlobalGroup = true;
        await tester.pumpWidget(MaterialApp(
          key: UniqueKey(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const ProxyPanelPage(proxyRunning: true, proxyMode: 'global'),
        ));
        await tester.pumpAndSettle();
        final grid = tester.widget<SliverGrid>(find.byType(SliverGrid));
        expect(
            (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                .crossAxisCount,
            2);
        expect(tester.getTopLeft(find.text('GLOBAL')).dy,
            tester.getTopLeft(find.text('Test group')).dy);
        await tester.tap(find.text('Test group'));
        await tester.pumpAndSettle();
        final nodes = tester.widget<GridView>(find.byType(GridView));
        expect(
            (nodes.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                .crossAxisCount,
            2);
        final first = find.descendant(
            of: find.byType(GridView), matching: find.text('🔗 Node A'));
        final second = find.descendant(
            of: find.byType(GridView), matching: find.text('Node B'));
        expect(tester.widget<Text>(first).style!.fontWeight, FontWeight.normal);
        expect(
            tester.widget<Text>(second).style!.fontWeight, FontWeight.normal);
        final selectedSemantics = tester.widget<Semantics>(find
            .ancestor(
                of: first,
                matching: find.byWidgetPredicate(
                    (w) => w is Semantics && w.properties.selected != null))
            .first);
        final otherSemantics = tester.widget<Semantics>(find
            .ancestor(
                of: second,
                matching: find.byWidgetPredicate(
                    (w) => w is Semantics && w.properties.selected != null))
            .first);
        expect(selectedSemantics.properties.selected, isTrue);
        expect(otherSemantics.properties.selected, isFalse);
        expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
        expect(tester.getTopLeft(second).dx,
            greaterThan(tester.getTopLeft(first).dx));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    }
  });

  testWidgets(
      'proxy panel adapts to tablet rotation, split screen and large text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.5)),
        child: child!,
      ),
      home: const ProxyPanelPage(proxyRunning: true),
    ));
    await tester.pumpAndSettle();
    final groups = tester.widget<SliverGrid>(find.byType(SliverGrid));
    expect(
        (groups.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        greaterThan(2));
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Dialog)).width, greaterThan(520));
    var nodes = tester.widget<GridView>(find.byType(GridView));
    expect(
        (nodes.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        greaterThan(2));
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(800, 1200);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    nodes = tester.widget<GridView>(find.byType(GridView));
    expect(
        (nodes.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Node B').last);
    await tester.pumpAndSettle();
    expect(controller.writes.last['body'], {'name': 'Node B'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('running proxy can switch global, direct and rule modes',
      (tester) async {
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    for (final label in ['全局', '直连', '规则']) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }
    expect(controller.writes, [
      {
        'method': 'PATCH',
        'path': '/configs',
        'body': {'mode': 'global'}
      },
      {
        'method': 'PATCH',
        'path': '/configs',
        'body': {'mode': 'direct'}
      },
      {
        'method': 'PATCH',
        'path': '/configs',
        'body': {'mode': 'rule'}
      },
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('startup fetches the hidden panel once per proxy run',
      (tester) async {
    running = false;
    await tester
        .pumpWidget(const MclashApp(initialStyle: InterfaceStyle.mclash));
    await tester.pumpAndSettle();
    expect(controller.proxyReads, 0);
    expect(find.byType(ProxyPanelPage), findsNothing);

    Future<void> pollStatus() async {
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    }

    running = true;
    await pollStatus();
    expect(find.byType(ProxyPanelPage), findsNothing);
    expect(controller.proxyReads, 1);

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('代理'));
      await tester.pumpAndSettle();
      expect(find.text('Test group'), findsOneWidget);
      expect(controller.proxyReads, 1);
      await tester.tap(find.text('首页'));
      await tester.pumpAndSettle();
    }

    running = false;
    await pollStatus();
    expect(controller.proxyReads, 1);
    running = true;
    await pollStatus();
    expect(controller.proxyReads, 2);
    await tester.tap(find.text('代理'));
    await tester.pumpAndSettle();
    expect(find.text('Test group'), findsOneWidget);
    expect(controller.proxyReads, 2);
    await tester
        .widget<MclashRefreshIndicator>(find.byType(MclashRefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(controller.proxyReads, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group card follows the original light and dark border',
      (tester) async {
    for (final brightness in Brightness.values) {
      final theme = buildPulseTheme(brightness,
          style: InterfaceStyle.mclash, seedColor: Colors.teal);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: const ProxyPanelPage(proxyRunning: true),
      ));
      await tester.pumpAndSettle();
      final cardInk = tester.widget<Ink>(
        find.ancestor(of: find.text('Test group'), matching: find.byType(Ink)),
      );
      final border = (cardInk.decoration! as BoxDecoration).border! as Border;
      expect(
        border.top,
        brightness == Brightness.dark
            ? BorderSide(color: theme.colorScheme.outlineVariant)
            : BorderSide(
                color: theme.colorScheme.primary.withValues(alpha: .18)),
      );
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('running proxy can select a node in a selector group',
      (tester) async {
    const icon = 'data:image/png;base64,'
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ZsAAAAASUVORK5CYII=';
    controller.configuredGroupIcon = icon;
    controller.runtimeConfig = '''
proxy-groups:
  - {name: Test group, mclash-icon-position: left}
  - {name: Other group, mclash-icon-position: right}
''';
    controller.includeSiblingGroup = true;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 900);
    await tester.pumpWidget(
        const MaterialApp(home: ProxyPanelPage(proxyRunning: true)));
    await tester.pumpAndSettle();
    final icons = find.byType(ProxyGroupIcon);
    expect(
        tester
            .widgetList<ProxyGroupIcon>(icons)
            .any((item) => item.source == icon),
        isTrue);
    expect(tester.widgetList<ProxyGroupIcon>(icons).map((item) => item.size),
        everyElement(40));
    expect(tester.widgetList<ProxyGroupIcon>(icons).map((item) => item.fit),
        everyElement(BoxFit.cover));
    final testIcon = find.byWidgetPredicate(
        (widget) => widget is ProxyGroupIcon && widget.source == icon);
    final otherIcon = find.byWidgetPredicate(
        (widget) => widget is ProxyGroupIcon && widget.source != icon);
    void expectPositions() {
      expect(tester.getCenter(testIcon).dx,
          lessThan(tester.getTopLeft(find.text('Test group').first).dx));
      expect(tester.getCenter(otherIcon).dx,
          greaterThan(tester.getCenter(find.text('Other group')).dx));
    }

    expectPositions();
    final images = find.descendant(of: icons, matching: find.byType(Image));
    final originalProviders =
        tester.widgetList<Image>(images).map((image) => image.image).toList();
    expect(originalProviders, hasLength(2));
    await tester.tap(find.text('Test group'));
    await tester.pumpAndSettle();
    expect(tester.widgetList<Image>(images).map((image) => image.image),
        orderedEquals(originalProviders));
    await tester.tap(find.text('Node B').last);
    await tester.pumpAndSettle();
    expect(tester.widgetList<Image>(images).map((image) => image.image),
        orderedEquals(originalProviders));
    tester.view.physicalSize = const Size(1000, 900);
    await tester.pumpAndSettle();
    expect(tester.widgetList<ProxyGroupIcon>(icons).map((item) => item.size),
        everyElement(24));
    expectPositions();
    expect(controller.writes, [
      {
        'method': 'PUT',
        'path': '/proxies/Test%20group',
        'body': {'name': 'Node B'}
      },
    ]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
