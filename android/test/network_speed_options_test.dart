import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mclash/shared/interface_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mclash/core/core_connection_settings.dart';
import 'package:mclash/core/models.dart';
import 'package:mclash/pages/network_test_page.dart';
import 'package:mclash/services/native_proxy_service.dart';
import 'package:mclash/shared/outbound_route.dart';

void main() {
  testWidgets(
      'threads and preset can be selected, and a custom URL is validated',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    final speed = NetworkSpeedTestController(
      NativeProxyService.instance,
      preferenceFile: (_) async => null,
    );
    addTearDown(speed.dispose);
    await tester.pumpWidget(MaterialApp(
      home: NetworkTestPage(speedTest: speed),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();

    expect(find.text('—'), findsNWidgets(3));
    expect(find.textContaining('↓'), findsNothing);
    expect(find.textContaining('↑'), findsNothing);
    final slider = find.byType(Slider);
    expect(tester.widget<Slider>(slider).value, 8);
    final bounds = tester.getRect(slider);
    await tester.dragFrom(bounds.center, const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(slider).value, 16);

    final source = find.byTooltip('选择测速端点');
    await tester.tap(source);
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('和彩云')).dy,
        lessThan(tester.getCenter(find.text('Cloudflare').last).dy));
    await tester.tap(find.text('和彩云'));
    await tester.pumpAndSettle();
    expect(find.text('img.mcloud.139.com'), findsOneWidget);
    expect(find.text('仅下载'), findsOneWidget);

    await tester.tap(source);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义链接'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextFormField), 'ftp://example.test/file');
    await tester.tap(find.text('使用链接'));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的 HTTP 或 HTTPS 下载链接'), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField),
      'http://127.0.0.1:8080/file?key=test',
    );
    await tester.tap(find.text('使用链接'));
    await tester.pumpAndSettle();
    expect(find.text('127.0.0.1'), findsOneWidget);
    expect(find.text('仅下载'), findsOneWidget);
  });

  testWidgets('all network tabs refresh and speed refresh cancels the run',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    final speed = NetworkSpeedTestController(
      NativeProxyService.instance,
      preferenceFile: (_) async => null,
    );
    addTearDown(speed.dispose);
    await tester.pumpWidget(MaterialApp(
      home: NetworkTestPage(speedTest: speed),
    ));
    await tester.pumpAndSettle();

    Future<void> pull(String tab) async {
      final list = find.byKey(ValueKey('nettest-list-$tab'));
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(55, 228), const Offset(0, 340));
      await tester.pumpAndSettle();
    }

    await pull('connectivity');
    expect(find.byTooltip('开始测试'), findsOneWidget);
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();
    final start = find.byTooltip('开始测速');
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    final pending = Completer<String>();
    service.pending = pending;
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止测速'), findsOneWidget);
    service.pending = null;
    await pull('speed');
    expect(start, findsOneWidget);
    expect(find.text('已取消'), findsNothing);
    expect(find.byKey(const ValueKey('speed-exits')), findsNothing);
    pending.complete('stopped');

    await tester.tap(find.text('IP 质量'));
    await tester.pumpAndSettle();
    await pull('ip');
    expect(find.byTooltip('重新检测'), findsOneWidget);
  });

  testWidgets(
      'exit latency and location reload and each location toggles its IP',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    final calls = <String, int>{};
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const NetworkTestPage(),
                ),
              ),
              child: const Text('Open network test'),
            ),
          ),
        ));

        Future<void> openSpeedTab() async {
          await tester.tap(find.text('网速'));
          await tester.pumpAndSettle();
        }

        Future<void> openNetworkPage() async {
          await tester.tap(find.text('Open network test'));
          await tester.pumpAndSettle();
          await openSpeedTab();
        }

        Future<void> verifyExits(int lookup) async {
          final footer = find.byKey(const ValueKey('speed-exits'));
          await tester.ensureVisible(footer);
          await tester.pumpAndSettle();
          final labels = tester
              .widgetList<Text>(
                find.descendant(of: footer, matching: find.byType(Text)),
              )
              .map((text) => text.data)
              .toList();
          expect(labels, [
            '🇨🇳',
            '中国 北京',
            matches(r'^\d+ ms$'),
            '🇯🇵',
            '日本 Tokyo',
            matches(r'^\d+ ms$'),
          ]);
          final latency = find.text(labels[2]!).first;
          expect(tester.widget<Text>(latency).style?.color,
              Theme.of(tester.element(latency)).colorScheme.primary);
          final delay = tester.getRect(latency);
          final flag = tester.getRect(find.text('🇨🇳'));
          expect((flag.left + delay.right) / 2,
              closeTo(tester.getCenter(footer).dx, 1.0));

          await tester.tap(find.text('中国 北京'));
          await tester.pumpAndSettle();
          final domesticIp = find.text('192.0.2.$lookup');
          expect(domesticIp, findsOneWidget);
          expect(find.text('日本 Tokyo'), findsOneWidget);
          await tester.tap(domesticIp);
          await tester.pumpAndSettle();
          expect(find.text('中国 北京'), findsOneWidget);

          await tester.tap(find.text('日本 Tokyo'));
          await tester.pumpAndSettle();
          expect(find.text('2001:db8::$lookup'), findsOneWidget);
          expect(find.text('中国 北京'), findsOneWidget);
          expect(calls, {'qifu-api.baidubce.com': lookup, 'ipwho.is': lookup});
        }

        await openNetworkPage();
        await verifyExits(1);

        final speedList = find.byKey(const ValueKey('nettest-list-speed'));
        final scrollable = find.descendant(
          of: speedList,
          matching: find.byType(Scrollable),
        );
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.dragFrom(const Offset(55, 228), const Offset(0, 340));
        await tester.pumpAndSettle();
        await verifyExits(2);

        await tester.tap(find.text('连通性'));
        await tester.pumpAndSettle();
        await openSpeedTab();
        await verifyExits(3);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        await openNetworkPage();
        await verifyExits(4);
      },
      createHttpClient: (_) => _ExitClient(calls),
    );
  });

  test('domestic exit lookup falls back from baidubce to bilibili and ipip.net',
      () async {
    final route = await OutboundRoute.read(
      () async => ProxyStatus.running,
      () async => const CoreConnectionSettings(),
    );

    final callsBilibili = <String, int>{};
    final bilibiliExits = await probeSinglePageExits(
      route: route,
      client: _ExitClient(
        callsBilibili,
        failHosts: const {'qifu-api.baidubce.com'},
      ),
    );
    expect(bilibiliExits.domestic?.ip, '198.51.100.1');
    expect(bilibiliExits.domestic?.flag, '🇨🇳');
    expect(bilibiliExits.domestic?.locationZh, '中国 上海');
    expect(callsBilibili, {
      'qifu-api.baidubce.com': 1,
      'api.live.bilibili.com': 1,
      'ipwho.is': 1,
    });

    final callsIpip = <String, int>{};
    final ipipExits = await probeSinglePageExits(
      route: route,
      client: _ExitClient(
        callsIpip,
        failHosts: const {
          'qifu-api.baidubce.com',
          'api.live.bilibili.com',
        },
      ),
    );
    expect(ipipExits.domestic?.ip, '192.0.2.1');
    expect(ipipExits.domestic?.flag, '🇨🇳');
    expect(ipipExits.domestic?.locationZh, '中国 北京');
    expect(callsIpip, {
      'qifu-api.baidubce.com': 1,
      'api.live.bilibili.com': 1,
      'myip.ipip.net': 1,
      'ipwho.is': 1,
    });
  });

  testWidgets('history shows verified geography and leading rate arrows',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    final fixture = await tester.runAsync(() async {
      final dir =
          await Directory.systemTemp.createTemp('mclash-speed-history-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/network_test_history.json');
      final item = {
        't': 1700000000000,
        'p': 'Cloudflare',
        'n': 'speed.cloudflare.com',
        'd': 42.1,
        'u': 9.2,
      };
      await file.writeAsString(jsonEncode([
        {
          ...item,
          'exit': {
            'ip': '192.0.2.1',
            'country': 'Japan',
            'code': 'JP',
            'city': 'Tokyo',
          },
        },
        {...item, 'loc': '🇺🇸 Los Angeles'},
      ]));
      final controller = NetworkSpeedTestController(
        NativeProxyService.instance,
        preferenceFile: (name) async =>
            name == 'network_test_history.json' ? file : null,
      );
      final ready = Completer<void>();
      controller.addListener(() {
        if (!ready.isCompleted) ready.complete();
      });
      await ready.future;
      return controller;
    });
    final speed = fixture!;
    addTearDown(speed.dispose);
    await tester.pumpWidget(MaterialApp(
      home: NetworkTestPage(speedTest: speed),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('测速历史'));
    await tester.pumpAndSettle();

    expect(find.text('🇯🇵'), findsOneWidget);
    expect(find.text('日本 Tokyo'), findsOneWidget);
    expect(find.text('🇺🇸 Los Angeles'), findsNothing);
    expect(find.text('speed.cloudflare.com'), findsWidgets);
    expect(find.text('↓ 42.1  ↑ 9.2'), findsNWidgets(2));
  });

  testWidgets('English IP quality translates each risk level after the score',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    var risk = 10;
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => InterfaceLanguageScope(child: child!),
          home: const NetworkTestPage(),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('IP quality'));
        await tester.pumpAndSettle();
        expect(find.text('10 · Very low risk'), findsOneWidget);
        for (final (score, label) in [
          (40, 'Low risk'),
          (60, 'Medium risk'),
          (90, 'High risk'),
        ]) {
          risk = score;
          await tester.tap(find.byTooltip('Test again'));
          await tester.pumpAndSettle();
          expect(find.text('$score · $label'), findsOneWidget);
        }
      },
      createHttpClient: (_) => _ExitClient({}, riskScore: () => risk),
    );
  });

  testWidgets('speed test stops when the route is closed or the app is hidden',
      (tester) async {
    final service = _SpeedTestBridge();
    service.install();
    final speed = NetworkSpeedTestController(
      NativeProxyService.instance,
      preferenceFile: (_) async => null,
    );
    addTearDown(speed.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => NetworkTestPage(speedTest: speed),
            ),
          ),
          child: const Text('打开测试页'),
        ),
      ),
    ));

    Future<void> open() async {
      await tester.tap(find.text('打开测试页'));
      await tester.pumpAndSettle();
    }

    Future<void> reveal(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();
    final start = find.byTooltip('开始测速');
    await reveal(start);
    // Pause in proxy resolution so this test uses no external endpoints.
    service.pending = Completer<String>();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止测速'), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);

    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    service.pending!.complete('stopped');
    service.pending = null;
    await open();
    await tester.tap(find.text('网速'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止测速'), findsNothing);
    await reveal(start);
    service.pending = Completer<String>();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止测速'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byTooltip('开始测速'), findsOneWidget);
    service.pending!.complete('stopped');
    await tester.pumpAndSettle();
    expect(find.byTooltip('停止测速'), findsNothing);
  });
}

