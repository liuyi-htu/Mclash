import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/config_management_page.dart';
import 'package:mclash/shared/config_management.dart';
import 'package:mclash/shared/management_panel.dart';
import 'package:mclash/shared/rule_provider_management.dart';
import 'package:mclash/shared/subscription_filter.dart';
import 'package:yaml/yaml.dart';
import 'config_management_test.dart' show source;

Future<void> _selectPill(WidgetTester tester, int index) async {
  final pill = find.byKey(ValueKey('management-pill-$index'));
  await tester.ensureVisible(pill);
  await tester.pumpAndSettle();
  await tester.tap(pill);
  await tester.pumpAndSettle();
}

void _expectPillCount(String label, int count) {
  final pill = find.ancestor(
    of: find.text(label),
    matching: find.byType(InkWell),
  );
  expect(
      find.descendant(of: pill, matching: find.text('$count')), findsOneWidget);
}

void main() {
  testWidgets('group handles reorder locked groups and persist on reopening',
      (tester) async {
    final content = '# Mclash 链路代理组: {"链路":["JP"]}\n'
        '${source.replaceFirst('rules:', '  - {name: 链路, type: select, proxies: [JP]}\nrules:')}';
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: content,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saved = value;
            })));
    await tester.pumpAndSettle();
    await _selectPill(tester, 2);
    expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));
    final first = tester.getCenter(find.byIcon(Icons.drag_handle).first);
    final gesture = await tester
        .startGesture(tester.getCenter(find.byIcon(Icons.drag_handle).last));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    await gesture.moveTo(first);
    await tester.pump(const Duration(milliseconds: 500));
    expectShadowlessDrag(tester, '链路');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(configGroups(saved!).map((group) => group['name']),
        ['链路', '🚀 国内', '自选']);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: saved!,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {})));
    await _selectPill(tester, 2);
    expect(tester.getTopLeft(find.text('链路')).dy,
        lessThan(tester.getTopLeft(find.text('🚀 国内')).dy));
    expect(find.byType(Switch), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed group reorder keeps the previous order', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              throw StateError('保存失败');
            })));
    await _selectPill(tester, 2);
    tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        // Use the same callback as the page for older Flutter compatibility.
        // ignore: deprecated_member_use
        .onReorder!(0, 2);
    await tester.pumpAndSettle();
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(tester.getTopLeft(find.text('🚀 国内')).dy,
        lessThan(tester.getTopLeft(find.text('自选')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('regional groups hide delete actions and lock only their names',
      (tester) async {
    final content = source
        .replaceAll('name: 自选', 'name: 🌍 国外')
        .replaceAll('example.org,自选', 'example.org,🌍 国外');
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: content,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {})));
    final totalGroups = 2 + optionalDefaultGroupNames.length;
    _expectPillCount('已启用', 2);
    _expectPillCount('已停用', optionalDefaultGroupNames.length);
    _expectPillCount('全部', totalGroups);
    await _selectPill(tester, 2);
    for (var index = 0; index < 2; index++) {
      final toggle = tester.widget<Switch>(find.byType(Switch).at(index));
      expect(toggle.value, isTrue);
      expect(toggle.onChanged, isNull);
    }
    await _selectPill(tester, 1);
    expect(find.text('🧠 AI 服务'), findsOneWidget);
    expect(find.text(youtubeGroup), findsOneWidget);
    expect(find.text(telegramGroup), findsOneWidget);
    final ytToggle = tester.widget<Switch>(find.descendant(
      of: find.widgetWithText(ManagementGlassCard, youtubeGroup),
      matching: find.byType(Switch),
    ));
    expect(ytToggle.value, isFalse);
    expect(ytToggle.onChanged, isNotNull);
    await _selectPill(tester, 0);
    for (final name in ['🚀 国内', '🌍 国外']) {
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField).first).enabled,
          false);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('optional groups toggle and delete through the editor',
      (tester) async {
    var content = source
        .replaceAll('name: 自选', 'name: 🌍 国外')
        .replaceAll('example.org,自选', 'example.org,🌍 国外');

    Future<void> openGroups() => tester.pumpWidget(MaterialApp(
          home: ConfigManagementPage(
            content: content,
            mode: ConfigManagementMode.groups,
            onSave: (value) async => content = value,
          ),
        ));

    await openGroups();
    await _selectPill(tester, 2);
    await Scrollable.ensureVisible(
      tester.element(find.text(youtubeGroup)),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(youtubeGroup));
    await tester.pumpAndSettle();
    final regex = find.widgetWithText(TextField, '正则表达式');
    await tester.ensureVisible(regex);
    await tester.enterText(regex, '国内');
    expect(tester.widget(find.widgetWithText(TextButton, '删除')),
        isA<TextButton>());
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
        configGroups(content)
            .singleWhere((group) => group['name'] == youtubeGroup)['proxies'],
        ['🚀 国内']);
    final youtube = find.widgetWithText(ManagementGlassCard, youtubeGroup);
    final toggle = find.descendant(of: youtube, matching: find.byType(Switch));
    final dragHandle =
        find.descendant(of: youtube, matching: find.byIcon(Icons.drag_handle));
    expect(
        tester.getCenter(toggle).dx, lessThan(tester.getCenter(dragHandle).dx));

    await Scrollable.ensureVisible(
      tester.element(toggle),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    _expectPillCount('已启用', 3);
    _expectPillCount('全部', 2 + optionalDefaultGroupNames.length);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await Scrollable.ensureVisible(
      tester.element(find.text(telegramGroup)),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(telegramGroup));
    await tester.pumpAndSettle();
    final nameField = find.widgetWithText(TextField, '名称');
    expect(tester.widget<TextField>(nameField).controller!.text, telegramGroup);
    await tester.enterText(nameField, 'Telegram');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text(telegramGroup), findsNothing);
    await Scrollable.ensureVisible(
      tester.element(find.text('Telegram')),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Telegram'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('删除')).dx,
        greaterThan(tester.getCenter(find.text('取消')).dx));
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await openGroups();
    _expectPillCount('已启用', 3);
    _expectPillCount('全部', 1 + optionalDefaultGroupNames.length);
    await _selectPill(tester, 2);
    expect(find.text('Telegram'), findsNothing);
    expect(
        tester
            .widget<Switch>(find.descendant(
              of: find.widgetWithText(ManagementGlassCard, youtubeGroup),
              matching: find.byType(Switch),
            ))
            .value,
        isTrue);
  });

  testWidgets('group reset sits under the list and requires confirmation',
      (tester) async {
    final content = source.replaceFirst('example.org,自选', 'example.org,DIRECT');
    final template = addMissingDefaultConfigGroups(
        content.replaceFirst('name: 自选', 'name: 🌍 国外'));
    String? saved;
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: content,
        mode: ConfigManagementMode.groups,
        loadDefaultConfig: () async => template,
        onSave: (value) async => saved = value,
      ),
    ));
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认代理组'));
    await tester.pumpAndSettle();
    expect(find.text('恢复默认代理组？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认代理组'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    _expectPillCount('已启用', 2);
    _expectPillCount('全部', 2 + optionalDefaultGroupNames.length);
    expect(configRules(saved!), configRules(content));
  });

  testWidgets('new group uses an empty regex and automatically saves',
      (tester) async {
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saved = value;
            })));
    _expectPillCount('已启用', 2);
    _expectPillCount('全部', 2);
    await tester.tap(find.byTooltip('新增代理组'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '新建');
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configGroups(saved!).last['proxies'], ['北京', 'JP']);
    expect(readSubscriptionFilters(saved!)['新建'], '');
    _expectPillCount('已启用', 3);
    _expectPillCount('全部', 3);
    expect(find.text('新建'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'editing a group shows only current members without selection controls',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {})));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('JP'), findsOneWidget);
    expect(find.text('北京'), findsNothing);
    expect(find.textContaining('保存正则后重新匹配'), findsNothing);
    expect(find.text('当前成员'), findsNothing);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('disabled rule can be edited, reordered, restored and deleted',
      (tester) async {
    var saved = 'rules:\n'
        '  - DOMAIN-SUFFIX,one.example,DIRECT\n'
        '  - DOMAIN-SUFFIX,two.example,DIRECT\n'
        '  - MATCH,DIRECT\n';
    Widget page() => MaterialApp(
          home: ConfigManagementPage(
              content: saved,
              mode: ConfigManagementMode.rules,
              onSave: (content) async => saved = content),
        );
    await tester.pumpWidget(page());
    await _selectPill(tester, 2);
    _expectPillCount('已启用', 3);
    _expectPillCount('全部', 3);
    expect(find.byType(ManagementGlassCard), findsNWidgets(3));
    expect(tester.getCenter(find.byType(Switch).first).dx,
        lessThan(tester.getCenter(find.byIcon(Icons.drag_handle).first).dx));
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);
    await tester.tap(find.byType(Switch).at(1));
    await tester.pumpAndSettle();
    expect(effectiveConfigRules(saved),
        ['DOMAIN-SUFFIX,one.example,DIRECT', 'MATCH,DIRECT']);

    _expectPillCount('已启用', 2);
    _expectPillCount('已停用', 1);
    _expectPillCount('全部', 3);
    final active = tester.widget<Text>(find.text('one.example'));
    final inactive = tester.widget<Text>(find.text('two.example'));
    expect(inactive.style?.color, isNotNull);
    expect(inactive.style?.color, isNot(active.style?.color));
    await tester.tap(find.text('two.example'));
    await tester.pumpAndSettle();
    final cancel = tester.getCenter(find.text('取消'));
    final delete = tester.getCenter(find.text('删除'));
    final save = tester.getCenter(find.text('保存'));
    expect(cancel.dx, lessThan(delete.dx));
    expect(delete.dx, lessThan(save.dx));
    await tester.enterText(find.byType(TextField).first, 'edited.example');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRuleEntries(saved)[1].enabled, isFalse);

    final first = tester.getCenter(find.byIcon(Icons.drag_handle).first);
    final drag = await tester
        .startGesture(tester.getCenter(find.byIcon(Icons.drag_handle).at(1)));
    await tester.pump();
    await drag.moveBy(const Offset(0, -20));
    await tester.pump();
    await drag.moveTo(first);
    await tester.pump(const Duration(milliseconds: 500));
    expectShadowlessDrag(tester, 'edited.example');
    await drag.up();
    await tester.pumpAndSettle();
    expect(configRuleEntries(saved).first.text,
        'DOMAIN-SUFFIX,edited.example,DIRECT');
    expect(configRuleEntries(saved).first.enabled, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    await _selectPill(tester, 2);
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(effectiveConfigRules(saved).first,
        'DOMAIN-SUFFIX,edited.example,DIRECT');

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('edited.example'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(configRules(saved),
        ['DOMAIN-SUFFIX,one.example,DIRECT', 'MATCH,DIRECT']);
  });

  testWidgets('both lists fit narrow dark layouts with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const match = '((NETWORK,UDP),(DST-PORT,8443),(NOT,((GEOSITE,CN))))';
    const group = '名字很长的代理组-Local-Test-Group';
    const content = '''
proxy-groups:
  - {name: $group, type: select, proxies: [DIRECT]}
rules:
  - mclash-disabled: AND,$match,REJECT
  - GEOIP,CN,$group,no-resolve,src
  - MATCH,DIRECT
''';
    Future<void> show(ConfigManagementMode mode) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!,
            ),
            home: ConfigManagementPage(
              key: ValueKey(mode),
              content: content,
              mode: mode,
              onSave: (_) async {},
            ),
          ),
        );
    await show(ConfigManagementMode.rules);
    await _selectPill(tester, 2);
    expect(
        tester.widget<Text>(find.text(match)).overflow, TextOverflow.ellipsis);
    expect(find.byTooltip('AND,$match,REJECT'), findsOneWidget);
    expect(find.text('GEOIP'), findsOneWidget);
    expect(find.text('$group · no-resolve · src'), findsOneWidget);
    final handle = tester.getCenter(find.byIcon(Icons.drag_handle).first);
    final title = tester.getTopLeft(find.text(match));
    final toggle = tester.getCenter(find.byType(Switch).first);
    expect(title.dx, lessThan(toggle.dx));
    expect(toggle.dx, lessThan(handle.dx));
    expect(find.byType(ManagementGlassCard), findsNWidgets(3));
    expect(find.byTooltip('新增规则'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await show(ConfigManagementMode.groups);
    await _selectPill(tester, 2);
    expect(find.byType(ManagementGlassCard), findsOneWidget);
    expect(find.text(group), findsOneWidget);
    expect(find.text('select'), findsOneWidget);
    expect(find.text('1 个成员'), findsOneWidget);
    expect(tester.getCenter(find.byIcon(Icons.drag_handle)).dx, handle.dx);
    expect(find.byType(Switch), findsOneWidget);
    expect(tester.getCenter(find.byType(Switch)).dx, toggle.dx);
    expect(find.byTooltip('新增代理组'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rule aliases leave the original parameters editable',
      (tester) async {
    const udp =
        'AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((GEOSITE,CN)))),REJECT';
    const ads = 'GEOSITE,category-ads-all,REJECT';
    const ai = 'GEOSITE,category-ai-!cn,DIRECT';
    const source = 'rules:\n'
        '  - mclash-disabled: $ads\n'
        '  - mclash-disabled: $udp\n'
        '  - GEOSITE,category-ads-all,DIRECT\n'
        '  - $ai\n'
        '  - MATCH,DIRECT\n';
    var saved = source;
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: source,
        mode: ConfigManagementMode.rules,
        onSave: (content) async => saved = content,
      ),
    ));
    await _selectPill(tester, 2);
    expect(find.text('广告过滤'), findsOneWidget);
    expect(find.text('国外 AI 服务'), findsOneWidget);
    expect(find.text('国外 UDP 443 拦截'), findsOneWidget);
    expect(find.text('category-ads-all'), findsOneWidget);

    await tester.tap(find.text('广告过滤'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'category-ads-all');
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text, ads);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRuleEntries(saved).first.enabled, isFalse);

    await tester.tap(find.text('国外 UDP 443 拦截'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text, udp);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('国外 AI 服务'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'category-ai-!cn');
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text, ai);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRules(saved), configRules(source));
    expect(effectiveConfigRules(saved), effectiveConfigRules(source));

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(effectiveConfigRules(saved).first, ads);
    expect(find.text('广告过滤'), findsOneWidget);
  });

  testWidgets(
      'RULE-SET rule toggle bidirectionally syncs provider and inline dialog manages provider',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var saved = '''
dns:
  nameserver-policy:
    "rule-set:geosite-cn": ["https://dns.alidns.com/dns-query"]
rule-providers:
  geosite-ads:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/ads.mrs
    mclash-disabled: true
  geosite-ai:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/ai.mrs
  geosite-cn:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/cn.mrs
rules:
  - mclash-disabled: RULE-SET,geosite-ads,REJECT
  - mclash-disabled: AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((RULE-SET,geosite-cn)))),REJECT
  - RULE-SET,geosite-ai,DIRECT
  - MATCH,DIRECT
''';
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: saved,
        mode: ConfigManagementMode.rules,
        onSave: (content) async => saved = content,
      ),
    ));
    await _selectPill(tester, 2);
    expect(find.text('广告过滤'), findsOneWidget);
    expect(find.text('国外 UDP 443 拦截'), findsOneWidget);
    expect(find.text('国外 AI 服务'), findsOneWidget);

    // Enabling ads rule enables geosite-ads provider.
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(saved, isNot(contains('mclash-disabled: true')));

    // Disabling ads rule again marks geosite-ads provider mclash-disabled: true.
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(saved, contains('mclash-disabled: true'));

    // Non-RULE-SET rule dialog does not show or require URL field.
    await tester.tap(find.byTooltip('新增规则'));
    await tester.pumpAndSettle();
    expect(find.text('下载链接'), findsNothing);
    expect(find.text('规则集配置'), findsNothing);

    // Switching rule type to RULE-SET reveals inline rule-provider section.
    await tester.tap(find.text('DOMAIN-SUFFIX').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('RULE-SET').last);
    await tester.tap(find.text('RULE-SET').last);
    await tester.pumpAndSettle();
    expect(find.text('规则集配置'), findsOneWidget);
    expect(find.text('下载链接'), findsOneWidget);

    await tester.enterText(
        find.widgetWithText(TextField, '规则集名称'), 'my-custom');
    await tester.enterText(find.widgetWithText(TextField, '下载链接'),
        'https://v6.gh-proxy.org/https://example.org/custom.mrs');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final afterAdd = loadYaml(saved) as Map;
    expect(afterAdd['rule-providers']['my-custom']['path'],
        './ruleset/my-custom.mrs');
    expect((afterAdd['rules'] as List), contains('RULE-SET,my-custom,DIRECT'));

    // Editing my-custom rule and deleting it cleans up the orphaned provider.
    await tester.tap(find.text('my-custom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    final afterDelete = loadYaml(saved) as Map;
    expect((afterDelete['rule-providers'] as Map).containsKey('my-custom'),
        isFalse);

    // Editing a rule referencing a shared DNS provider shows a hint and renames both.
    const withShared = '''
dns:
  nameserver-policy:
    "rule-set:geosite-cn": ["https://dns.alidns.com/dns-query"]
rule-providers:
  geosite-cn:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/cn.mrs
rules:
  - RULE-SET,geosite-cn,DIRECT
  - MATCH,DIRECT
''';
    var renamedSaved = withShared;
    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('rename-shared'),
      home: ConfigManagementPage(
        content: withShared,
        mode: ConfigManagementMode.rules,
        onSave: (content) async => renamedSaved = content,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('geosite-cn'));
    await tester.pumpAndSettle();
    expect(find.textContaining('DNS 策略'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, '规则集名称'), 'geosite-cn-renamed');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final afterRename = loadYaml(renamedSaved) as Map;
    expect(
        (afterRename['rule-providers'] as Map)
            .containsKey('geosite-cn-renamed'),
        isTrue);
    expect(
        (afterRename['dns']['nameserver-policy'] as Map)
            .containsKey('rule-set:geosite-cn-renamed'),
        isTrue);
    expect((afterRename['rules'] as List),
        contains('RULE-SET,geosite-cn-renamed,DIRECT'));

    // Switching dropdown to shared DNS provider then typing a new name aligns
    // reference hint and rename target with initialProviderName (geosite-ai).
    var switchSaved = '''
dns:
  nameserver-policy:
    "rule-set:geosite-cn": ["https://dns.alidns.com/dns-query"]
rule-providers:
  geosite-ai:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/ai.mrs
  geosite-cn:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/cn.mrs
rules:
  - RULE-SET,geosite-ai,DIRECT
  - RULE-SET,geosite-cn,DIRECT
  - MATCH,DIRECT
''';
    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('hint-align'),
      home: ConfigManagementPage(
        content: switchSaved,
        mode: ConfigManagementMode.rules,
        onSave: (content) async => switchSaved = content,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('国外 AI 服务'));
    await tester.pumpAndSettle();
    expect(find.textContaining('DNS 策略'), findsNothing);
    await tester.tap(find.byTooltip('选择已有规则集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('geosite-cn').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('DNS 策略'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, '规则集名称'), 'geosite-ai-new');
    await tester.pumpAndSettle();
    expect(find.textContaining('DNS 策略'), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final afterSwitchRename = loadYaml(switchSaved) as Map;
    expect(
        (afterSwitchRename['rule-providers'] as Map)
            .containsKey('geosite-ai-new'),
        isTrue);
    expect(
        (afterSwitchRename['rule-providers'] as Map).containsKey('geosite-cn'),
        isTrue);
    expect(
        (afterSwitchRename['dns']['nameserver-policy'] as Map)
            .containsKey('rule-set:geosite-cn'),
        isTrue);
  });

  testWidgets('MATCH stays last and only its policy can be changed',
      (tester) async {
    var saves = 0;
    var saved = 'rules:\n'
        '  - match,DIRECT\n'
        '  - DOMAIN,first.example,DIRECT\n'
        '  - DOMAIN,second.example,DIRECT\n';
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: saved,
        mode: ConfigManagementMode.rules,
        onSave: (value) async {
          saved = value;
          saves++;
        },
      ),
    ));
    await _selectPill(tester, 2);
    final fallback = find.text('匹配其余流量');
    expect(tester.getCenter(fallback).dy,
        greaterThan(tester.getCenter(find.text('second.example')).dy));
    expect(tester.widget<Switch>(find.byType(Switch).last).onChanged, isNull);
    expect(
        tester
            .widget<ReorderableDragStartListener>(
                find.byType(ReorderableDragStartListener).last)
            .enabled,
        isFalse);
    final reorder = tester
        .widget<ReorderableListView>(find.byType(ReorderableListView))
        // ignore: deprecated_member_use
        .onReorder!;
    reorder(2, 0);
    await tester.pumpAndSettle();
    expect(saves, 0);
    reorder(0, 3);
    await tester.pumpAndSettle();
    expect(configRules(saved), [
      'DOMAIN,second.example,DIRECT',
      'DOMAIN,first.example,DIRECT',
      'match,DIRECT'
    ]);

    await tester.tap(fallback);
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsNothing);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull);
    expect(
        tester
            .widget<DropdownButton<String>>(
                find.byType(DropdownButton<String>).first)
            .onChanged,
        isNull);
    await tester.tap(find.byType(DropdownButton<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('REJECT').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRules(saved).last, 'MATCH,REJECT');
    expect(saves, 2);
  });

  testWidgets('an existing MATCH blocks duplicates from either rule editor',
      (tester) async {
    var saves = 0;
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: source,
        mode: ConfigManagementMode.rules,
        onSave: (_) async {
          saves++;
        },
      ),
    ));
    for (final openEditor in [
      find.byTooltip('新增规则'),
      find.text('example.org'),
    ]) {
      await tester.tap(openEditor);
      await tester.pumpAndSettle();
      final types = tester
          .widget<DropdownButton<String>>(
              find.byType(DropdownButton<String>).first)
          .items!;
      expect(types.map((item) => item.value), isNot(contains('MATCH')));
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'mAtCh,REJECT');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('只能添加一条 MATCH 兜底规则'), findsOneWidget);
      expect(saves, 0);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('a profile without MATCH can add its first fallback',
      (tester) async {
    var saved = 'rules: []\n';
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: saved,
        mode: ConfigManagementMode.rules,
        onSave: (value) async => saved = value,
      ),
    ));
    await tester.tap(find.byTooltip('新增规则'));
    await tester.pumpAndSettle();
    final types = tester
        .widget<DropdownButton<String>>(
            find.byType(DropdownButton<String>).first)
        .items!;
    expect(types.map((item) => item.value), contains('MATCH'));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'MATCH,DIRECT');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRules(saved), ['MATCH,DIRECT']);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
  });

  testWidgets('rule footer restores the defaults only after confirmation',
      (tester) async {
    const defaults = 'rules:\n'
        '  - mclash-disabled: DOMAIN,optional.example,REJECT\n'
        '  - MATCH,REJECT\n';
    var loads = 0;
    final saves = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: source,
        mode: ConfigManagementMode.rules,
        loadDefaultConfig: () async {
          loads++;
          return defaults;
        },
        onSave: (content) async => saves.add(content),
      ),
    ));

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认规则'));
    await tester.pumpAndSettle();
    expect(find.text('恢复默认规则？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(loads, 0);
    expect(saves, isEmpty);
    expect(find.text('example.org'), findsOneWidget);

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认规则'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(loadYaml(saves.single)['rules'], loadYaml(defaults)['rules']);
    expect(configGroups(saves.single), configGroups(source));
    expect(find.text('example.org'), findsNothing);
    _expectPillCount('已启用', 1);
    _expectPillCount('全部', 2);
  });

  testWidgets('rule add and drag ordering persist correctly', (tester) async {
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.rules,
            onSave: (value) async {
              saved = value;
            })));
    await _selectPill(tester, 2);
    await tester.tap(find.byTooltip('新增规则'));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsNothing);
    await tester.enterText(find.byType(TextField), 'new.example');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configRules(saved!)[1], 'DOMAIN-SUFFIX,new.example,DIRECT');
    expect(configRules(saved!).last, 'MATCH,DIRECT');
    final first = tester.getCenter(find.byIcon(Icons.drag_handle).first);
    final gesture = await tester
        .startGesture(tester.getCenter(find.byIcon(Icons.drag_handle).at(1)));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();
    await gesture.moveTo(first);
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(configRules(saved!).first, 'DOMAIN-SUFFIX,new.example,DIRECT');
    expect(tester.takeException(), isNull);
  });
  testWidgets('regex settings edits any named group', (tester) async {
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saved = value;
            })));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '正则表达式'), '^北');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(readSubscriptionFilters(saved!)['自选'], '^北');
    expect(loadYaml(saved!)['proxy-groups'][1]['proxies'], ['北京']);
    expect(find.text('编辑代理组'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('DIRECT off persists and survives regex matching and reopening',
      (tester) async {
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source
                .replaceFirst('name: 北京, type: http',
                    'name: 北京, type: http, server: 10.0.0.1')
                .replaceFirst('name: JP, type: http',
                    'name: JP, type: http, server: 10.0.0.2'),
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saved = value;
            })));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    final direct = find.widgetWithText(DropdownButtonFormField<String>, '内置策略');
    final ipFilter =
        find.widgetWithText(DropdownButtonFormField<String>, 'IP 筛选');
    expect(
        tester.getTopLeft(direct).dy, lessThan(tester.getTopLeft(ipFilter).dy));
    expect(
        tester.getTopLeft(ipFilter).dy,
        lessThan(
            tester.getTopLeft(find.widgetWithText(TextField, '正则表达式')).dy));
    expect(tester.state<FormFieldState<String>>(ipFilter).value, '');
    await tester.tap(ipFilter);
    await tester.pumpAndSettle();
    expect(find.text('v4'), findsOneWidget);
    expect(find.text('v6'), findsOneWidget);
    expect(find.text('port'), findsOneWidget);
    expect(find.text('xxx.*'), findsOneWidget);
    final portOption = tester.getTopLeft(find.text('port')).dy;
    expect(portOption, greaterThan(tester.getTopLeft(find.text('v6')).dy));
    expect(portOption, lessThan(tester.getTopLeft(find.text('xxx.*')).dy));
    await tester.tap(find.text('v4'));
    await tester.pumpAndSettle();
    await tester.tap(direct);
    await tester.pumpAndSettle();
    await tester.tap(find.text('off').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '正则表达式'), '^北');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(configGroups(saved!)[1]['proxies'], ['北京']);
    expect(readGroupIpFilters(saved!), {'自选': 'ipv4'});
    expect(readGroupDirectOptions(saved!)['自选'], false);
    expect(
        configGroups(editSubscriptionFilter(saved!, '自选', '^JP'))[1]['proxies'],
        ['JP']);
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('group-builtin-policy')),
            matching: find.text('off')),
        findsOneWidget);
    expect(find.text('v4'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Port accepts several values and restores existing port filters',
      (tester) async {
    final content = source
        .replaceFirst('name: 北京, type: http', 'name: 北京, type: http, port: 80')
        .replaceFirst(
            'name: JP, type: http', 'name: JP, type: http, port: 443');
    String? saved;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: '# Mclash 代理组 IP 筛选: {"自选":"port80"}\n$content',
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saved = value;
            })));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, '1–65535');
    expect(tester.widget<TextField>(field).decoration!.hintText, isNull);
    expect(tester.widget<TextField>(field).controller!.text, '80');
    await tester.enterText(field, '80, 65536');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saved, isNull);
    expect(find.text('请输入 1–65535 的端口号，多个端口用逗号分隔'), findsOneWidget);
    await tester.enterText(field, '80，443, 80');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(readGroupIpFilters(saved!), {'自选': 'port:80,443'});
    expect(configGroups(saved!)[1]['proxies'], ['北京', 'JP']);
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, '80, 443');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('invalid regex stays in the edit dialog without saving',
      (tester) async {
    var saves = 0;
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {
              saves++;
            })));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '正则表达式'), '[');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saves, 0);
    expect(find.text('编辑代理组'), findsOneWidget);
    expect(find.textContaining('FormatException'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '正则表达式'), '^JP');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(saves, 1);
    expect(find.text('编辑代理组'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed save keeps the existing configuration', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: source,
            mode: ConfigManagementMode.rules,
            onSave: (value) async {
              throw StateError('内核校验失败');
            })));
    await tester.tap(find.text('example.org'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(find.text('example.org'), findsOneWidget);
    expect(find.textContaining('内核校验失败'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('group dialog scrolls on a small screen with the keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 600);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.reset);
    final content =
        source.replaceAll('name: 自选, type: select', 'name: 自选, type: url-test');
    await tester.pumpWidget(MaterialApp(
        home: ConfigManagementPage(
            content: content,
            mode: ConfigManagementMode.groups,
            onSave: (value) async {})));
    await tester.tap(find.text('自选'));
    await tester.pumpAndSettle();
    expect(find.text('保存'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'switching to existing file provider then typing new name resets to http without clobbering original provider',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const yaml = '''
proxy-groups:
  - name: 自选
    type: select
    proxies: [DIRECT]
rule-providers:
  foo:
    type: http
    behavior: domain
    format: mrs
    url: https://example.org/foo.mrs
    path: ./ruleset/foo.mrs
  bar:
    type: file
    behavior: domain
    format: yaml
    path: ./ruleset/bar.yaml
rules:
  - RULE-SET,foo,DIRECT
  - MATCH,DIRECT
''';
    var saved = yaml;
    await tester.pumpWidget(MaterialApp(
      home: ConfigManagementPage(
        content: yaml,
        mode: ConfigManagementMode.rules,
        onSave: (content) async => saved = content,
      ),
    ));
    await tester.tap(find.text('foo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('选择已有规则集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('bar').last);
    await tester.pumpAndSettle();
    expect(find.text('来源：file'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, '规则集名称'),
      'baz',
    );
    await tester.pumpAndSettle();
    expect(find.text('来源：file'), findsNothing);
    expect(find.widgetWithText(TextField, '下载链接'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, '下载链接'),
      'https://example.org/baz.mrs',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final providers = configRuleProviders(saved);
    expect(providers.containsKey('baz'), isTrue);
    expect(providers['baz']!['type'], 'http');
    expect(providers['baz']!['url'], 'https://example.org/baz.mrs');
    expect(providers['bar']!['type'], 'file');
    expect(providers.containsKey('foo'), isFalse);
  });
}

void expectShadowlessDrag(WidgetTester tester, String title) {
  final card = find.ancestor(of: find.text(title), matching: find.byType(Card));
  final material = tester.widget<Material>(
      find.descendant(of: card, matching: find.byType(Material)).first);
  expect(material.shadowColor, Colors.transparent);
  expect(
      find.ancestor(
          of: card,
          matching: find.byWidgetPredicate(
              (widget) => widget is Material && widget.elevation > 0)),
      findsNothing);
}
