import 'package:mclash/subscription_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/config_management.dart';
import 'package:mclash/config_management_page.dart';
import 'package:mclash/subscription_filter.dart';

const source = '''
proxies: [{name: JP, type: http, server: example.com, port: 80}]
proxy-groups:
  - {name: 🚀 国内, type: select, proxies: [DIRECT, JP]}
  - {name: 🌍 国外, type: select, proxies: [JP]}
  - {name: Custom, type: select, proxies: [JP]}
rules: ['MATCH,🌍 国外']
''';
void main() {
  test('subscription refresh retains builtin policies', () {
    for (final policies in <List<String>>[
      [],
      ['DIRECT'],
      ['REJECT'],
      ['DIRECT', 'REJECT']
    ]) {
      var previous = updateConfigGroup(
          source, {'name': 'Custom', 'type': 'select'},
          oldName: 'Custom',
          filter: '^JP',
          includeDirect: policies.contains('DIRECT'),
          includeReject: policies.contains('REJECT'));
      for (var i = 0; i < 2; i++) {
        previous = buildSubscriptionConfig(source,
            'proxies: [{name: JP, type: http, server: example.org, port: 80}]',
            previousConfig: previous);
        expect(configGroups(previous).last['proxies'], [...policies, 'JP']);
      }
    }
  });

  test('four builtin choices survive filter changes rename and delete', () {
    for (final policies in <List<String>>[
      [],
      ['DIRECT'],
      ['REJECT'],
      ['DIRECT', 'REJECT']
    ]) {
      var content = updateConfigGroup(
          source, {'name': 'Custom', 'type': 'select'},
          oldName: 'Custom',
          filter: '^JP',
          includeDirect: policies.contains('DIRECT'),
          includeReject: policies.contains('REJECT'));
      expect(configGroups(content).last['proxies'], [...policies, 'JP']);
      content = editSubscriptionFilter(content, 'Custom', '^JP');
      expect(configGroups(content).last['proxies'], [...policies, 'JP']);
      content = updateConfigGroup(
          content, {'name': 'Renamed', 'type': 'select'},
          oldName: 'Custom');
      expect(
          groupBuiltinPolicies(content, configGroups(content).last), policies);
      expect(readGroupRejectOptions(content).containsKey('Custom'), false);
      content = deleteConfigGroup(content, 'Renamed');
      expect(readGroupRejectOptions(content).containsKey('Renamed'), false);
    }
  });
  test('no nodes matched allows REJECT alone but not an empty group', () {
    final content = updateConfigGroup(
        source, {'name': 'Custom', 'type': 'select'},
        oldName: 'Custom',
        filter: 'NEVER',
        includeDirect: false,
        includeReject: true);
    expect(configGroups(content).last['proxies'], ['REJECT']);
    expect(
        () => updateConfigGroup(source, {'name': 'Custom', 'type': 'select'},
            oldName: 'Custom',
            filter: 'NEVER',
            includeDirect: false,
            includeReject: false),
        throwsFormatException);
  });
  test('existing member choices and legacy DIRECT flags are retained', () {
    expect(
        groupBuiltinPolicies(source, configGroups(source).first), ['DIRECT']);
    final legacy = writeGroupDirectOptions(source, {'Custom': true});
    expect(groupBuiltinPolicies(legacy, configGroups(legacy).last), ['DIRECT']);
    final rejected =
        source.replaceAll('proxies: [JP]}', 'proxies: [REJECT, JP]}');
    expect(groupBuiltinPolicies(rejected, configGroups(rejected).last),
        ['REJECT']);
  });
  testWidgets('visual builtin menu persists all choices and reopens correctly',
      (tester) async {
    final choices = {
      'off': <String>[],
      'DIRECT': ['DIRECT'],
      'REJECT': ['REJECT'],
      'DIRECT + REJECT': ['DIRECT', 'REJECT']
    };
    for (final entry in choices.entries) {
      String? saved;
      await tester.pumpWidget(MaterialApp(
          home: ConfigManagementPage(
              key: ValueKey(entry.key),
              content: source,
              mode: ConfigManagementMode.groups,
              onSave: (value) async {
                saved = value;
              })));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      final menu = find.widgetWithText(DropdownButtonFormField<String>, '内置策略');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.key).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final group = configGroups(saved!).singleWhere(
        (group) => group['name'] == 'Custom',
      );
      expect(group['proxies'], [...entry.value, 'JP']);
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      expect(tester.state<FormFieldState<String>>(menu).value,
          entry.value.join('+'));
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
