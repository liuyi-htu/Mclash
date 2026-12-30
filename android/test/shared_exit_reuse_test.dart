import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/pages/network_test_page.dart';
import 'package:mclash/pages/proxy_panel_page.dart';
import 'package:mclash/services/native_proxy_service.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/single_page_config.dart';

void main() {
  const channel = MethodChannel('mclash/native');

  void installNativeBridge({
    required bool Function() isRunning,
    void Function(String json)? onSetDelayResults,
  }) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getProxyStatus' ||
        'getOutboundStatus' =>
          isRunning() ? 'running' : 'stopped',
        'isRunning' => isRunning(),
        'getRunningCoreConnectionSettings' => {
            'controller': '127.0.0.1:9191',
            'secret': 'test-secret',
            'mixedPort': 7892,
          },
        'getDelayResults' => '{}',
        'setDelayResults' => () {
            onSetDelayResults?.call((call.arguments as Map)['json'] as String);
            return null;
          }(),
        'getProxyGroupOrder' => const <String>[],
        'getRuntimeConfigContent' => '',
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  SinglePageConfig buildSinglePageConfig() => SinglePageConfig(
        profileId: 'p1',
        categories: const [
          SinglePageCategory(index: 0, label: '自定义', nodes: ['Node A']),
        ],
        addButton: const SizedBox.shrink(),
        management: const [],
        onRefresh: () async {},
        groupMembers: const {
          '🚀 国内': {'DIRECT'},
          '🌍 国外': {'Node A'},
        },
      );

  testWidgets(
      'bottom bar tests corresponding node card delays after exit region probe and shares IP/latency with speed tab',
      (tester) async {
    installNativeBridge(isRunning: () => true);

    final exitCalls = <String, int>{};
    final delayCalls = <String, int>{};
    var delayGate = Completer<void>();
    var directDelay = 24;
    var nodeADelay = 88;
    final eventLog = <String>[];

    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    final sharedExits = SharedExitController();
    final speed = NetworkSpeedTestController(
      NativeProxyService.instance,
      preferenceFile: (_) async => null,
    );
    addTearDown(() {
      appearance.dispose();
      sharedExits.dispose();
      speed.dispose();
    });

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          AppearanceScope(
            controller: appearance,
            child: MaterialApp(
              locale: const Locale('zh', 'CN'),
              home: Builder(
                builder: (context) => ProxyPanelPage(
                  proxyRunning: true,
                  onSinglePageToggle: () {},
                  sharedExits: sharedExits,
                  singlePage: buildSinglePageConfig(),
                  singlePageSettings: TextButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => NetworkTestPage(
                          proxyRunning: true,
                          speedTest: speed,
                          sharedExits: sharedExits,
                        ),
                      ),
                    ),
                    child: const Text('打开测速'),
                  ),
                ),
              ),
            ),
          ),
        );

        // Allow exit lookup to complete and card delay tests to start, while
        // keeping delayGate pending.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(exitCalls, {'qifu-api.baidubce.com': 1, 'ipwho.is': 1});
        expect(delayCalls, {'DIRECT': 1, 'Node A': 1});
        expect(eventLog.indexOf('exit:domestic'),
            lessThan(eventLog.indexOf('delay:DIRECT')));
        expect(eventLog.indexOf('exit:general'),
            lessThan(eventLog.indexOf('delay:Node A')));

        // While card delay tests are still running, bottom bar stays in loading
        // state and does not display the exit result yet.
        final bottomBar = find.byKey(const ValueKey('single-page-bottom-bar'));
        expect(
          find.descendant(of: bottomBar, matching: find.text('检测中...')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('中国 北京')),
          findsNothing,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('日本 Tokyo')),
          findsNothing,
        );

        // Complete the corresponding node card delay tests.
        delayGate.complete();
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: bottomBar, matching: find.text('中国 北京')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('24 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('日本 Tokyo')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('88 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('single-page-node-Node A')),
            matching: find.text('88 ms'),
          ),
          findsOneWidget,
        );

        // Open NetworkTestPage -> Speed tab and verify it reuses bottom bar IP
        // and card latency with zero extra exit lookups.
        await tester.tap(find.byType(DrawerButton));
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开测速'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('网速'));
        await tester.pumpAndSettle();

        final speedExits = find.byKey(const ValueKey('speed-exits'));
        await tester.ensureVisible(speedExits);
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: speedExits, matching: find.text('中国 北京')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: speedExits, matching: find.text('24 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: speedExits, matching: find.text('日本 Tokyo')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: speedExits, matching: find.text('88 ms')),
          findsOneWidget,
        );
        expect(exitCalls, {'qifu-api.baidubce.com': 1, 'ipwho.is': 1});
        expect(delayCalls, {'DIRECT': 1, 'Node A': 1});

        // Tapping location reveals the reused IP.
        await tester.tap(
          find.descendant(of: speedExits, matching: find.text('中国 北京')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: speedExits, matching: find.text('192.0.2.1')),
          findsOneWidget,
        );
        await tester.tap(
          find.descendant(of: speedExits, matching: find.text('日本 Tokyo')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: speedExits, matching: find.text('2001:db8::1')),
          findsOneWidget,
        );

        // Pull to refresh on speed tab delegates through the shared pipeline,
        // re-probes exit regions, re-tests card delays, and updates both pages.
        directDelay = 31;
        nodeADelay = 76;
        delayGate = Completer<void>()..complete();
        final speedList = find.byKey(const ValueKey('nettest-list-speed'));
        final scrollable = find.descendant(
          of: speedList,
          matching: find.byType(Scrollable),
        );
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.dragFrom(const Offset(55, 228), const Offset(0, 340));
        await tester.pumpAndSettle();

        expect(exitCalls, {'qifu-api.baidubce.com': 2, 'ipwho.is': 2});
        expect(delayCalls, {'DIRECT': 2, 'Node A': 2});
        expect(
          find.descendant(of: speedExits, matching: find.text('31 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: speedExits, matching: find.text('76 ms')),
          findsOneWidget,
        );
        await tester.ensureVisible(speedExits);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: speedExits, matching: find.text('中国 北京')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: speedExits, matching: find.text('192.0.2.2')),
          findsOneWidget,
        );

        // Return to single-page screen and verify bottom bar already has the
        // refreshed card delays with no extra probes.
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold));
        if (scaffold.isDrawerOpen) {
          scaffold.closeDrawer();
          await tester.pumpAndSettle();
        }
        expect(
          find.descendant(of: bottomBar, matching: find.text('31 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('76 ms')),
          findsOneWidget,
        );
        expect(exitCalls, {'qifu-api.baidubce.com': 2, 'ipwho.is': 2});
      },
      createHttpClient: (_) => _MockHttpClient(
        exitCalls: exitCalls,
        delayCalls: delayCalls,
        eventLog: eventLog,
        delayFuture: () => delayGate.future,
        delayForNode: (node) => node == 'DIRECT' ? directDelay : nodeADelay,
      ),
    );
  });

  testWidgets(
      'bottom bar reuses exit IP probed on speed tab without re-querying exit APIs',
      (tester) async {
    installNativeBridge(isRunning: () => true);

    final exitCalls = <String, int>{};
    final delayCalls = <String, int>{};
    final eventLog = <String>[];

    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    final sharedExits = SharedExitController();
    final speed = NetworkSpeedTestController(
      NativeProxyService.instance,
      preferenceFile: (_) async => null,
    );
    addTearDown(() {
      appearance.dispose();
      sharedExits.dispose();
      speed.dispose();
    });

    await HttpOverrides.runZoned(
      () async {
        // First open NetworkTestPage alone (e.g. from multi-page mode).
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            home: NetworkTestPage(
              proxyRunning: true,
              speedTest: speed,
              sharedExits: sharedExits,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('网速'));
        await tester.pumpAndSettle();

        expect(exitCalls, {'qifu-api.baidubce.com': 1, 'ipwho.is': 1});
        expect(sharedExits.hasExits, isTrue);
        expect(sharedExits.domestic?.ip, '192.0.2.1');
        expect(sharedExits.general?.ip, '2001:db8::1');

        // Now mount ProxyPanelPage in single-page mode with the same controller.
        await tester.pumpWidget(
          AppearanceScope(
            controller: appearance,
            child: MaterialApp(
              locale: const Locale('zh', 'CN'),
              home: ProxyPanelPage(
                proxyRunning: true,
                onSinglePageToggle: () {},
                sharedExits: sharedExits,
                singlePage: buildSinglePageConfig(),
                singlePageSettings: const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Exit APIs were NOT called again, while node card delays were tested
        // and synced back to both bottom bar and sharedExits.
        expect(exitCalls, {'qifu-api.baidubce.com': 1, 'ipwho.is': 1});
        expect(delayCalls, {'DIRECT': 1, 'Node A': 1});
        final bottomBar = find.byKey(const ValueKey('single-page-bottom-bar'));
        expect(
          find.descendant(of: bottomBar, matching: find.text('中国 北京')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('24 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('日本 Tokyo')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: bottomBar, matching: find.text('88 ms')),
          findsOneWidget,
        );
        expect(sharedExits.domestic?.latencyMs, 24);
        expect(sharedExits.general?.latencyMs, 88);
      },
      createHttpClient: (_) => _MockHttpClient(
        exitCalls: exitCalls,
        delayCalls: delayCalls,
        eventLog: eventLog,
        delayFuture: () => Future<void>.value(),
        delayForNode: (node) => node == 'DIRECT' ? 24 : 88,
      ),
    );
  });

  testWidgets(
      'tapping a single-page card tests that node only once across exit refresh',
      (tester) async {
    String? savedDelayJson;
    installNativeBridge(
      isRunning: () => true,
      onSetDelayResults: (json) => savedDelayJson = json,
    );

    final exitCalls = <String, int>{};
    final delayCalls = <String, int>{};
    final eventLog = <String>[];
    var nodeADelay = 64;

    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    final sharedExits = SharedExitController();
    addTearDown(() {
      appearance.dispose();
      sharedExits.dispose();
    });

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          AppearanceScope(
            controller: appearance,
            child: MaterialApp(
              locale: const Locale('zh', 'CN'),
              home: ProxyPanelPage(
                proxyRunning: true,
                onSinglePageToggle: () {},
                sharedExits: sharedExits,
                singlePage: buildSinglePageConfig(),
                singlePageSettings: const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(delayCalls['Node A'], 1);

        // Tap card when latency test succeeds before the delayed exit refresh.
        nodeADelay = 52;
        await tester.tap(find.byKey(const ValueKey('single-page-node-Node A')));
        await tester.pump(const Duration(milliseconds: 50));
        expect(delayCalls['Node A'], 2);
        expect(
          jsonDecode(savedDelayJson ?? '{}')['results']?['Node A'],
          52,
        );

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(delayCalls['Node A'], 2);

        final bottomBar = find.byKey(const ValueKey('single-page-bottom-bar'));
        expect(
          find.descendant(of: bottomBar, matching: find.text('52 ms')),
          findsOneWidget,
        );

        // Tap card again when latency test fails (delay = 0): exit refresh
        // must still not trigger a second latency request for Node A.
        nodeADelay = 0;
        await tester.tap(find.byKey(const ValueKey('single-page-node-Node A')));
        await tester.pump(const Duration(milliseconds: 50));
        expect(delayCalls['Node A'], 3);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(delayCalls['Node A'], 3);
      },
      createHttpClient: (_) => _MockHttpClient(
        exitCalls: exitCalls,
        delayCalls: delayCalls,
        eventLog: eventLog,
        delayFuture: () => Future<void>.value(),
        delayForNode: (node) => node == 'DIRECT' ? 24 : nodeADelay,
      ),
    );
  });

  testWidgets(
      'custom page keeps DIRECT card visible while runtime proxies load on start',
      (tester) async {
    var running = false;
    installNativeBridge(isRunning: () => running);

    final proxiesGate = Completer<void>();
    final exitCalls = <String, int>{};
    final delayCalls = <String, int>{};
    final eventLog = <String>[];

    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    final sharedExits = SharedExitController();
    addTearDown(() {
      appearance.dispose();
      sharedExits.dispose();
    });

    SinglePageConfig configWithDirect() => SinglePageConfig(
          profileId: 'p1',
          categories: const [
            SinglePageCategory(index: 0, label: '自定义', nodes: ['Node A']),
          ],
          addButton: const SizedBox.shrink(),
          management: const [],
          onRefresh: () async {},
          groupMembers: const {
            '🚀 国内': {'DIRECT'},
            '🌍 国外': {'DIRECT', 'Node A'},
          },
        );

    Widget buildApp(bool isRunning) => AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            home: ProxyPanelPage(
              proxyRunning: isRunning,
              onSinglePageToggle: () {},
              sharedExits: sharedExits,
              singlePage: configWithDirect(),
              singlePageSettings: const SizedBox.shrink(),
            ),
          ),
        );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(buildApp(false));
        await tester.pumpAndSettle();

        final directCard =
            find.byKey(const ValueKey('single-page-node-DIRECT'));
        expect(directCard, findsOneWidget);

        running = true;
        await tester.pumpWidget(buildApp(true));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // While /proxies is still in flight, DIRECT must remain visible.
        expect(directCard, findsOneWidget);

        proxiesGate.complete();
        await tester.pumpAndSettle();
        expect(directCard, findsOneWidget);
      },
      createHttpClient: (_) => _MockHttpClient(
        exitCalls: exitCalls,
        delayCalls: delayCalls,
        eventLog: eventLog,
        delayFuture: () => Future<void>.value(),
        proxiesFuture: () => proxiesGate.future,
        foreignMembers: const ['DIRECT', 'Node A'],
        delayForNode: (node) => node == 'DIRECT' ? 24 : 88,
      ),
    );
  });

  testWidgets(
      'stopping proxy keeps latest tested delay without flashing stale config delay',
      (tester) async {
    var running = true;
    installNativeBridge(isRunning: () => running);

    final exitCalls = <String, int>{};
    final delayCalls = <String, int>{};
    final eventLog = <String>[];
    final staleDelays = const <String, int>{'Node A': 199};
    var nodeADelay = 52;

    final appearance = AppearanceController()
      ..preview(style: InterfaceStyle.singlePage);
    final sharedExits = SharedExitController();
    addTearDown(() {
      appearance.dispose();
      sharedExits.dispose();
    });

    Widget buildApp(bool isRunning, Map<String, int> delays) => AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            locale: const Locale('zh', 'CN'),
            home: ProxyPanelPage(
              proxyRunning: isRunning,
              onSinglePageToggle: () {},
              sharedExits: sharedExits,
              singlePage: SinglePageConfig(
                profileId: 'p1',
                categories: const [
                  SinglePageCategory(
                    index: 0,
                    label: '自定义',
                    nodes: ['Node A'],
                  ),
                ],
                addButton: const SizedBox.shrink(),
                management: const [],
                onRefresh: () async {},
                delays: delays,
                groupMembers: const {
                  '🚀 国内': {'DIRECT'},
                  '🌍 国外': {'Node A'},
                },
              ),
              singlePageSettings: const SizedBox.shrink(),
            ),
          ),
        );

    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(buildApp(true, staleDelays));
        await tester.pumpAndSettle();

        final nodeCard = find.byKey(const ValueKey('single-page-node-Node A'));
        expect(
          find.descendant(of: nodeCard, matching: find.text('52 ms')),
          findsOneWidget,
        );

        // Stop proxy while parent still holds staleDelays: card must stay at
        // 52 ms immediately with zero flash of 199 ms.
        running = false;
        await tester.pumpWidget(buildApp(false, staleDelays));
        await tester.pump();

        expect(
          find.descendant(of: nodeCard, matching: find.text('52 ms')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: nodeCard, matching: find.text('199 ms')),
          findsNothing,
        );

        // Once parent passes a refreshed delays map, handoff stays seamless.
        await tester.pumpWidget(buildApp(false, const {'Node A': 52}));
        await tester.pump();
        expect(
          find.descendant(of: nodeCard, matching: find.text('52 ms')),
          findsOneWidget,
        );
      },
      createHttpClient: (_) => _MockHttpClient(
        exitCalls: exitCalls,
        delayCalls: delayCalls,
        eventLog: eventLog,
        delayFuture: () => Future<void>.value(),
        delayForNode: (node) => node == 'DIRECT' ? 24 : nodeADelay,
      ),
    );
  });
}

