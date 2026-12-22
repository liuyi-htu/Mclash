import 'package:mclash/shared/management_style.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/add_action_button.dart';
import 'package:mclash/shared/app_appearance.dart';
import 'package:mclash/shared/glass_style.dart';
import 'package:mclash/shared/pulse_dashboard.dart';

class _RecordingController extends AppearanceController {
  Color? savedColor;
  ThemeMode? savedMode;
  ThemeColorMode? savedColorMode;
  InterfaceStyle? savedStyle;
  @override
  Future<void> save() async {
    savedColor = color;
    savedMode = themeMode;
    savedColorMode = colorMode;
    savedStyle = style;
  }
}

void main() {
  test('theme settings survive reopening and consecutive saves', () async {
    final dir =
        await Directory.systemTemp.createTemp('mclash-appearance-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    final controller = AppearanceController(fileProvider: () async => file);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.style, InterfaceStyle.miuix);
    controller.preview(
        color: const Color(0xFF26745A),
        themeMode: ThemeMode.dark,
        style: InterfaceStyle.miuix);
    final first = controller.save();
    controller.preview(themeMode: ThemeMode.light);
    final second = controller.save();
    await Future.wait([first, second]);
    final reopened = AppearanceController(fileProvider: () async => file);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.color, const Color(0xFF26745A));
    expect(reopened.themeMode, ThemeMode.light);
    expect(reopened.colorMode, ThemeColorMode.custom);
    expect(reopened.style, InterfaceStyle.miuix);
    for (final brightness in Brightness.values) {
      final colors = reopened.themeFor(brightness).colorScheme;
      expect(colors.primary.r, closeTo(colors.primary.g, .01));
      expect(colors.primary.g, closeTo(colors.primary.b, .01));
      expect(colors.secondary, colors.primary);
    }
    reopened.preview(style: InterfaceStyle.material);
    expect(reopened.themeFor(Brightness.light).colorScheme.primary,
        const Color(0xFF26745A));
    await reopened.save();
    await controller.load();
    expect(controller.style, InterfaceStyle.material);
  });

  test('the default text size still uses the system text scaler', () {
    const scaler = AppearanceTextScaler(TextScaler.linear(1.8));
    expect(scaler.scale(14), closeTo(14 * 1.8 * 1.1, .001));
  });

  test('damaged preferences retain defaults and a failed save can retry',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('mclash-appearance-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    await file.writeAsString('{broken');
    var fail = true;
    final controller =
        AppearanceController(fileProvider: () async => fail ? null : file);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.themeMode, ThemeMode.system);
    expect(controller.colorMode, ThemeColorMode.system);
    await expectLater(controller.save(), throwsA(isA<FileSystemException>()));
    fail = false;
    await controller.load();
    expect(controller.color, AppearanceController.defaultColor);
    controller.preview(themeMode: ThemeMode.dark);
    await controller.save();
    expect(jsonDecode(await file.readAsString())['themeMode'], 'dark');
  });

  test('legacy saved colors stay custom and the system option survives reload',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('mclash-appearance-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    const savedColor = Color(0xFF26745A);
    await file.writeAsString(jsonEncode({
      'color': savedColor.toARGB32(),
      'fontScale': 1.3,
      'fontScaleVersion': 2,
    }));
    final controller = AppearanceController(fileProvider: () async => file);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.colorMode, ThemeColorMode.custom);
    expect(controller.style, InterfaceStyle.miuix);
    controller.preview(colorMode: ThemeColorMode.system);
    await controller.save();
    final saved = jsonDecode(await file.readAsString()) as Map;
    expect(saved.containsKey('fontScale'), isFalse);
    expect(saved.containsKey('fontScaleVersion'), isFalse);
    final reopened = AppearanceController(fileProvider: () async => file);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.colorMode, ThemeColorMode.system);
    expect(reopened.color, savedColor);
  });

  testWidgets('system updates both palettes and retains the custom choice',
      (tester) async {
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    controller.preview(style: InterfaceStyle.material);
    final channel = AppearanceController.systemColorChannel;
    final messenger = tester.binding.defaultBinaryMessenger;
    int? accent = 0xFF34895E;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getSystemAccentColor');
      return accent;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Color primary(Brightness brightness) =>
        controller.themeFor(brightness).colorScheme.primary;
    expect(controller.colorMode, ThemeColorMode.system);
    final fallback = primary(Brightness.light);
    await controller.refreshSystemColor();
    final light = primary(Brightness.light);
    final dark = primary(Brightness.dark);
    expect(light, isNot(fallback));
    expect(dark, isNot(light));
    accent = 0xFFC44B29;
    await controller.refreshSystemColor();
    expect(primary(Brightness.light), isNot(light));
    expect(primary(Brightness.dark), isNot(dark));

    const custom = Color(0xFF26745A);
    controller.preview(color: custom);
    accent = 0xFF8536A8;
    await controller.refreshSystemColor();
    expect(primary(Brightness.light), custom);
    controller.preview(colorMode: ThemeColorMode.system);
    expect(primary(Brightness.light), isNot(custom));
    expect(controller.color, custom);

    accent = null;
    await controller.refreshSystemColor();
    expect(primary(Brightness.light), fallback);
    controller.preview(style: InterfaceStyle.miuix);
    final lightTheme = controller.themeFor(Brightness.light);
    expect(lightTheme.scaffoldBackgroundColor, const Color(0xFFF7F7F7));
    expect(lightTheme.cardTheme.color, Colors.white);
    expect(lightTheme.cardTheme.elevation, 0);
    final darkTheme = controller.themeFor(Brightness.dark);
    expect(darkTheme.brightness, Brightness.dark);
    expect(darkTheme.scaffoldBackgroundColor, const Color(0xFF121212));
    expect(darkTheme.cardTheme.color, const Color(0xFF202020));
  });

  testWidgets(
      'appearance menus are inline and color settings keep their own entry',
      (tester) async {
    tester.view.physicalSize = const Size(480, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _RecordingController()
      ..preview(style: InterfaceStyle.material);
    addTearDown(controller.dispose);
    final materialTheme =
        buildPulseTheme(Brightness.light, seedColor: const Color(0xFF26745A));
    await tester.pumpWidget(AppearanceScope(
        controller: controller,
        child: MaterialApp(
            theme: materialTheme,
            home: const Scaffold(body: AppearanceTile()))));

    final styleMenu = find.byKey(const ValueKey('appearance-style-menu'));
    final displayMode =
        find.byKey(const ValueKey('appearance-display-mode-menu'));
    final colorEntry = find.widgetWithText(SettingsCard, '主题设置');
    expect(find.text('主题'), findsNothing);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.getTopLeft(colorEntry).dy,
        closeTo(tester.getBottomLeft(styleMenu).dy, .01));
    expect(displayMode, findsNothing);
    expect(find.byType(Divider), findsNothing);
    await tester.tap(colorEntry);
    await tester.pumpAndSettle();
    expect(displayMode, findsOneWidget);

    for (final mode in [ThemeMode.dark, ThemeMode.light, ThemeMode.system]) {
      await tester.tap(displayMode);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(mode)));
      await tester.pumpAndSettle();
      expect(controller.themeMode, mode);
      expect(controller.savedMode, mode);
    }

    expect(find.text('全局字号'), findsNothing);
    expect(find.text('恢复默认'), findsNothing);
    final customChip = find.byKey(const ValueKey('theme-color-mode-custom'));
    final systemChip = find.byKey(const ValueKey('theme-color-mode-system'));
    final palette = find.byKey(const ValueKey('theme-color-2'));
    final sheet = find.byType(BottomSheet);
    final originalWidth = tester.getSize(sheet).width;
    expect(originalWidth, 480);
    expect(tester.widget<ChoiceChip>(systemChip).selected, isTrue);
    expect(palette, findsNothing);

    await tester.tap(customChip);
    await tester.pumpAndSettle();
    expect(tester.getSize(sheet).width, originalWidth);
    expect(tester.widget<ChoiceChip>(customChip).selected, isTrue);
    expect(palette, findsOneWidget);
    await tester.tap(systemChip);
    await tester.pumpAndSettle();
    expect(controller.savedColorMode, ThemeColorMode.system);
    expect(palette, findsNothing);
    expect(find.byType(Slider), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    await tester.tap(styleMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey(InterfaceStyle.miuix)));
    await tester.pumpAndSettle();
    expect(controller.savedStyle, InterfaceStyle.miuix);
    expect(colorEntry, findsOneWidget);
    expect(displayMode, findsNothing);
    await tester.tap(colorEntry);
    await tester.pumpAndSettle();
    expect(find.text('主题颜色'), findsNothing);

    await tester.tap(displayMode);
    await tester.pumpAndSettle();
    final currentMode = find.byKey(const ValueKey(ThemeMode.system));
    final checked = find.descendant(
        of: currentMode, matching: find.byIcon(Icons.check_rounded));
    expect(
        tester.widget<Icon>(checked).color, materialTheme.colorScheme.primary);
    expect(
        tester
            .widget<Text>(
                find.descendant(of: currentMode, matching: find.text('跟随系统')))
            .style!
            .color,
        materialTheme.colorScheme.primary);
    final otherMode = find.byKey(const ValueKey(ThemeMode.dark));
    expect(
      tester
          .widget<Text>(
              find.descendant(of: otherMode, matching: find.text('深色模式')))
          .style!
          .color,
      Theme.of(tester.element(otherMode)).colorScheme.onSurface,
    );
    await tester.tap(find.byKey(const ValueKey(ThemeMode.dark)));
    await tester.pumpAndSettle();
    expect(controller.savedMode, ThemeMode.dark);
    expect(find.descendant(of: displayMode, matching: find.text('深色模式')),
        findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(styleMenu);
    await tester.pumpAndSettle();
    final currentStyle = find.byKey(const ValueKey(InterfaceStyle.miuix));
    expect(
        tester.getTopRight(currentStyle).dx,
        closeTo(
            tester.getTopRight(styleMenu).dx - PulseSettingsGroup.rowInset, 1));
    expect(
        find.descendant(
            of: currentStyle, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey(InterfaceStyle.material)));
    await tester.pumpAndSettle();
    expect(controller.savedStyle, InterfaceStyle.material);
    expect(controller.themeMode, ThemeMode.dark);

    await tester.tap(colorEntry);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(systemChip).selected, isTrue);
    await tester.tap(customChip);
    await tester.pumpAndSettle();
    expect(controller.savedColorMode, ThemeColorMode.custom);
    await tester.tap(palette);
    await tester.pumpAndSettle();
    expect(controller.savedColor, const Color(0xFF26745A));
    final hueSlider = find.byKey(const ValueKey('theme-hue-slider'));
    await tester.ensureVisible(hueSlider);
    await tester.drag(hueSlider, const Offset(70, 0));
    await tester.pumpAndSettle();
    expect(controller.color, isNot(const Color(0xFF26745A)));
    expect(controller.savedColor, controller.color);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'Miuix input focus uses blue and validation keeps its error color',
      (tester) async {
    for (final style in InterfaceStyle.values) {
      for (final brightness in Brightness.values) {
        final theme = buildPulseTheme(brightness, style: style);
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextField(
                decoration: managementFieldDecoration(context, '订阅链接'),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(find.byType(TextField));
        final decoration = field.decoration!;
        final miuix = style == InterfaceStyle.miuix;
        expect(decoration.focusedBorder!.borderSide.color,
            miuix ? const Color(0xFF3482FF) : theme.colorScheme.primary);
        expect(decoration.enabledBorder!.borderSide.color,
            theme.colorScheme.outline);
        expect(decoration.focusedErrorBorder!.borderSide.color,
            theme.colorScheme.error);
        expect(theme.inputDecorationTheme.focusedBorder?.borderSide.color,
            miuix ? const Color(0xFF3482FF) : null);
      }
    }
  });

  testWidgets('Miuix settings rows extend their press area to the card edges',
      (tester) async {
    final controller = _RecordingController()
      ..preview(style: InterfaceStyle.miuix);
    addTearDown(controller.dispose);
    var taps = 0;
    final dropdown = find.byKey(const ValueKey('appearance-style-menu'));
    final entry = find.widgetWithText(InkWell, '关于');
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(AppearanceScope(
        controller: controller,
        child: MaterialApp(
          theme: controller.themeFor(brightness),
          home: Scaffold(
            body: ListView(children: [
              PulseSettingsGroup(children: [
                const AppearanceTile(),
                SettingsCard(
                  icon: Icons.info_outline,
                  title: '关于',
                  onTap: () => taps++,
                ),
              ]),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final card = find.byType(Card);
      final bounds = tester.getRect(card);
      final dropdownBounds = tester.getRect(dropdown);
      final entryBounds = tester.getRect(entry);
      expect(tester.widget<Card>(card).clipBehavior, Clip.antiAlias);
      expect(dropdownBounds.topLeft, bounds.topLeft);
      expect(dropdownBounds.right, bounds.right);
      expect(entryBounds.bottomRight, bounds.bottomRight);
      expect(entryBounds.left, bounds.left);
      expect(tester.widget<InkWell>(entry).borderRadius, isNull);

      await tester.tapAt(entryBounds.bottomRight - const Offset(16, 4));
      await tester.tapAt(dropdownBounds.topLeft + const Offset(16, 4));
      await tester.pumpAndSettle();
      final current = find.byKey(const ValueKey(InterfaceStyle.miuix));
      final other = find.byKey(const ValueKey(InterfaceStyle.material));
      final checked = find.descendant(
          of: current, matching: find.byIcon(Icons.check_rounded));
      final selectedLabel =
          find.descendant(of: current, matching: find.text('Miuix'));
      expect(tester.widget<Icon>(checked).color, MiuixTheme.controlBlue);
      expect(tester.widget<Text>(selectedLabel).style?.color,
          MiuixTheme.controlBlue);
      final rowInk = find.descendant(of: dropdown, matching: find.byType(Ink));
      expect(
          (tester.widget<Ink>(rowInk).decoration as BoxDecoration?)?.color,
          controller
              .themeFor(brightness)
              .colorScheme
              .onSurface
              .withValues(alpha: .08));
      final firstOption = tester.getTopLeft(current).dy;
      expect(firstOption, greaterThan(dropdownBounds.top));
      expect(firstOption, lessThan(dropdownBounds.bottom));
      expect(tester.getTopLeft(other).dy, greaterThan(firstOption));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect((tester.widget<Ink>(rowInk).decoration as BoxDecoration?)?.color,
          isNull);
    }
    expect(taps, Brightness.values.length);
  });

  testWidgets('Miuix and Material 3 share the page title size', (tester) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final style in InterfaceStyle.values) {
      await tester.pumpWidget(MaterialApp(
        theme: buildPulseTheme(Brightness.light, style: style),
        home: Builder(
          builder: (context) => Scaffold(appBar: pulseAppBar(context)),
        ),
      ));
      await tester.pumpAndSettle();
      final title =
          tester.widget<Text>(find.byKey(const ValueKey('pulse-page-title')));
      expect(title.style!.fontSize, 23);
    }
  });

  testWidgets('Miuix navigation glass and text follow brightness',
      (tester) async {
    final controller = AppearanceController();
    addTearDown(controller.dispose);
    controller.preview(style: InterfaceStyle.miuix);
    String? selectedByTap;
    final selectedDestination = ValueNotifier(0);
    addTearDown(selectedDestination.dispose);
    for (final brightness in Brightness.values) {
      for (final floating in [true, false]) {
        controller.preview(floatingBottomBar: floating);
        await tester.pumpWidget(AppearanceScope(
          controller: controller,
          child: MaterialApp(
            theme: controller.themeFor(brightness),
            home: Scaffold(
              body: Center(
                child: PulseModeControl(
                  mode: 'rule',
                  onChanged: (mode) => selectedByTap = mode,
                ),
              ),
              bottomNavigationBar: ValueListenableBuilder(
                valueListenable: selectedDestination,
                builder: (_, index, child) => PulseBottomBar(
                    index: index,
                    onSelected: (next) => selectedDestination.value = next),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        for (final destination in [0, 3]) {
          if (selectedDestination.value != destination) {
            await tester.tap(find.text(PulseBottomBar.labels[destination]));
            await tester.pumpAndSettle();
          }
          for (final icon in PulseBottomBar.icons) {
            final glyph = find.byIcon(icon);
            expect(glyph, findsOneWidget);
            expect(
                tester.widget<Icon>(glyph).color,
                icon == PulseBottomBar.icons[destination]
                    ? MiuixTheme.controlBlue
                    : brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black);
          }
          for (final label in PulseBottomBar.labels) {
            expect(
                tester.widget<Text>(find.text(label)).style!.color,
                label == PulseBottomBar.labels[destination]
                    ? MiuixTheme.controlBlue
                    : brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black);
          }
        }
        if (!floating) {
          final docked = find.byKey(const ValueKey('docked-bottom-surface'));
          expect(
              tester.widget<GlassSurface>(docked).borderSide, BorderSide.none);
          final decoration = tester.widget<DecoratedBox>(
              find.descendant(of: docked, matching: find.byType(DecoratedBox)));
          final border =
              (decoration.decoration as BoxDecoration).border! as Border;
          expect(border.top.style, BorderStyle.solid);
          expect(border.left, border.top);
          expect(border.right, border.top);
          expect(border.bottom, BorderSide.none);
        }
        final selected = find.byKey(const ValueKey('selected-mode-glass'));
        expect(
            find.descendant(
                of: selected, matching: find.byType(BackdropFilter)),
            findsOneWidget);
        final surface = tester.widget<Material>(find
            .descendant(of: selected, matching: find.byType(Material))
            .first);
        expect(surface.color!.a, inExclusiveRange(0, 1));
        final navigationGlass = find.byWidgetPredicate((widget) =>
            widget is GlassSurface && widget.navigation && widget.blur);
        expect(navigationGlass, findsOneWidget);
        final navigationSurface = tester.widget<Material>(find
            .descendant(of: navigationGlass, matching: find.byType(Material))
            .first);
        expect(navigationSurface.color!.a, inExclusiveRange(0, 1));
        expect(navigationSurface.color!.computeLuminance(),
            brightness == Brightness.dark ? lessThan(.1) : greaterThan(.8));
        await tester.tap(find.text('直连'));
        expect(selectedByTap, 'direct');
      }
    }
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('Miuix uses blue for enabled switches and add buttons',
      (tester) async {
    const blue = Color(0xFF3482FF);
    for (final brightness in Brightness.values) {
      final theme = buildPulseTheme(brightness, style: InterfaceStyle.miuix);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          floatingActionButton:
              AddActionButton(tooltip: '添加', onPressed: () {}),
          body: PulseDashboard(
            running: true,
            busy: false,
            status: '运行中',
            download: '0 B/s',
            upload: '0 B/s',
            mode: 'rule',
            changingMode: false,
            onToggle: () {},
            onMode: (_) {},
            onRefresh: () async {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(
          theme.switchTheme.trackColor!.resolve({WidgetState.selected}), blue);
      expect(theme.switchTheme.thumbColor!.resolve({WidgetState.selected}),
          Colors.white);
      expect(theme.switchTheme.thumbColor!.resolve({}), Colors.white);
      expect(theme.switchTheme.trackColor!.resolve({}), isNot(blue));
      expect(
          theme.switchTheme.trackColor!
              .resolve({WidgetState.selected, WidgetState.disabled}),
          isNot(blue));
      final add = find.byType(AddActionIcon);
      final background = tester.widget<Container>(
          find.descendant(of: add, matching: find.byType(Container)));
      expect((background.decoration! as BoxDecoration).color,
          const Color(0xFF1E72E8));
      expect(tester.widget<Icon>(find.byIcon(Icons.add_rounded)).color,
          Colors.white);
      expect(find.byIcon(Icons.power_settings_new), findsNothing);
      expect(find.byTooltip('停止服务'), findsOneWidget);
    }
  });
}
