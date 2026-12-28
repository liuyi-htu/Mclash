import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/app_appearance.dart';
import 'package:mclash/config_page.dart';
import 'package:mclash/config_qr_value.dart';
import 'package:mclash/models.dart';
import 'package:mclash/proxy_platform_service.dart';

const _node = 'socks5://example.com:1080#Scanned';
const _airport = 'https://airport.example/api/sub?token=test';
const _base = 'proxies: []\nproxy-groups: []\nrules: [MATCH,DIRECT]\n';

class _Service implements ProxyPlatformService {
  _Service(this.profile);

  ConfigProfile? profile;
  final changes = <(String, String?, String)>[];

  @override
  Future<List<ConfigProfile>> getConfigs() async =>
      [if (profile case final current?) current];

  @override
  Future<String> getConfigContent(String id) async => _base;

  @override
  Future<String> getDefaultConfigContent() async => _base;

  @override
  Future<List<ConfigProfile>> saveConfigContent(
      {required String id, required String content}) async {
    changes.add(('save', id, content));
    return getConfigs();
  }

  @override
  Future<List<ConfigProfile>> createConfigContent(String content) async {
    changes.add(('create', null, content));
    return getConfigs();
  }

  @override
  Future<List<ConfigProfile>> addSubscription({
    required String name,
    required String url,
    Map<String, String>? subscriptionNames,
    Map<String, bool>? subscriptionResolveDomains,
  }) async {
    changes.add(('add', null, url));
    return getConfigs();
  }

  @override
  Future<List<ConfigProfile>> editSubscriptionAirport(String id,
      {String? oldUrl,
      String? name,
      String? url,
      List<String>? order,
      bool? resolveDomains}) async {
    changes.add(('attach', id, url!));
    return getConfigs();
  }

  @override
  Future<List<ConfigProfile>> refreshSubscription(String id,
      {String? url}) async {
    changes.add(('refresh', id, url!));
    return getConfigs();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('distinguishes proxy endpoints, airport URLs and install codes', () {
    expect(parseConfigQrValue('http://user:pass@proxy.example:8080').node,
        'http://user:pass@proxy.example:8080');
    expect(parseConfigQrValue(_airport).subscription, _airport);
    final install = Uri(
        scheme: 'clash',
        host: 'install-config',
        queryParameters: {'url': _airport, 'name': '机场甲'});
    final result = parseConfigQrValue(install.toString());
    expect(result.subscription, _airport);
    expect(result.name, '机场甲');
    expect(
        () => parseConfigQrValue('file:///etc/config'), throwsFormatException);
  });

  testWidgets('empty clipboard reports an error without importing',
      (tester) async {
    final platform =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    platform.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? {'text': '   '} : null);
    addTearDown(
        () => platform.setMockMethodCallHandler(SystemChannels.platform, null));
    final service = _Service(null);

    await tester.pumpWidget(
        MaterialApp(home: ConfigPage(proxyRunning: false, service: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从粘贴板导入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('粘贴板没有可导入的文本'), findsOneWidget);
    expect(service.changes, isEmpty);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  for (final scenario in [
    (
      name: 'adds a node to the active config',
      raw: _node,
      hasConfig: true,
      existing: false,
      operation: 'save'
    ),
    (
      name: 'creates a config for a node',
      raw: _node,
      hasConfig: false,
      existing: false,
      operation: 'create'
    ),
    (
      name: 'adds an airport when only a local config exists',
      raw: _airport,
      hasConfig: true,
      existing: false,
      operation: 'add'
    ),
    (
      name: 'creates a config for an airport',
      raw: _airport,
      hasConfig: false,
      existing: false,
      operation: 'add'
    ),
    (
      name: 'does not refresh an existing airport',
      raw: _airport,
      hasConfig: true,
      existing: true,
      operation: null
    ),
  ]) {
    for (final (label, fromClipboard) in [
      ('扫描二维码', false),
      ('从粘贴板导入', true),
    ]) {
      testWidgets('$label: ${scenario.name}', (tester) async {
        final platform =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        var clipboardReads = 0;
        platform.setMockMethodCallHandler(SystemChannels.platform,
            (call) async {
          if (call.method != 'Clipboard.getData') return null;
          clipboardReads++;
          expect(call.arguments, Clipboard.kTextPlain);
          return {'text': '  ${scenario.raw}  '};
        });
        addTearDown(() =>
            platform.setMockMethodCallHandler(SystemChannels.platform, null));
        final service = _Service(scenario.hasConfig
            ? ConfigProfile(
                id: 'active',
                name: '当前配置',
                type: scenario.existing ? 'subscription' : 'local',
                url: scenario.existing ? _airport : null,
                active: true,
                exists: true,
                updatedAt: 0,
              )
            : null);

        await tester.pumpWidget(MaterialApp(
          theme:
              buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
          home: ConfigPage(
              proxyRunning: false,
              service: service,
              scanCode: (_) async {
                expect(fromClipboard, isFalse);
                return scenario.raw;
              }),
        ));
        await tester.pumpAndSettle();
        final addButton = find.byTooltip('添加配置');
        final ink = tester.widget<InkWell>(
            find.descendant(of: addButton, matching: find.byType(InkWell)));
        expect(ink.borderRadius, BorderRadius.circular(16));
        await tester.tap(addButton);
        await tester.pump();
        final scanItem = find.text('扫描二维码');
        final menuMaterial = tester.widget<Material>(find.ancestor(
            of: scanItem,
            matching: find.byWidgetPredicate((widget) =>
                widget is Material && widget.type == MaterialType.card)));
        expect(menuMaterial.elevation, 0);
        expect(menuMaterial.shadowColor, Colors.transparent);
        final menu = ModalRoute.of(tester.element(scanItem))!;
        expect(menu.transitionDuration, Duration.zero);
        expect(menu.reverseTransitionDuration, Duration.zero);
        expect(menu.animation!.status, AnimationStatus.completed);
        final scan = tester.getCenter(scanItem);
        final clipboard = tester.getCenter(find.text('从粘贴板导入'));
        final local = tester.getCenter(find.text('添加本地配置'));
        expect(scan.dy, lessThan(clipboard.dy));
        expect(clipboard.dy, lessThan(local.dy));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(clipboardReads, fromClipboard ? 1 : 0);

        if (scenario.operation == null) {
          expect(service.changes, isEmpty);
          expect(find.textContaining('订阅链接重复'), findsOneWidget);
        } else {
          final (operation, id, value) = service.changes.single;
          expect(operation, scenario.operation);
          expect(
              id,
              scenario.operation == 'add'
                  ? null
                  : (scenario.hasConfig ? 'active' : null));
          expect(value, scenario.raw == _node ? contains('Scanned') : _airport);
        }
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
      });
    }
  }
}