class _MockHttpClient extends Fake implements HttpClient {
  _MockHttpClient({
    required this.exitCalls,
    required this.delayCalls,
    required this.eventLog,
    required this.delayFuture,
    required this.delayForNode,
    this.proxiesFuture,
    this.foreignMembers = const ['Node A'],
  });

  final Map<String, int> exitCalls;
  final Map<String, int> delayCalls;
  final List<String> eventLog;
  final Future<void> Function() delayFuture;
  final int Function(String node) delayForNode;
  final Future<void> Function()? proxiesFuture;
  final List<String> foreignMembers;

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
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    if (url.host == '127.0.0.1' && url.port == 9191) {
      if (url.path == '/proxies') {
        return _MockRequest(
          jsonEncode({
            'proxies': {
              '🚀 国内': {
                'type': 'Selector',
                'now': 'DIRECT',
                'all': ['DIRECT', 'Node A'],
              },
              '🌍 国外': {
                'type': 'Selector',
                'now': 'Node A',
                'all': foreignMembers,
              },
              'DIRECT': {'type': 'Direct'},
              'Node A': {'type': 'VMess'},
            },
          }),
          wait: proxiesFuture,
        );
      }
      if (url.path == '/providers/proxies') {
        return _MockRequest(jsonEncode({'providers': {}}));
      }
      if (url.path == '/configs') {
        return _MockRequest(jsonEncode({'mode': 'rule'}));
      }
      if (url.pathSegments.length == 3 &&
          url.pathSegments[0] == 'proxies' &&
          url.pathSegments[2] == 'delay') {
        final node = Uri.decodeComponent(url.pathSegments[1]);
        delayCalls.update(node, (v) => v + 1, ifAbsent: () => 1);
        eventLog.add('delay:$node');
        return _MockRequest(
          jsonEncode({'delay': delayForNode(node)}),
          wait: delayFuture,
        );
      }
      return _MockRequest('{}');
    }

