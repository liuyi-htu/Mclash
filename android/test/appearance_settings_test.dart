import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:mclash/shared/interface_strings.dart';
import 'package:mclash/shared/management_style.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mclash/shared/app_appearance.dart';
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
  testWidgets('language follows the system and switches live', (tester) async {
    final controller = _RecordingController();
    addTearDown(controller.dispose);
    tester.binding.platformDispatcher.localesTestValue = [
      const Locale('zh', 'CN')
    ];
    addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(AppearanceScope(
      controller: controller,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, child) => MaterialApp(
          locale: controller.interfaceLocale,
          supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => InterfaceLanguageScope(child: child!),
          home: const Scaffold(body: AppearanceTile()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final language = find.byKey(const ValueKey('interface-language-menu'));
    final style = find.byKey(const ValueKey('appearance-style-menu'));
    expect(
        tester.getTopLeft(language).dy, lessThan(tester.getTopLeft(style).dy));
    expect(find.text('跟随系统'), findsOneWidget);
    await tester.tap(language);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('简体中文')).dy,
        lessThan(tester.getTopLeft(find.text('英文')).dy));
    await tester.tap(find.text('英文'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(
        Localizations.localeOf(tester.element(language)), const Locale('en'));

    await tester.tap(language);
    await tester.pumpAndSettle();
    await tester.tap(find.text('System default'));
    await tester.pumpAndSettle();
    expect(find.text('语言'), findsOneWidget);
    tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);

    await tester.tap(language);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Simplified Chinese'));
    await tester.pumpAndSettle();
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('简体中文'), findsOneWidget);
    expect(Localizations.localeOf(tester.element(language)),
        const Locale('zh', 'CN'));
    tester.binding.platformDispatcher.localesTestValue = [
      const Locale('en'),
      const Locale('zh', 'CN'),
    ];
    await tester.pumpAndSettle();
    expect(find.text('界面风格'), findsOneWidget);
  });

  testWidgets(
      'system language falls back to English when Chinese fonts are missing',
      (tester) async {
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.localesTestValue = [const Locale('zh', 'CN')];
    addTearDown(dispatcher.clearLocalesTestValue);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var hasChineseFont = false;
    messenger.setMockMethodCallHandler(
      AppearanceController.systemColorChannel,
      (call) async {
        expect(call.method, 'hasChineseInterfaceFont');
        return hasChineseFont;
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(
        AppearanceController.systemColorChannel, null));

    final controller = _RecordingController();
    addTearDown(controller.dispose);
    await controller.refreshSystemFontSupport();
    await tester.pumpWidget(ListenableBuilder(
      listenable: controller,
      builder: (_, child) => AppearanceScope(
        controller: controller,
        child: MaterialApp(
          locale: controller.interfaceLocale,
          supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => InterfaceLanguageScope(child: child!),
          home: const Scaffold(body: AppearanceTile()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(controller.language, InterfaceLanguage.system);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('System default'), findsOneWidget);

    await controller.setLanguage(InterfaceLanguage.simplifiedChinese);
    await tester.pumpAndSettle();
    expect(find.text('语言'), findsOneWidget);

    await controller.setLanguage(InterfaceLanguage.system);
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);

    hasChineseFont = true;
    await controller.refreshSystemFontSupport();
    await tester.pumpAndSettle();
    expect(find.text('跟随系统'), findsOneWidget);

    dispatcher.localesTestValue = [const Locale('de', 'DE')];
    await tester.pumpAndSettle();
    expect(find.text('System default'), findsOneWidget);
  });

  test('all three language choices survive restarting the controller',
      () async {
    final dir = await Directory.systemTemp.createTemp('mclash-language-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    final controller = AppearanceController(fileProvider: () async => file);
    addTearDown(controller.dispose);
    for (final language in const [
      InterfaceLanguage.english,
      InterfaceLanguage.simplifiedChinese,
      InterfaceLanguage.system,
    ]) {
      await controller.setLanguage(language);
      final reopened = AppearanceController(fileProvider: () async => file);
      try {
        await reopened.load();
        expect(reopened.language, language);
        expect(
            jsonDecode(await file.readAsString())['language'], language.name);
      } finally {
        reopened.dispose();
      }
    }
  });

  test('theme settings survive reopening and consecutive saves', () async {
    final dir =
        await Directory.systemTemp.createTemp('mclash-appearance-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/appearance.json');
    final controller = AppearanceController(fileProvider: () async => file);
    addTearDown(controller.dispose);
    await controller.load();
    expect(controller.style, InterfaceStyle.mclash);
    expect(controller.colorMode, ThemeColorMode.system);
    expect(controller.color, const Color(0xFF208840));
    expect(controller.translucentBars, isTrue);
    controller.preview(
        color: const Color(0xFF26745A),
        themeMode: ThemeMode.dark,
        style: InterfaceStyle.mclash);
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
    expect(reopened.style, InterfaceStyle.mclash);
    expect(reopened.themeFor(Brightness.light).colorScheme.primary,
        const Color(0xFF26745A));
    reopened.preview(style: InterfaceStyle.material);
    expect(reopened.themeFor(Brightness.light).colorScheme.primary,
        const Color(0xFF26745A));
    await reopened.setTranslucentBars(false);
    await reopened.setLanguage(InterfaceLanguage.english);
    await controller.load();
    expect(controller.style, InterfaceStyle.material);
    expect(controller.translucentBars, isFalse);
    expect(controller.language, InterfaceLanguage.english);
  });

  test('the default text size still uses the system text scaler', () {
    const scaler = AppearanceTextScaler(TextScaler.linear(1.8));
    expect(scaler.scale(14), closeTo(14 * 1.8 * 1.1, .001));
  });

  test('Android text uses the system sans-serif family', () {
    final family = Platform.isWindows ? 'Segoe UI' : 'sans-serif';
    for (final style in InterfaceStyle.values) {
      for (final brightness in Brightness.values) {
        final theme = buildPulseTheme(brightness, style: style);
        expect(theme.textTheme.bodyMedium?.fontFamily, family);
        expect(theme.appBarTheme.titleTextStyle?.fontFamily,
            style == InterfaceStyle.material ? null : family);
      }
    }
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
    expect(controller.color, const Color(0xFF208840));
    expect(controller.translucentBars, isTrue);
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
    expect(controller.style, InterfaceStyle.mclash);
    expect(controller.colorMode, ThemeColorMode.custom);
    expect(controller.color, const Color(0xFF26745A));
    expect(controller.translucentBars, isTrue);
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
    controller.preview(
      style: InterfaceStyle.material,
      colorMode: ThemeColorMode.system,
    );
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
    await tester.tap(find.byKey(const ValueKey(InterfaceStyle.mclash)));
    await tester.pumpAndSettle();
    expect(controller.savedStyle, InterfaceStyle.mclash);
    expect(colorEntry, findsOneWidget);
    expect(displayMode, findsNothing);
    await tester.tap(colorEntry);
    await tester.pumpAndSettle();
    expect(find.text('主题颜色'), findsOneWidget);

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
    final currentStyle = find.byKey(const ValueKey(InterfaceStyle.mclash));
    expect(find.byKey(const ValueKey(InterfaceStyle.material)), findsOneWidget);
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
    expect(controller.savedColor, const Color(0xFF208840));
    final hueSlider = find.byKey(const ValueKey('theme-hue-slider'));
    await tester.ensureVisible(hueSlider);
    await tester.drag(hueSlider, const Offset(70, 0));
    await tester.pumpAndSettle();
    expect(controller.color, isNot(const Color(0xFF208840)));
    expect(controller.savedColor, controller.color);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('input focus uses primary and validation keeps its error color',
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
        expect(decoration.focusedBorder!.borderSide.color,
            theme.colorScheme.primary);
        expect(decoration.enabledBorder!.borderSide.color,
            theme.colorScheme.outline);
        expect(decoration.focusedErrorBorder!.borderSide.color,
            theme.colorScheme.error);
        expect(
            theme.inputDecorationTheme.focusedBorder?.borderSide.color, isNull);
      }
    }
  });

  testWidgets('Mclash and Material share the page title size rules',
      (tester) async {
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
      expect(title.style!.fontSize, style == InterfaceStyle.material ? 22 : 23);
    }
  });
}
