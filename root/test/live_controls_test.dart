import 'package:mclash/shared/pulse_dashboard.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/main.dart';
import 'package:mclash/pages/proxy_panel_page.dart';
import 'package:mclash/shared/proxy_group_icon.dart';

class _Controller extends HttpOverrides {
  final writes = <Map<String, Object>>[];
  int proxyReads = 0;
  String mode = 'rule';
  int failedModeReads = 0;
  bool failPersistence = false;
  bool includeGlobalGroup = false;
  String? configuredGroupIcon;
  String runtimeConfig = '';
  bool includeSiblingGroup = false;
  bool includeConfiguredGroup = true;
  Completer<Map<String, Object>>? pendingModeRead;
  Completer<Map<String, Object>>? pendingProxyRead;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);

  Map<String, Object> respond(String method, Uri url, String body) {
    if (method == 'PATCH' || method == 'PUT') {
      writes
          .add({'method': method, 'path': url.path, 'body': jsonDecode(body)});
      if (method == 'PATCH' && url.path == '/configs') {
        mode = (jsonDecode(body) as Map)['mode'] as String;
      }
      return {};
    }
    if (url.path == '/configs') {
      if (failedModeReads > 0) {
        failedModeReads--;
        throw const SocketException('controller not ready');
      }
      return {'mode': mode};
    }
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
          if (includeConfiguredGroup)
            'Test group': {
              'type': 'Selector',
              if (configuredGroupIcon case final icon?) 'icon': icon,
              'now': 'Node A',
              'all': ['Node A', 'Node B'],
            },
        },
      };
    }
    if (url.path.endsWith('/delay')) return {'delay': 50};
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
    if (method == 'GET' &&
        url.path == '/configs' &&
        controller.pendingModeRead != null) {
      return _Response(await controller.pendingModeRead!.future);
    }
    if (method == 'GET' &&
        url.path == '/proxies' &&
        controller.pendingProxyRead != null) {
      return _Response(await controller.pendingProxyRead!.future);
    }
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

Set<String> selectedMode(WidgetTester tester) {
  final mode =
      tester.widget<PulseModeControl>(find.byType(PulseModeControl)).mode;
  return mode == null ? {} : {mode};
}

