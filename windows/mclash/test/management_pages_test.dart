import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/add_action_button.dart';
import 'package:mclash/add_node_page.dart';
import 'package:mclash/app_appearance.dart';
import 'package:mclash/dialog_typography.dart';
import 'package:mclash/management_style.dart';

void main() {
  testWidgets('shared dialogs and management cards use Root control weights',
      (tester) async {
    final theme =
        buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash);
    await tester.pumpWidget(MaterialApp(
      theme: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          titleMedium: const TextStyle(fontWeight: FontWeight.w600),
          labelLarge: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      home: Scaffold(
        body: Column(children: [
          const ManagementCard(child: ListTile(title: Text('规则名称'))),
          DialogTypography(
            child: Builder(builder: (context) {
              final theme = Theme.of(context);
              expect(
                  theme.textTheme.titleMedium?.fontWeight, FontWeight.normal);
              expect(theme.textTheme.labelLarge?.fontWeight, FontWeight.normal);
              expect(theme.dialogTheme.titleTextStyle?.fontWeight,
                  FontWeight.w600);
              return const SizedBox();
            }),
          ),
        ]),
      ),
    ));
    expect(
        DefaultTextStyle.of(tester.element(find.text('规则名称'))).style.fontWeight,
        FontWeight.normal);
  });

  testWidgets('node dialog uses compact type and fits large text and keyboard',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 100);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final scenario in [
      (const Size(320, 640), 1.0),
      (const Size(320, 640), 1.8),
      (const Size(900, 360), 1.4),
    ]) {
      tester.view.physicalSize = scenario.$1;
      await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scenario.$2),
          ),
          child: child!,
        ),
        home: AddNodePage(
          nodes: const [],
          onDelete: (_) async => [],
          onSave: (_) async =>
              throw const FormatException('节点链接无效，请检查协议、地址和端口后重新粘贴完整的节点链接。'),
        ),
      ));
      await tester.tap(find.byTooltip('添加节点'));
      await tester.pumpAndSettle();
      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(dialog.titleTextStyle!.fontSize, 18);
      expect(
          tester.widget<TextField>(find.byType(TextField)).style!.fontSize, 14);
      expect(
          tester
              .getCenter(find
                  .descendant(
                      of: find.byType(AlertDialog),
                      matching: find.byType(Material))
                  .first)
              .dx,
          closeTo(scenario.$1.width / 2, 1));
      expect(
          tester
              .getCenter(find
                  .descendant(
                      of: find.byType(AlertDialog),
                      matching: find.byType(Material))
                  .first)
              .dy,
          closeTo((scenario.$1.height - 100) / 2, 1));
      final labels = ['手动', '文件', '取消', '保存'];
      for (final label in labels) {
        expect(
            DefaultTextStyle.of(tester.element(find.text(label)))
                .style
                .fontWeight,
            FontWeight.normal);
      }
      final centers = [
        for (final label in labels) tester.getCenter(find.text(label)),
      ];
      expect(centers.map((center) => center.dy).toSet(), hasLength(1));
      for (var index = 1; index < centers.length; index++) {
        expect(centers[index].dx, greaterThan(centers[index - 1].dx));
      }
      expect(
          tester
              .widget<TextField>(find.byType(TextField))
              .decoration
              ?.helperText,
          isNull);
      await tester.enterText(find.byType(TextField), 'invalid://node');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.textContaining('节点链接无效'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
      'node page adds through its floating button and refreshes its list',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AddNodePage(
        nodes: const [],
        onSave: (link) async {
          if (link != 'valid') throw const FormatException('节点链接无效');
          return ['新节点'];
        },
        onDelete: (name) async => [],
      ),
    ));
    expect(find.text('添加节点（0）'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    final buttonRect = tester.getRect(find.byType(AddActionButton));
    final pageRect = tester.getRect(find.byType(Scaffold));
    expect(buttonRect.center.dx, greaterThan(700));
    // Reserve navigation bar space independently of the button's size.
    expect(pageRect.bottom - buttonRect.bottom,
        closeTo(80 + kFloatingActionButtonMargin, 1));
    await tester.tap(find.byTooltip('添加节点'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bad');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('节点链接无效'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'valid');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('新节点'), findsOneWidget);
    expect(find.text('添加节点（1）'), findsOneWidget);
    await tester.tap(find.byTooltip('删除手动节点'));
    await tester.pumpAndSettle();
    expect(find.text('暂无手动节点'), findsOneWidget);
    expect(find.text('添加节点（0）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
