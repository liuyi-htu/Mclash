import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/pages/config_page.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/config_qr_value.dart';

const _node = 'socks5://example.com:1080#Scanned';
const _airport = 'https://airport.example/api/sub?token=test';
const _base = 'proxies: []\nproxy-groups: []\nrules: [MATCH,DIRECT]\n';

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
    const native = MethodChannel('mclash/native');
    platform.setMockMethodCallHandler(native, (call) async {
      expect(call.method, 'getConfigs');
      return <Object>[];
    });
    addTearDown(() => platform.setMockMethodCallHandler(native, null));

    await tester
        .pumpWidget(MaterialApp(home: const ConfigPage(proxyRunning: false)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('添加配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从粘贴板导入'));
    await tester.pumpAndSettle();
    expect(find.textContaining('粘贴板没有可导入的文本'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });

  for (final scenario in [
    (
      name: 'adds a node to the active config',
      raw: _node,
      hasConfig: true,
      existing: false,
      operation: 'saveConfigContent'
    ),
    (
      name: 'creates a config for a node',
      raw: _node,
      hasConfig: false,
      existing: false,
      operation: 'saveConfigContent'
    ),
    (
      name: 'adds an airport when only a local config exists',
      raw: _airport,
      hasConfig: true,
      existing: false,
      operation: 'addSubscription'
    ),
    (
      name: 'creates a config for an airport',
      raw: _airport,
      hasConfig: false,
      existing: false,
      operation: 'addSubscription'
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
        final profile = <String, Object?>{
          'id': 'active',
          'name': '当前配置',
          'type': scenario.existing ? 'subscription' : 'local',
          if (scenario.existing) 'url': _airport,
          'active': true,
          'exists': true,
        };
        final profiles = scenario.hasConfig ? [profile] : <Object>[];
        final changes = <MethodCall>[];
        const channel = MethodChannel('mclash/native');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getConfigs':
              return profiles;
            case 'getConfigContent':
            case 'getDefaultConfigContent':
              return _base;
            case 'saveConfigContent':
            case 'addSubscription':
            case 'editSubscriptionAirport':
            case 'refreshSubscription':
              changes.add(call);
              return [profile];
          }
          return null;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        await tester.pumpWidget(MaterialApp(
          theme:
              buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
          home: ConfigPage(
              proxyRunning: false,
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
          expect(changes, isEmpty);
          expect(find.textContaining('订阅链接重复'), findsOneWidget);
        } else {
          expect(changes.single.method, scenario.operation);
          final args = changes.single.arguments as Map;
          expect(
              args['id'],
              scenario.operation == 'addSubscription'
                  ? null
                  : (scenario.hasConfig ? 'active' : null));
          if (scenario.raw == _node) {
            expect(args['content'], contains('Scanned'));
          } else {
            expect(args['url'], _airport);
          }
        }
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
      });
    }
  }
}