void main() {
  const channel = MethodChannel('mclash/native');
  late _Controller controller;
  HttpOverrides? previous;
  var running = true;
  var failStop = false;
  final rememberedModes = <String>[];
  final nativeCalls = <String>[];

  setUp(() {
    running = true;
    failStop = false;
    rememberedModes.clear();
    nativeCalls.clear();
    previous = HttpOverrides.current;
    controller = _Controller();
    HttpOverrides.global = controller;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'stop' && failStop) {
        throw PlatformException(code: 'stop_failed', message: 'cleanup failed');
      }
      if (call.method == 'rememberProxyMode') {
        if (controller.failPersistence) throw StateError('storage unavailable');
        rememberedModes.add(call.arguments['mode'] as String);
      }
      return switch (call.method) {
        'getRunningCoreConnectionSettings' => {
            'controller': '0.0.0.0:9191',
            'secret': 'runtime-test-secret',
            'mixedPort': 7892
          },
        'getUsageNoticeAccepted' => true,
        'getDeveloperModeEnabled' => false,
        'getConfigInfo' => <String, Object?>{'exists': true},
        'getProxyStatus' => running ? 'running' : 'stopped',
        'isRunning' => running,
        'getDebugLoggingEnabled' => false,
        'getTrafficStats' => <String, int>{'rxBytes': 0, 'txBytes': 0},
        'getDelayResults' => '{}',
        'getProxyGroupOrder' => <String>[],
        'getRuntimeConfigContent' => controller.runtimeConfig,
        _ => null,
      };
    });
  });

  tearDown(() {
    HttpOverrides.global = previous;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
      'GLOBAL group follows mode while configured groups remain visible',
      (tester) async {
    controller.includeGlobalGroup = true;
    for (final mode in ['rule', 'global', 'direct', 'global', 'rule']) {
      await tester.pumpWidget(MaterialApp(
        home: ProxyPanelPage(proxyRunning: true, proxyMode: mode),
      ));
      await tester.pumpAndSettle();
      expect(find.text('GLOBAL'),
          mode == 'global' ? findsOneWidget : findsNothing);
      expect(find.text('Test group'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('unknown mode does not flash empty for a GLOBAL-only controller',
      (tester) async {
    controller
      ..includeGlobalGroup = true
      ..includeConfiguredGroup = false;
    await tester.pumpWidget(const MaterialApp(
      home: ProxyPanelPage(proxyRunning: true, proxyMode: null),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('没有可选择的代理组'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(
      home: ProxyPanelPage(proxyRunning: true, proxyMode: 'global'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('GLOBAL'), findsOneWidget);
    expect(find.text('没有可选择的代理组'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  for (final empty in [false, true]) {
    testWidgets('first proxy frame waits for controller before empty=$empty',
        (tester) async {
      final gate = Completer<Map<String, Object>>();
      controller.pendingProxyRead = gate;
      await tester.pumpWidget(
        const MaterialApp(home: ProxyPanelPage(proxyRunning: true)),
      );
      expect(find.text('没有可选择的代理组'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('没有可选择的代理组'), findsNothing);
      gate.complete(empty
          ? {'proxies': <String, Object>{}}
          : controller.respond('GET', Uri.parse('/proxies'), ''));
      controller.pendingProxyRead = null;
      await tester.pumpAndSettle();
      expect(find.text('没有可选择的代理组'), empty ? findsOneWidget : findsNothing);
      expect(find.text('Test group'), empty ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
      'traffic samples only on home and all polling pauses in background or a covered page',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    int traffic() => nativeCalls.where((m) => m == 'getTrafficStats').length;
    int status() => nativeCalls.where((m) => m == 'getProxyStatus').length;
    final initial = traffic();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(traffic(), greaterThan(initial));
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final settingsTraffic = traffic();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(traffic(), settingsTraffic);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    final pausedStatus = status();
    await tester.pump(const Duration(seconds: 9));
    expect(status(), pausedStatus);
    expect(traffic(), settingsTraffic);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    final navigator = Navigator.of(tester.element(find.byType(Scaffold).first));
    navigator.push<void>(MaterialPageRoute(
        builder: (_) => const Scaffold(body: Text('covered'))));
    await tester.pumpAndSettle();
    final coveredStatus = status();
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(status(), coveredStatus);
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(traffic(), greaterThan(settingsTraffic));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('failed stop keeps the independently running core selected',
      (tester) async {
    failStop = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('停止服务'));
    await tester.pumpAndSettle();
    expect(nativeCalls, contains('stop'));
    expect(find.byTooltip('停止服务'), findsOneWidget);
    expect(find.byTooltip('启动服务'), findsNothing);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('open panel follows an external stop and reconnect',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('代理'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        true);
    running = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(
        tester.widget<ProxyPanelPage>(find.byType(ProxyPanelPage)).proxyRunning,
        false);
    running = true;
    await tester.pump(const Duration(seconds: 4));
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
            of: find.byType(GridView), matching: find.text('Node A'));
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
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    for (final label in ['全局', '直连', '规则']) {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }
    expect(rememberedModes, containsAllInOrder(['global', 'direct', 'rule']));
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

  testWidgets('dashboard mode is remembered when the app reopens',
      (tester) async {
    controller.mode = 'global';
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    expect(rememberedModes, contains('global'));
    expect(selectedMode(tester), {'global'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'reopening with a continuously running service retries mode reads',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    expect(selectedMode(tester), {'rule'});
    await tester.pumpWidget(const SizedBox());
    controller.mode = 'global'; // Dashboard changes the still-running core.
    controller.failedModeReads = 2;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    expect(selectedMode(tester), isNot(contains('rule')));
    expect(selectedMode(tester), isEmpty);
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    }
    expect(selectedMode(tester), {'global'});
    expect(controller.mode, 'global');
    expect(controller.writes, isEmpty);
    expect(nativeCalls, isNot(contains('start')));
    expect(nativeCalls, isNot(contains('restart')));
    expect(nativeCalls, isNot(contains('stop')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('foreground polling reflects dashboard edits without restarting',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    for (final mode in ['global', 'direct', 'rule']) {
      controller.mode = mode;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(selectedMode(tester), {mode});
    }
    expect(controller.writes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live mode remains visible when persistence fails',
      (tester) async {
    controller.mode = 'direct';
    controller.failPersistence = true;
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    expect(selectedMode(tester), {'direct'});
    expect(selectedMode(tester), isNot(contains('rule')));
    expect(controller.writes, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a late mode read cannot undo the user selection',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    controller.pendingModeRead = Completer<Map<String, Object>>();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    await tester.tap(find.text('全局'));
    await tester.pumpAndSettle();
    controller.pendingModeRead!.complete({'mode': 'rule'});
    controller.pendingModeRead = null;
    await tester.pumpAndSettle();
    expect(selectedMode(tester), {'global'});
    expect(controller.mode, 'global');
    expect(rememberedModes.last, 'global');
    expect(controller.writes.single['body'], {'mode': 'global'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a successful core mode change survives a persistence failure',
      (tester) async {
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    controller.failPersistence = true;
    await tester.tap(find.text('全局'));
    await tester.pumpAndSettle();
    expect(selectedMode(tester), {'global'});
    expect(controller.mode, 'global');
    expect(controller.writes.single['body'], {'mode': 'global'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('invalid controller mode is not normalized to rule',
      (tester) async {
    controller.mode = 'invalid';
    await tester.pumpWidget(const MclashApp());
    await tester.pumpAndSettle();
    expect(selectedMode(tester), isNot(contains('rule')));
    expect(rememberedModes, isEmpty);
    expect(find.text('选择运行模式'), findsNothing);
    expect(selectedMode(tester), isEmpty);
    expect(controller.writes, isEmpty);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('startup fetches the hidden panel once per proxy run',
      (tester) async {
    running = false;
    await tester.pumpWidget(const MclashApp());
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
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(controller.proxyReads, 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group card follows the original light and dark border',
      (tester) async {
    for (final brightness in Brightness.values) {
      final theme = ThemeData(
          colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.teal, brightness: brightness));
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
            ? BorderSide.none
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
