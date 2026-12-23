import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/pages/config_page.dart';
import 'package:mclash/shared/app_appearance.dart';

Map<String, Object> _profile(int id, String type) => {
      'id': '$id',
      'name': '配置$id',
      'type': type,
      'active': true,
      'exists': true,
      'updatedAt': 0,
      if (type == 'subscription') ...{
        'url': 'https://example.org/sub$id',
        'subscriptionNames': {'https://example.org/sub$id': '机场$id'},
      },
    };

void main() {
  for (final count in [0, 1, 2]) {
    testWidgets(
        'airport config count $count routes add to creation or management',
        (tester) async {
      var profiles = [
        {..._profile(0, 'local'), 'active': count < 2},
        for (var i = 1; i <= count; i++)
          {..._profile(i, 'subscription'), 'active': count == 2 && i == 2},
      ];
      const channel = MethodChannel('mclash/native');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getConfigs') return profiles;
        throw StateError('Unexpected call: ${call.method}');
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(
          theme:
              buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash),
          home: const ConfigPage(proxyRunning: false)));
      await tester.pumpAndSettle();
      if (count == 2) {
        expect(tester.widget<Text>(find.text('当前使用')).style?.color,
            const Color(0xFF36A269));
        for (final label in ['配置2', '机场订阅', '机场2']) {
          final text = tester.widget<Text>(find.text(label));
          expect(text.style?.fontWeight, FontWeight.normal, reason: label);
        }
      }
      Future<void> checkMenu(bool enabled) async {
        await tester.tap(find.byTooltip('添加配置'));
        await tester.pumpAndSettle();
        final airport = tester.widget<PopupMenuItem<dynamic>>(find.ancestor(
            of: find.text('添加机场配置'),
            matching:
                find.byWidgetPredicate((widget) => widget is PopupMenuItem)));
        final local = tester.widget<PopupMenuItem<dynamic>>(find.ancestor(
            of: find.text('添加本地配置'),
            matching:
                find.byWidgetPredicate((widget) => widget is PopupMenuItem)));
        expect(airport.enabled, enabled);
        expect(local.enabled, isTrue);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
      }

      await checkMenu(true);
      await tester.tap(find.byTooltip('添加配置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加机场配置'));
      await tester.pumpAndSettle();
      expect(find.text('添加机场'), findsOneWidget);
      expect(find.text('订阅管理'), findsNothing);
      expect(find.widgetWithText(TextField, '机场名称'), findsOneWidget);
      final airportTitle = find.text('添加机场');
      expect(DefaultTextStyle.of(tester.element(airportTitle)).style.fontWeight,
          FontWeight.w600);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, '机场名称'))
              .style
              ?.fontWeight,
          FontWeight.normal);
      expect(find.widgetWithText(TextField, '订阅链接'), findsOneWidget);
      expect(find.widgetWithText(TextField, '配置名称'), findsNothing);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      // Simulate removing the remaining subscriptions, then refresh the list.
      profiles = [_profile(0, 'local')];
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
      await tester.pumpAndSettle();
      await checkMenu(true);
      await tester.tap(find.byTooltip('添加配置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加机场配置'));
      await tester.pumpAndSettle();
      expect(find.text('添加机场'), findsOneWidget);
      expect(find.widgetWithText(TextField, '配置名称'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    });
  }
}