    final count = exitCalls.update(url.host, (v) => v + 1, ifAbsent: () => 1);
    final body = switch (url.host) {
      'qifu-api.baidubce.com' => () {
          eventLog.add('exit:domestic');
          return {
            'code': 'Success',
            'ip': '192.0.2.$count',
            'data': {
              'country': '中国',
              'prov': '北京',
              'city': '北京',
              'area_code': 'CN',
            },
          };
        }(),
      'ipwho.is' => () {
          eventLog.add('exit:general');
          return {
            'ip': '2001:db8::$count',
            'country': 'Japan',
            'country_code': 'JP',
            'city': 'Tokyo',
          };
        }(),
      _ => throw StateError('Unexpected request: $url'),
    };
    return _MockRequest(jsonEncode(body));
  }
}

class _MockRequest extends Fake implements HttpClientRequest {
  _MockRequest(this.body, {this.wait});

  final String body;
  final Future<void> Function()? wait;

  @override
  final HttpHeaders headers = _MockHeaders();

  @override
  set followRedirects(bool value) {}

  @override
  Future<HttpClientResponse> close() async {
    if (wait != null) await wait!();
    return _MockResponse(body);
  }
}

class _MockHeaders extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _MockResponse extends Stream<List<int>> implements HttpClientResponse {
  _MockResponse(this.body);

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
