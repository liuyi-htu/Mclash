import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:mclash/shared/config_menu_settings.dart';
import 'package:mclash/pages/config_page.dart';

const _config = '''
proxy-groups:
  - {name: 测试组, type: select, proxies: [DIRECT]}
rules: ['MATCH,测试组']
''';

class _MemoryPreferences extends ConfigMenuPreferences {
  Set<ConfigMenuAction> hidden = ConfigMenuAction.defaultHidden;

  @override
  Future<Set<ConfigMenuAction>> load() async => hidden;

  @override
  Future<void> save(Set<ConfigMenuAction> hidden) async {
    this.hidden = Set.unmodifiable(hidden);
  }
}

void main() {
  test('defaults and an explicitly empty hidden list survive reopening',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('menu-preferences-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/menu.json');
    ConfigMenuPreferences preferences() =>
        ConfigMenuPreferences(fileProvider: () async => file);

    expect(await preferences().load(), {
      ConfigMenuAction.host,
      ConfigMenuAction.prependProxy,
      ConfigMenuAction.groupIcons,
      ConfigMenuAction.dns,
    });
    await preferences().save({ConfigMenuAction.runtime});
    expect(await preferences().load(), {ConfigMenuAction.runtime});
    final store = preferences();
    await Future.wait([
      store.save({ConfigMenuAction.rules}),
      store.save({}),
    ]);
    expect(await store.load(), isEmpty);
    expect(await preferences().load(), isEmpty);
  });

  testWidgets('the active settings sheet saves only confirmed changes',
      (tester) async {
    final preferences = _MemoryPreferences();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (context) {
          return TextButton(
            onPressed: () => showHiddenConfigMenuDialog(context, preferences),
            child: const Text('设置'),
          );
        }),
      ),
    ));

    Future<void> openSettings() async {
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('选择需要隐藏的配置菜单项'), findsOneWidget);
    }

    Finder option(String name) => find.widgetWithText(CheckboxListTile, name);
    await openSettings();
    expect(tester.widget<CheckboxListTile>(option('代理组图标')).value, isTrue);
    expect(tester.widget<CheckboxListTile>(option('链式节点')).value, isTrue);
    expect(tester.widget<CheckboxListTile>(option('规则管理')).value, isFalse);
    await tester.tap(option('代理组图标'));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(preferences.hidden, contains(ConfigMenuAction.groupIcons));

    await openSettings();
    await tester.tap(option('代理组图标'));
    await tester.tap(option('规则管理'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(preferences.hidden, contains(ConfigMenuAction.rules));
    expect(preferences.hidden, isNot(contains(ConfigMenuAction.groupIcons)));
  });

  testWidgets('the config card uses saved visibility and opens its icon page',
      (tester) async {
    const native = MethodChannel('mclash/native');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(native, (call) async {
      return switch (call.method) {
        'getConfigs' => [
            {
              'id': 'active',
              'name': '配置甲',
              'type': 'local',
              'exists': true,
              'active': true,
              'updatedAt': 0
            },
          ],
        'getConfigContent' => _config,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(native, null));
    final preferences = _MemoryPreferences();
    await tester.pumpWidget(MaterialApp(
      home: ConfigPage(proxyRunning: false, menuPreferences: preferences),
    ));
    await tester.pumpAndSettle();

    Future<void> openCard() async {
      await tester.tap(find.text('配置甲'));
      await tester.pumpAndSettle();
    }

    await openCard();
    expect(find.text('规则管理'), findsOneWidget);
    expect(find.text('查看当前运行配置'), findsOneWidget);
    expect(find.text('代理组图标'), findsNothing);
    expect(find.text('链式节点'), findsNothing);
    expect(find.text('DNS 管理'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await preferences.save({...preferences.hidden, ConfigMenuAction.rules}
      ..remove(ConfigMenuAction.groupIcons)
      ..remove(ConfigMenuAction.prependProxy));
    await openCard();
    expect(find.text('规则管理'), findsNothing);
    expect(find.text('代理组图标'), findsOneWidget);
    expect(find.text('链式节点'), findsOneWidget);
    await tester.tap(find.text('代理组图标'));
    await tester.pumpAndSettle();
    expect(find.text('配置甲'), findsNothing);
    expect(find.text('暂无代理组图标'), findsOneWidget);
    expect(find.byTooltip('新增图标'), findsOneWidget);
  });
}