class _SpeedTestBridge {
  Completer<String>? pending;
  static const _channel = MethodChannel('mclash/native');

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'getProxyStatus') {
        return pending?.future ?? 'stopped';
      }
      throw MissingPluginException(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }
}

class _ExitClient extends Fake implements HttpClient {
  _ExitClient(this.calls, {this.riskScore, this.failHosts = const {}});

  final Map<String, int> calls;
  final int Function()? riskScore;
  final Set<String> failHosts;

  @override
  Duration? connectionTimeout;

  @override
  set findProxy(String Function(Uri)? callback) {}

  @override
  set connectionFactory(
      Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? factory) {}

  @override
  void close({bool force = false}) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final count =
        calls.update(url.host, (value) => value + 1, ifAbsent: () => 1);
    if (failHosts.contains(url.host)) {
      throw const HttpException('simulated failure');
    }
    final body = switch (url.host) {
      'qifu-api.baidubce.com' => {
          'code': 'Success',
          'ip': '192.0.2.$count',
          'data': {
            'country': '中国',
            'prov': '北京',
            'city': '北京',
            'area_code': 'CN',
          }
        },
      'api.live.bilibili.com' => {
          'code': 0,
          'data': {
            'addr': '198.51.100.$count',
            'country': '中国',
            'province': '上海',
            'city': '上海',
          }
        },
      'myip.ipip.net' => {
          'data': {
            'ip': '192.0.2.$count',
            'location': ['中国', '北京'],
          }
        },
      'ipwho.is' => {
          'ip': '2001:db8::$count',
          'country': 'Japan',
          'country_code': 'JP',
          'city': 'Tokyo',
        },
      'proxycheck.io' => {
          'status': 'ok',
          url.pathSegments.last: {'proxy': 'no', 'risk': riskScore?.call()},
        },
      _ => throw StateError('Unexpected lookup: $url'),
    };
    return _ExitRequest(jsonEncode(body));
  }
}

class _ExitRequest extends Fake implements HttpClientRequest {
  _ExitRequest(this.body);

  final String body;

  @override
  final HttpHeaders headers = _ExitHeaders();
  @override
  set followRedirects(bool value) {}

  @override
  Future<HttpClientResponse> close() async => _ExitResponse(body);
}

class _ExitHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _ExitResponse extends Stream<List<int>> implements HttpClientResponse {
  _ExitResponse(this.body);

  final String body;

  @override
  int get statusCode => HttpStatus.ok;
  @override
  bool get isRedirect => false;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream.value(utf8.encode(body)).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
