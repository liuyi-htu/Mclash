import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/add_action_button.dart';
import 'package:mclash/config_management_page.dart';
import 'package:mclash/management_panel.dart';
import 'package:mclash/models.dart';
import 'package:mclash/proxy_edit_access.dart';
import 'package:mclash/subscription_management_page.dart';

void main() {
  testWidgets('subscription writes follow live state without closing page',
      (tester) async {
    final status = ValueNotifier(ProxyStatus.stopped);
    const profile = ConfigProfile(
        id: 'test',
        name: 'Test',
        type: 'subscription',
        url: 'https://example.com/sub',
        active: true,
        exists: true,
        updatedAt: 0);
    var updates = 0;
    await tester.pumpWidget(MaterialApp(
        home: ProxyEditAccess.wrap(
            status,
            (_) => Scaffold(
                body: SingleChildScrollView(
                    child: SubscriptionManagementPage(
                        profile: profile,
                        proxyRunning: false,
                        onEdit: (_, unused) async => profile,
                        onReorder: (_, unused) async => profile,
                        onUpdate: (_, unused) async {
                          updates++;
                          return profile;
                        }))))));
    await tester.pumpAndSettle();
    final update = find.byIcon(Icons.refresh_rounded);
    expect(
        tester
            .widget<IconButton>(
                find.ancestor(of: update, matching: find.byType(IconButton)))
            .onPressed,
        isNotNull);
    for (final next in [ProxyStatus.starting, ProxyStatus.failed]) {
      status.value = next;
      await tester.pump();
      expect(find.byType(SubscriptionManagementPage), findsOneWidget);
      expect(
          tester
              .widget<IconButton>(
                  find.ancestor(of: update, matching: find.byType(IconButton)))
              .onPressed,
          isNull);
      expect(find.byType(AddActionButton), findsNothing);
    }
    status.value = ProxyStatus.running;
    await tester.pump();
    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(updates, 1);
    await tester.pumpWidget(const SizedBox());
    status.dispose();
  });

  testWidgets('open rule dialog disables save when service starts',
      (tester) async {
    final status = ValueNotifier(ProxyStatus.stopped);
    var saves = 0;
    await tester.pumpWidget(MaterialApp(
        home: ProxyEditAccess.wrap(
            status,
            (_) => ConfigManagementPage(
                content:
                    'rules:\n  - DOMAIN,example.org,DIRECT\n  - MATCH,DIRECT\n',
                mode: ConfigManagementMode.rules,
                onSave: (_) async {
                  saves++;
                }))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('example.org'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNotNull);
    status.value = ProxyStatus.starting;
    await tester.pump();
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
            .onPressed,
        isNull);
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '删除'))
            .onPressed,
        isNull);
    expect(saves, 0);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    final addRule = find.byWidgetPredicate(
      (widget) => widget is ManagementToolbarButton && widget.tooltip == '新增规则',
    );
    expect(tester.widget<ManagementToolbarButton>(addRule).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
    status.dispose();
  });
}
