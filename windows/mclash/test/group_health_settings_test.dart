import 'package:yaml/yaml.dart';
import 'package:mclash/config_management_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/group_health_settings.dart';

void main() {
  testWidgets('auto manual auto preserves custom URL across save and reopen',
      (tester) async {
    var content = '''
proxies: []
proxy-groups:
  - name: 🚀 国内
    type: url-test
    proxies: [DIRECT]
    url: https://example.com/my-health
    interval: 300
rules: ['MATCH,🚀 国内']
''';
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: content,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              content = value;
            })));
    for (final type in ['select', 'url-test']) {
      await tester.tap(find.text('🚀 国内'));
      await tester.pumpAndSettle();
      expect(
          find.byWidgetPredicate((w) =>
              w is EditableText &&
              w.controller.text == 'https://example.com/my-health'),
          findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text(type).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final group = (loadYaml(content)['proxy-groups'] as List).single;
      expect(group['type'], type);
      expect(group['url'], 'https://example.com/my-health');
    }
    await tester.tap(find.text('🚀 国内'));
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate((w) =>
            w is EditableText &&
            w.controller.text == 'https://example.com/my-health'),
        findsOneWidget);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('saving each group type preserves common health values in YAML',
      (tester) async {
    for (final type in ['select', 'url-test', 'fallback', 'load-balance']) {
      String? saved;
      final content = '''
proxies: []
proxy-groups:
  - name: Health
    type: $type
    proxies: [DIRECT]
    url: https://example.com/check
    interval: 600
    timeout: 8123
    lazy: false
    expected-status: 200/302
    tolerance: 77
    strategy: round-robin
rules: ['MATCH,Health']
''';
      await tester.pumpWidget(MaterialApp(
          home: ConfigManagementPage(
              key: ValueKey(type),
              content: content,
              mode: ConfigManagementMode.groups,
              onSave: (value) async {
                saved = value;
              })));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Health'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final group = (loadYaml(saved!)['proxy-groups'] as List).single;
      expect(group['url'], 'https://example.com/check');
      expect(group['interval'], 600);
      expect(group['timeout'], 8123);
      expect(group['lazy'], false);
      expect(group['expected-status'].toString(), '200/302');
      expect(group['tolerance'], type == 'url-test' ? 77 : null);
      expect(group['strategy'], type == 'load-balance' ? 'round-robin' : null);
      expect(tester.takeException(), isNull);
    }
  });

  test('defaults and regional URLs', () {
    final s = GroupHealthSettings(null);
    expect(s.url, GroupHealthSettings.foreignUrl);
    expect(s.expectedStatus, '204');
    expect(s.timeout, '5000');
    expect(s.lazy, true);
    expect(s.tolerance, '50');
    expect(GroupHealthSettings({'name': '🚀 国内'}).url,
        GroupHealthSettings.domesticUrl);
    for (final type in ['select', 'url-test', 'fallback', 'load-balance']) {
      final group = <String, dynamic>{'type': type};
      expect(s.validate(type), isNull);
      s.apply(group, type);
      expect(group['interval'], type == 'select' ? 0 : 300);
      expect(group.containsKey('tolerance'), type == 'url-test');
      expect(group.containsKey('strategy'), type == 'load-balance');
    }
  });
  test('explicit old values survive including disabled manual checks', () {
    final original = <String, dynamic>{
      'url': 'https://example.com/check',
      'interval': 0,
      'timeout': 7000,
      'lazy': false,
      'expected-status': '200/302',
      'other': 42
    };
    final s = GroupHealthSettings(original);
    final group = Map<String, dynamic>.of(original);
    s.apply(group, 'select');
    expect(group, original);
    expect(s.validate('select'), isNull);
  });
  test('enabled manual checks retain settings and arbitrary status', () {
    final original = <String, dynamic>{
      'url': 'https://example.com/check',
      'interval': 123,
      'timeout': 6789,
      'lazy': false,
      'expected-status': '200/302'
    };
    final s = GroupHealthSettings(original);
    final group = Map<String, dynamic>.of(original);
    expect(s.periodic, true);
    s.apply(group, 'select');
    expect(group, original);
    s.expectedStatus = '*';
    expect(s.validate('select'), isNull);
  });
  test('custom URL defaults to unrestricted status; explicit status retained',
      () {
    final s = GroupHealthSettings(null);
    s.changeUrl('https://example.com/check');
    expect(s.expectedStatus, '');
    s.changeUrl(GroupHealthSettings.domesticUrl);
    expect(s.expectedStatus, '204');
    final old = GroupHealthSettings(
        {'url': 'https://example.com', 'expected-status': '200'});
    old.changeUrl(GroupHealthSettings.foreignUrl);
    expect(old.expectedStatus, '200');
  });
  test('type switching retains common parameters and removes exclusive fields',
      () {
    final s =
        GroupHealthSettings({'interval': 600, 'timeout': 9000, 'lazy': false});
    final group = <String, dynamic>{'strategy': 'round-robin', 'tolerance': 99};
    s.apply(group, 'url-test');
    expect(group['tolerance'], 50);
    expect(group.containsKey('strategy'), false);
    s.strategy = 'round-robin';
    s.apply(group, 'load-balance');
    expect(group['strategy'], 'round-robin');
    expect(group.containsKey('tolerance'), false);
    s.apply(group, 'fallback');
    expect(group['timeout'], 9000);
    expect(group['interval'], 600);
    expect(group['lazy'], false);
    expect(group.containsKey('strategy'), false);
  });
  test('validation rejects bad active fields and accepts status ranges', () {
    final s = GroupHealthSettings(null);
    s.url = 'ftp://example.com';
    expect(s.validate('url-test'), isNotNull);
    s.url = GroupHealthSettings.foreignUrl;
    s.interval = '-1';
    expect(s.validate('fallback'), isNotNull);
    s.interval = '300';
    s.timeout = '0';
    expect(s.validate('fallback'), isNotNull);
    s.timeout = '5000';
    s.expectedStatus = '299-200';
    expect(s.validate('fallback'), isNotNull);
    s.expectedStatus = '200/204/300-399';
    expect(s.validate('fallback'), isNull);
    s.tolerance = '-1';
    expect(s.validate('url-test'), isNotNull);
  });
  testWidgets('manual timer toggles advanced controls and type specific fields',
      (tester) async {
    final s = GroupHealthSettings(null);
    Future<void> show(String type) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: GroupHealthFields(settings: s, type: type)))));
      await tester.pumpAndSettle();
    }

    await show('select');
    expect(find.text('测速地址'), findsOneWidget);
    expect(find.text('检测间隔（秒）'), findsNothing);
    await tester.tap(find.text('定时检测'));
    await tester.pumpAndSettle();
    expect(find.text('检测间隔（秒）'), findsOneWidget);
    expect(find.text('高级设置'), findsOneWidget);
    await show('url-test');
    expect(find.text('切换容差（毫秒）'), findsOneWidget);
    expect(find.text('均衡策略'), findsNothing);
    await show('load-balance');
    expect(find.text('切换容差（毫秒）'), findsNothing);
    expect(find.text('均衡策略'), findsOneWidget);
    await show('fallback');
    expect(find.text('均衡策略'), findsNothing);
    expect(find.text('切换容差（毫秒）'), findsNothing);
  });
}
