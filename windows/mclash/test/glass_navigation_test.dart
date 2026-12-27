import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/app_appearance.dart';
import 'package:mclash/glass_bottom_bar.dart';
import 'package:mclash/glass_style.dart';

void main() {
  test('floating preference migrates, persists and rolls back failed saves',
      () async {
    final dir = await Directory.systemTemp.createTemp('mclash-glass-settings-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    await file
        .writeAsString(jsonEncode({'color': 0xFF26745A, 'fontScale': 1.1}));
    var fail = false;
    final controller =
        AppearanceController(fileProvider: () async => fail ? null : file);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.floatingBottomBar, isTrue);
    expect(controller.color, const Color(0xFF26745A));
    await controller.setFloatingBottomBar(false);
    final reopened = AppearanceController(fileProvider: () async => file);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.floatingBottomBar, isFalse);
    await controller.setFloatingBottomBar(true);
    fail = true;
    await expectLater(controller.setFloatingBottomBar(false),
        throwsA(isA<FileSystemException>()));
    expect(controller.floatingBottomBar, isTrue);
    expect(controller.savingFloatingBottomBar, isFalse);
    fail = false;
    await controller.setFloatingBottomBar(false);
    expect(jsonDecode(await file.readAsString())['floatingBottomBar'], isFalse);
  });

  testWidgets('bottom bar clicks, drags on release, cancels and uses keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var index = 0;
    final changes = <int>[];
    final controller = AppearanceController()..preview(translucentBars: true);
    addTearDown(controller.dispose);
    final theme =
        buildPulseTheme(Brightness.light, style: InterfaceStyle.mclash);
    await tester.pumpWidget(AppearanceScope(
      controller: controller,
      child: MaterialApp(
        theme: theme,
        home: StatefulBuilder(
            builder: (context, update) => Scaffold(
                  bottomNavigationBar: PulseBottomBar(
                      index: index,
                      onSelected: (next) {
                        changes.add(next);
                        update(() => index = next);
                      }),
                )),
      ),
    ));
    Finder destination(int i) => find.byKey(ValueKey('bottom-destination-$i'));
    Color? labelColor(int i) => tester
        .widget<Text>(
            find.descendant(of: destination(i), matching: find.byType(Text)))
        .style
        ?.color;
    final first = tester.getCenter(destination(0));
    final last = tester.getCenter(destination(3));
    final gesture = await tester.startGesture(first);
    await gesture.moveTo(first + const Offset(25, 0));
    await gesture.moveTo(last);
    await tester.pump();
    expect(changes, isEmpty);
    expect(labelColor(3), theme.colorScheme.primary);
    expect(labelColor(0), isNot(theme.colorScheme.primary));
    await gesture.moveTo(tester.getCenter(destination(2)));
    await tester.pump();
    expect(labelColor(2), theme.colorScheme.primary);
    expect(labelColor(3), isNot(theme.colorScheme.primary));
    final indicator = find.descendant(
        of: find.byKey(const ValueKey('bottom-glass-indicator')),
        matching: find.byType(GlassSurface));
    expect(tester.widget<GlassSurface>(indicator).lifted, isTrue);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(index, 0);
    expect(labelColor(2), isNot(theme.colorScheme.primary));
    expect(tester.widget<GlassSurface>(indicator).lifted, isFalse);
    final drag = await tester.startGesture(first);
    await drag.moveTo(first + const Offset(25, 0));
    await drag.moveTo(last);
    await drag.up();
    await tester.pumpAndSettle();
    expect(index, 3);
    expect(tester.widget<GlassSurface>(indicator).lifted, isFalse);
    expect(changes, [3]);
    await tester.tap(destination(1));
    await tester.pumpAndSettle();
    expect(index, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(index, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(index, 0);
  });
}
