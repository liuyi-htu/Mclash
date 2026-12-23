import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/add_action_button.dart';

void main() {
  testWidgets('rebuilding at the same location does not shrink the add button',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget page(String label) => MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Text(label),
              floatingActionButtonLocation: floatingActionLocation(context),
              floatingActionButton: const AddActionIcon(),
            ),
          ),
        );

    await tester.pumpWidget(page('首次显示'));
    await tester.pumpAndSettle();
    final button = find.byType(AddActionIcon);
    final frame = tester.getRect(button);
    await tester.pumpWidget(page('定时刷新'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getRect(button), frame);
  });

  testWidgets('add buttons clear an ancestor navigation bar', (tester) async {
    addTearDown(tester.view.reset);
    for (final size in [
      const Size(390, 844),
      const Size(1024, 1366),
      const Size(390, 480),
    ]) {
      for (final bottomPadding in [0.0, 24.0]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = FakeViewPadding(bottom: bottomPadding);
        tester.view.viewPadding = FakeViewPadding(bottom: bottomPadding);
        for (final navigationHeight in [80.0, 64.0]) {
          final theme = ThemeData(
              useMaterial3: true,
              navigationBarTheme:
                  NavigationBarThemeData(height: navigationHeight));
          await tester.pumpWidget(MaterialApp(
            theme: theme,
            home: Scaffold(
              extendBody: true,
              bottomNavigationBar: NavigationBar(
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.home), label: '首页'),
                  NavigationDestination(
                      icon: Icon(Icons.settings), label: '配置'),
                ],
              ),
              body: Builder(
                builder: (context) => Scaffold(
                  floatingActionButtonLocation:
                      managementAddButtonLocation(context),
                  floatingActionButton: AddActionButton(
                    tooltip: '新增',
                    onPressed: () {},
                  ),
                ),
              ),
            ),
          ));
          await tester.pumpAndSettle();
          final fab = tester.getRect(find.byType(AddActionIcon));
          final bar = tester.getRect(find.byType(NavigationBar));
          expect(
              bar.top - fab.bottom, closeTo(kFloatingActionButtonMargin, .01));
          expect(tester.takeException(), isNull);
        }
      }
    }
  });
}
