import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/mclash_refresh_indicator.dart';

Widget _harness({
  required bool glass,
  required InterfaceStyle style,
  required Future<void> Function() onRefresh,
}) {
  final controller = AppearanceController()
    ..preview(style: style, translucentBars: glass);
  return AppearanceScope(
    key: UniqueKey(),
    controller: controller,
    child: MaterialApp(
      theme: buildPulseTheme(
        Brightness.light,
        style: style,
        translucentBars: glass,
      ),
      home: Scaffold(
        body: MclashRefreshIndicator(
          edgeOffset: 24,
          onRefresh: onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [
              SizedBox(
                height: 120,
                child: Card(child: Center(child: Text('顶部状态卡片'))),
              ),
              SizedBox(height: 800),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
      'renders glass pill when glass is enabled and minimal ring when disabled',
      (tester) async {
    final completer = Completer<void>();
    await tester.pumpWidget(_harness(
      glass: true,
      style: InterfaceStyle.mclash,
      onRefresh: () => completer.future,
    ));
    final gesture1 = await tester.startGesture(const Offset(200, 180));
    await gesture1.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('mclash-refresh-glass-pill')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('mclash-refresh-minimal-ring')),
        findsNothing);
    expect(find.text('下拉刷新'), findsOneWidget);
    await gesture1.up();
    await tester.pumpAndSettle();

    await tester.pumpWidget(_harness(
      glass: false,
      style: InterfaceStyle.mclash,
      onRefresh: () => completer.future,
    ));
    final gesture2 = await tester.startGesture(const Offset(200, 180));
    await gesture2.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('mclash-refresh-minimal-ring')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
    await gesture2.up();
    await tester.pumpAndSettle();

    await tester.pumpWidget(_harness(
      glass: true,
      style: InterfaceStyle.material,
      onRefresh: () => completer.future,
    ));
    final gesture3 = await tester.startGesture(const Offset(200, 180));
    await gesture3.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('mclash-refresh-minimal-ring')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
    await gesture3.up();
    await tester.pumpAndSettle();
  });

  testWidgets('ignores small accidental pulls within activation deadzone',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(_harness(
      glass: true,
      style: InterfaceStyle.mclash,
      onRefresh: () async {
        calls++;
      },
    ));
    // First micro-pull inside 80px overscroll deadzone stays hidden.
    final micro1 = await tester.startGesture(const Offset(200, 180));
    await micro1.moveBy(const Offset(0, 72));
    await tester.pump();
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
    await micro1.up();
    await tester.pumpAndSettle();

    // Second separate micro-pull must not accumulate previous deadzone drag.
    final micro2 = await tester.startGesture(const Offset(200, 180));
    await micro2.moveBy(const Offset(0, 72));
    await tester.pump();
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);

    // Continuing past deadzone reveals the indicator smoothly.
    await micro2.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(find.byKey(const ValueKey('mclash-refresh-glass-pill')),
        findsOneWidget);
    await micro2.up();
    await tester.pumpAndSettle();

    // Scrolling back to top from mid-list must not trigger pull-to-refresh.
    await tester.drag(find.byType(ListView), const Offset(0, -140));
    await tester.pumpAndSettle();
    final scrollBack = await tester.startGesture(const Offset(200, 180));
    await scrollBack.moveBy(const Offset(0, 320));
    await tester.pump();
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
    await scrollBack.up();
    await tester.pumpAndSettle();
    expect(calls, 0);
  });

  testWidgets('releasing below threshold does not trigger onRefresh',
      (tester) async {
    var calls = 0;
    await tester.pumpWidget(_harness(
      glass: true,
      style: InterfaceStyle.mclash,
      onRefresh: () async {
        calls++;
      },
    ));
    await tester.drag(find.byType(ListView), const Offset(0, 60));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
  });

  testWidgets(
      'reaching threshold triggers refresh, shows done state, and collapses',
      (tester) async {
    final completer = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(_harness(
      glass: true,
      style: InterfaceStyle.mclash,
      onRefresh: () {
        calls++;
        return completer.future;
      },
    ));
    final gesture = await tester.startGesture(const Offset(200, 180));
    await gesture.moveBy(const Offset(0, 260));
    await tester.pump();
    expect(find.text('松手刷新'), findsOneWidget);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(calls, 1);
    expect(find.text('正在刷新'), findsOneWidget);

    completer.complete();
    await tester.pump();
    expect(find.text('已更新'), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
  });

  testWidgets('error during onRefresh resets indicator cleanly',
      (tester) async {
    final completer = Completer<void>();
    await tester.pumpWidget(_harness(
      glass: false,
      style: InterfaceStyle.mclash,
      onRefresh: () => completer.future,
    ));
    await tester.drag(find.byType(ListView), const Offset(0, 260));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('正在刷新…'), findsOneWidget);

    completer.completeError(StateError('boom'));
    await tester.pump();
    expect(find.text('正在刷新…'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mclash-refresh-minimal-ring')),
        findsNothing);
  });

  testWidgets('explicit glass:true still uses minimal ring on standard theme',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildPulseTheme(
        Brightness.light,
        style: InterfaceStyle.material,
        translucentBars: true,
      ),
      home: Scaffold(
        body: MclashRefreshIndicator(
          glass: true,
          onRefresh: () async {},
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [SizedBox(height: 800)],
          ),
        ),
      ),
    ));
    final gesture = await tester.startGesture(const Offset(200, 180));
    await gesture.moveBy(const Offset(0, 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('mclash-refresh-minimal-ring')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('mclash-refresh-glass-pill')), findsNothing);
    await gesture.up();
    await tester.pumpAndSettle();
  });
}
