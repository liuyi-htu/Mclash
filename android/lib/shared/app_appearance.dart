import 'dialog_typography.dart';
import 'glass_style.dart';
import 'settings_sheet.dart';
import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

enum ThemeColorMode { system, custom }

enum InterfaceStyle { material, miuix }

const _materialCardRadius = 20.0;

/// Builds the selected interface style for a single brightness.
ThemeData buildPulseTheme(
  Brightness brightness, {
  Color? seedColor,
  bool systemColor = false,
  InterfaceStyle style = InterfaceStyle.material,
}) {
  final dark = brightness == Brightness.dark;
  final miuix = style == InterfaceStyle.miuix;
  final navigationInk = MiuixTheme.navigationInk(brightness);
  final generated = (systemColor && seedColor != null) || miuix
      ? ColorScheme.fromSeed(
          seedColor: miuix ? Colors.black : seedColor!,
          brightness: brightness,
          dynamicSchemeVariant: miuix
              ? DynamicSchemeVariant.monochrome
              : DynamicSchemeVariant.tonalSpot,
        )
      : null;
  final custom = seedColor != null && seedColor != const Color(0xFF315F95);
  final accent = custom
      ? (dark ? Color.lerp(seedColor, Colors.white, .45)! : seedColor)
      : (dark ? const Color(0xFFA8C9F3) : const Color(0xFF315F95));
  final tint = custom
      ? Color.lerp(accent, dark ? const Color(0xFF161A20) : Colors.white, .85)!
      : (dark ? const Color(0xFF283A52) : const Color(0xFFDFEBFB));
  final background = miuix
      ? (dark ? const Color(0xFF121212) : const Color(0xFFF7F7F7))
      : (dark ? const Color(0xFF161A20) : Colors.white);
  final card = miuix
      ? (dark ? const Color(0xFF202020) : Colors.white)
      : (dark ? const Color(0xFF242329) : Colors.white);
  final colors = (generated ??
          (dark ? const ColorScheme.dark() : const ColorScheme.light()))
      .copyWith(
    primary: generated?.primary ?? accent,
    onPrimary:
        generated?.onPrimary ?? (dark ? const Color(0xFF161A20) : Colors.white),
    primaryContainer: generated?.primaryContainer ?? tint,
    onPrimaryContainer: generated?.onPrimaryContainer ?? accent,
    secondary: generated?.primary ?? accent,
    onSecondary: generated?.onPrimary,
    secondaryContainer: generated?.primaryContainer ?? tint,
    onSecondaryContainer: generated?.onPrimaryContainer ?? accent,
    surface: background,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHighest: miuix
        ? (dark ? const Color(0xFF333333) : const Color(0xFFF0F0F0))
        : (generated?.primaryContainer ?? tint),
    onSurface: miuix
        ? (dark ? Colors.white : Colors.black)
        : (dark ? const Color(0xFFEFEDF4) : const Color(0xFF26232E)),
    onSurfaceVariant: miuix
        ? (dark ? const Color(0xFFC4C4C4) : const Color(0xFF606060))
        : (dark ? const Color(0xFFBBB5C4) : const Color(0xFF67616F)),
    outlineVariant: miuix
        ? (dark ? const Color(0xFF393939) : const Color(0xFFDADADA))
        : (dark ? const Color(0xFF3C3742) : const Color(0xFFE8E3EC)),
    outline: miuix
        ? (dark ? const Color(0xFFBFBFBF) : const Color(0xFF666666))
        : (dark ? const Color(0xFFBBB5C4) : const Color(0xFF67616F)),
  );
  final base = ThemeData(
      useMaterial3: true,
      extensions: [MiuixTheme(enabled: miuix)],
      colorScheme: colors,
      fontFamily: Platform.isWindows ? 'Segoe UI' : 'Roboto',
      fontFamilyFallback:
          Platform.isWindows ? const ['Microsoft YaHei UI'] : null);
  return base.copyWith(
    scaffoldBackgroundColor: colors.surface,
    textTheme: base.textTheme.copyWith(
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
          fontSize: 14,
          letterSpacing: 0,
          height: 1.45,
          color: colors.onSurface),
      bodySmall: base.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          letterSpacing: 0,
          height: 1.45,
          color: colors.onSurfaceVariant),
      titleMedium: base.textTheme.titleMedium?.copyWith(
          fontSize: 15,
          letterSpacing: 0,
          height: 1.45,
          fontWeight: FontWeight.w600,
          color: colors.onSurface),
    ),
    appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
            fontFamily: Platform.isWindows ? 'Segoe UI' : 'Roboto',
            color: colors.onSurface,
            fontSize: 23,
            height: 1.45,
            fontWeight: miuix ? FontWeight.w700 : FontWeight.w600,
            letterSpacing: -.5)),
    cardTheme: CardThemeData(
        color: colors.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: miuix ? 0 : 3,
        shadowColor: const Color(0xFF828282).withValues(alpha: .2),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
            side: miuix
                ? BorderSide.none
                : BorderSide(color: colors.outlineVariant),
            borderRadius:
                BorderRadius.circular(miuix ? 24 : _materialCardRadius))),
    dialogTheme: miuix
        ? DialogThemeData(
            elevation: 0,
            backgroundColor: card,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          )
        : null,
    bottomSheetTheme: miuix
        ? BottomSheetThemeData(
            backgroundColor: card,
            modalBackgroundColor: card,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
          )
        : null,
    filledButtonTheme: miuix
        ? FilledButtonThemeData(
            style: FilledButton.styleFrom(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          )
        : null,
    checkboxTheme: miuix
        ? CheckboxThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            fillColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled) ||
                  states.contains(WidgetState.error)) {
                return null;
              }
              return states.contains(WidgetState.selected)
                  ? proxyLowLatencyGreen
                  : Colors.transparent;
            }),
            checkColor: WidgetStateProperty.resolveWith((states) {
              return states.contains(WidgetState.disabled) ||
                      states.contains(WidgetState.error)
                  ? null
                  : Colors.white;
            }),
            side: WidgetStateBorderSide.resolveWith((states) {
              if (states.contains(WidgetState.disabled) ||
                  states.contains(WidgetState.error)) {
                return null;
              }
              return states.contains(WidgetState.selected)
                  ? BorderSide.none
                  : BorderSide(color: colors.outline, width: 2);
            }),
          )
        : null,
    switchTheme: miuix
        ? SwitchThemeData(
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return colors.onSurface.withValues(alpha: .12);
              }
              return states.contains(WidgetState.selected)
                  ? MiuixTheme.controlBlue
                  : colors.outlineVariant;
            }),
            thumbColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return colors.onSurface.withValues(alpha: .38);
              }
              return Colors.white;
            }),
          )
        : null,
    dividerTheme:
        DividerThemeData(color: colors.outlineVariant, thickness: 1, space: 1),
    iconTheme: IconThemeData(size: 20, color: colors.onSurfaceVariant),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLow,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none),
        focusedBorder: miuix
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: MiuixTheme.controlBlue, width: 2))
            : null),
    navigationRailTheme: NavigationRailThemeData(
        backgroundColor: miuix
            ? MiuixTheme.navigationGlass(brightness)
            : colors.surfaceContainerLow,
        indicatorColor: miuix
            ? colors.primary.withValues(alpha: .18)
            : const Color(0xFFBEBEBE).withValues(alpha: dark ? .16 : .12),
        indicatorShape: RoundedRectangleBorder(
            side: miuix
                ? BorderSide.none
                : BorderSide(
                    color: const Color(0xFFA0A0A0).withValues(alpha: .16)),
            borderRadius: BorderRadius.circular(15)),
        selectedLabelTextStyle: TextStyle(
            color: miuix ? navigationInk : colors.primary,
            fontSize: 11,
            fontWeight: FontWeight.w600),
        unselectedLabelTextStyle: TextStyle(
            color: miuix ? navigationInk : colors.onSurfaceVariant,
            fontSize: 11),
        selectedIconTheme: miuix ? IconThemeData(color: navigationInk) : null,
        unselectedIconTheme:
            miuix ? IconThemeData(color: navigationInk) : null),
  );
}

Color pulsePanelCardColor(BuildContext context,
    {bool selected = false, double unselectedTint = .65}) {
  final colors = Theme.of(context).colorScheme;
  if (selected) return pulseGlassFill(context);
  if (MiuixTheme.of(context)) return colors.surfaceContainerLow;
  return Theme.of(context).brightness == Brightness.dark
      ? colors.surfaceContainerLow
      : Color.lerp(
          colors.surfaceContainerLow, colors.primaryContainer, unselectedTint)!;
}

RoundedRectangleBorder pulsePanelCardShape(BuildContext context,
    {bool selected = false}) {
  final colors = Theme.of(context).colorScheme;
  if (MiuixTheme.of(context)) {
    return RoundedRectangleBorder(borderRadius: BorderRadius.circular(24));
  }
  return RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(20),
    side: Theme.of(context).brightness == Brightness.dark
        ? BorderSide.none
        : BorderSide(
            color: colors.primary.withValues(alpha: selected ? .55 : .18)),
  );
}

Future<File?> appPreferenceFile(String filename) async {
  if (Platform.isWindows) {
    final directory =
        Platform.environment['LOCALAPPDATA'] ?? Platform.environment['APPDATA'];
    if (directory == null) return null;
    return File(
        '$directory${Platform.pathSeparator}Mclash${Platform.pathSeparator}$filename');
  }
  final directory = await const MethodChannel('mclash/native')
      .invokeMethod<String>('getAppDataDirectory');
  return directory == null ? null : File('$directory/$filename');
}

class AppearanceController extends ChangeNotifier {
  AppearanceController({Future<File?> Function()? fileProvider})
      : _fileProvider =
            fileProvider ?? (() => appPreferenceFile('appearance.json'));
  final Future<File?> Function() _fileProvider;
  static const defaultColor = Color(0xFF315F95);
  static const fontSizeBaseline = 1.1;
  Color color = defaultColor;
  static const defaultColorMode = ThemeColorMode.system;
  ThemeColorMode colorMode = defaultColorMode;
  static const defaultStyle = InterfaceStyle.miuix;
  InterfaceStyle style = defaultStyle;
  Color? _systemColor;
  int _systemColorRequest = 0;

  ThemeData themeFor(Brightness brightness) => buildPulseTheme(
        brightness,
        seedColor: colorMode == ThemeColorMode.system ? _systemColor : color,
        systemColor: colorMode == ThemeColorMode.system,
        style: style,
      );

  static const systemColorChannel = OptionalMethodChannel('mclash/appearance');

  Future<void> refreshSystemColor() async {
    final request = ++_systemColorRequest;
    int? argb;
    try {
      argb = await systemColorChannel.invokeMethod<int>('getSystemAccentColor');
    } on PlatformException {
      // The platform palette is optional.
    }
    if (_disposed || request != _systemColorRequest) return;
    final next = argb == null ? null : Color(argb);
    if (_systemColor == next) return;
    _systemColor = next;
    if (colorMode == ThemeColorMode.system &&
        style == InterfaceStyle.material) {
      notifyListeners();
    }
  }

  ThemeMode themeMode = ThemeMode.system;
  bool floatingBottomBar = true;
  bool savingFloatingBottomBar = false;
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> _writes = Future.value();

  Future<void> load() async {
    try {
      final file = await _fileProvider();
      if (file == null || !await file.exists()) return;
      final data = jsonDecode(await file.readAsString()) as Map;
      final savedColor = data['color'];
      final savedMode = data['themeMode'];
      floatingBottomBar = data['floatingBottomBar'] is bool
          ? data['floatingBottomBar'] as bool
          : true;
      themeMode = ThemeMode.values.firstWhere(
        (mode) => mode.name == savedMode,
        orElse: () => ThemeMode.system,
      );
      final validColor = savedColor is int &&
          savedColor >= 0xFF000000 &&
          savedColor <= 0xFFFFFFFF;
      if (validColor) color = Color(savedColor);
      colorMode = ThemeColorMode.values.firstWhere(
        (mode) => mode.name == data['colorMode'],
        orElse: () => validColor ? ThemeColorMode.custom : defaultColorMode,
      );
      style = InterfaceStyle.values.firstWhere(
        (style) => style.name == data['style'],
        orElse: () => defaultStyle,
      );
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Missing or damaged preferences leave the default appearance usable.
    }
  }

  void preview(
      {Color? color,
      ThemeColorMode? colorMode,
      InterfaceStyle? style,
      ThemeMode? themeMode,
      bool? floatingBottomBar}) {
    if (floatingBottomBar != null) this.floatingBottomBar = floatingBottomBar;
    if (themeMode != null) this.themeMode = themeMode;
    if (color != null) this.color = color;
    this.colorMode =
        colorMode ?? (color != null ? ThemeColorMode.custom : this.colorMode);
    if (style != null) this.style = style;
    notifyListeners();
  }

  Future<void> setFloatingBottomBar(bool value) async {
    if (savingFloatingBottomBar || value == floatingBottomBar) return;
    final previous = floatingBottomBar;
    savingFloatingBottomBar = true;
    preview(floatingBottomBar: value);
    try {
      await save();
    } catch (_) {
      floatingBottomBar = previous;
      rethrow;
    } finally {
      savingFloatingBottomBar = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> save() {
    final data = jsonEncode({
      'color': color.toARGB32(),
      'colorMode': colorMode.name,
      'style': style.name,
      'themeMode': themeMode.name,
      'floatingBottomBar': floatingBottomBar
    });
    final next = _writes.then((_) async {
      final file = await _fileProvider();
      if (file == null) throw const FileSystemException('无法保存外观设置');
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.tmp');
      await temporary.writeAsString(data, flush: true);
      await temporary.rename(file.path);
    });
    _writes = next.catchError((Object _) {});
    return next;
  }
}

class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope(
      {super.key,
      required AppearanceController controller,
      required super.child})
      : super(notifier: controller);
  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}

class AppearanceTextScaler extends TextScaler {
  const AppearanceTextScaler(this.system);
  final TextScaler system;

  @override
  double scale(double fontSize) =>
      system.scale(fontSize) * AppearanceController.fontSizeBaseline;
  @override
  double get textScaleFactor => scale(14) / 14;
  @override
  bool operator ==(Object other) =>
      other is AppearanceTextScaler && other.system == system;
  @override
  int get hashCode => system.hashCode;
}

const _interfaceStyles = {
  InterfaceStyle.miuix: 'Miuix',
  InterfaceStyle.material: 'Material',
};

const _displayModes = {
  ThemeMode.system: '跟随系统',
  ThemeMode.dark: '深色模式',
  ThemeMode.light: '浅色模式',
};

Future<void> _saveAppearance(
    BuildContext context, AppearanceController controller) async {
  try {
    await controller.save();
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('主题设置保存失败，请重试')));
    }
  }
}

class SettingsDropdown<T> extends StatefulWidget {
  const SettingsDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onSelected;

  @override
  State<SettingsDropdown<T>> createState() => _SettingsDropdownState<T>();
}

class _SettingsDropdownState<T> extends State<SettingsDropdown<T>> {
  bool _expanded = false;

  Future<void> _showOptions(bool miuix, double inset) async {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selectedColor = miuix ? MiuixTheme.controlBlue : colors.primary;
    final anchor = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final right = Directionality.of(context) == TextDirection.ltr;
    final edge = Offset(
      right ? anchor.size.width - inset : inset,
      miuix ? anchor.size.height / 2 : anchor.size.height,
    );
    final position = anchor.localToGlobal(edge, ancestor: overlay);
    setState(() => _expanded = true);
    try {
      final selected = await showMenu<T>(
        context: context,
        position: RelativeRect.fromSize(position & Size.zero, overlay.size),
        constraints: BoxConstraints(minWidth: miuix ? 208 : 164, maxWidth: 240),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(miuix ? 22 : 18)),
        color: colors.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        items: [
          for (final entry in widget.options.entries)
            PopupMenuItem<T>(
              key: ValueKey(entry.key),
              value: entry.key,
              child: Semantics(
                selected: entry.key == widget.value,
                child: Row(children: [
                  Expanded(
                    child: Text(
                      entry.value,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: entry.key == widget.value
                            ? selectedColor
                            : colors.onSurface,
                      ),
                    ),
                  ),
                  if (entry.key == widget.value)
                    Icon(Icons.check_rounded, size: 19, color: selectedColor),
                ]),
              ),
            ),
        ],
      );
      if (mounted && selected != null && selected != widget.value) {
        widget.onSelected?.call(selected);
      }
    } finally {
      if (mounted) setState(() => _expanded = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final miuix = MiuixTheme.of(context);
    final grouped =
        context.dependOnInheritedWidgetOfExactType<_PulseSettingsScope>() !=
            null;
    final edgeToEdge = miuix && grouped;
    final inset = grouped ? PulseSettingsGroup.rowInset : 0.0;
    final highlight = miuix ? colors.onSurface.withValues(alpha: .08) : null;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    final canOpen = !_expanded && widget.onSelected != null;
    return Ink(
      color: _expanded ? highlight : null,
      child: InkWell(
        borderRadius: edgeToEdge ? null : BorderRadius.circular(12),
        highlightColor: highlight,
        splashFactory: edgeToEdge ? NoSplash.splashFactory : null,
        onTap: canOpen ? () => _showOptions(miuix, inset) : null,
        child: ConstrainedBox(
          constraints: grouped
              ? BoxConstraints.tightFor(
                  height: PulseSettingsGroup.rowHeightOf(context))
              : const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: inset, vertical: grouped ? 0 : 10),
            child: Row(children: [
              Expanded(
                child: Text(widget.label,
                    style: theme.textTheme.bodyMedium,
                    maxLines: grouped ? 1 : null,
                    overflow: grouped ? TextOverflow.ellipsis : null),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(
                      child: Text(
                        widget.options[widget.value]!,
                        style: secondary,
                        textAlign: TextAlign.end,
                        maxLines: grouped ? 1 : null,
                        overflow: grouped ? TextOverflow.ellipsis : null,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.unfold_more_rounded,
                        size: 17, color: colors.onSurfaceVariant),
                  ],
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class AppearanceTile extends StatelessWidget {
  const AppearanceTile({super.key, this.extraThemeSetting});

  final Widget? extraThemeSetting;

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final rows = [
      SettingsDropdown<InterfaceStyle>(
        key: const ValueKey('appearance-style-menu'),
        label: '界面风格',
        value: controller.style,
        options: _interfaceStyles,
        onSelected: (style) {
          controller.preview(style: style);
          _saveAppearance(context, controller);
        },
      ),
      SettingsCard(
        icon: Icons.palette_outlined,
        title: '主题设置',
        onTap: () => showSettingsSheet<void>(
          context: context,
          builder: (_) => DialogTypography(
            child: AppearanceScope(
              controller: controller,
              child: _ThemeSettingsSheet(extraSetting: extraThemeSetting),
            ),
          ),
        ),
      ),
    ];
    if (context.dependOnInheritedWidgetOfExactType<_PulseSettingsScope>() ==
        null) {
      return PulseSettingsGroup(children: rows);
    }
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

class _ThemeSettingsSheet extends StatelessWidget {
  const _ThemeSettingsSheet({this.extraSetting});
  final Widget? extraSetting;

  static const colors = [
    AppearanceController.defaultColor,
    Color(0xFF7356A6),
    Color(0xFF26745A),
    Color(0xFFA75B29),
    Color(0xFFAD476B),
    Color(0xFF357C85),
    Color(0xFF675F71)
  ];
  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context)!;
    final hue = HSVColor.fromColor(controller.color).hue;
    Future<void> save() => _saveAppearance(context, controller);

    return SettingsSheetContent(
      title: const Text('主题设置'),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsDropdown<ThemeMode>(
              key: const ValueKey('appearance-display-mode-menu'),
              label: '显示模式',
              value: controller.themeMode,
              options: _displayModes,
              onSelected: (mode) {
                controller.preview(themeMode: mode);
                save();
              },
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('floating-bottom-bar'),
              contentPadding: EdgeInsets.zero,
              title: const Text('悬浮底栏'),
              value: controller.floatingBottomBar,
              onChanged: controller.savingFloatingBottomBar
                  ? null
                  : (value) async {
                      try {
                        await controller.setFloatingBottomBar(value);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('主题设置保存失败，请重试')));
                        }
                      }
                    },
            ),
            if (extraSetting != null) extraSetting!,
            if (controller.style == InterfaceStyle.material) ...[
              const SizedBox(height: 12),
              const Text('主题颜色'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final entry in const {
                  ThemeColorMode.system: '跟随系统',
                  ThemeColorMode.custom: '自定义',
                }.entries)
                  ChoiceChip(
                    key: ValueKey('theme-color-mode-${entry.key.name}'),
                    label: Text(entry.value),
                    showCheckmark: false,
                    selected: controller.colorMode == entry.key,
                    onSelected: (_) {
                      controller.preview(colorMode: entry.key);
                      if (entry.key == ThemeColorMode.system) {
                        controller.refreshSystemColor();
                      }
                      save();
                    },
                  ),
              ]),
              if (controller.colorMode == ThemeColorMode.custom) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 12, runSpacing: 12, children: [
                  for (var i = 0; i < colors.length; i++)
                    Semantics(
                        label: '主题颜色 ${i + 1}',
                        button: true,
                        selected: controller.color == colors[i],
                        child: InkWell(
                          key: ValueKey('theme-color-$i'),
                          borderRadius: BorderRadius.circular(16),
                          onTap: () {
                            controller.preview(color: colors[i]);
                            save();
                          },
                          child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                  child: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                          color: colors[i],
                                          shape: BoxShape.circle),
                                      child: controller.color == colors[i]
                                          ? const Icon(Icons.check,
                                              color: Colors.white, size: 18)
                                          : null))),
                        )),
                ]),
                Slider(
                    key: const ValueKey('theme-hue-slider'),
                    min: 0,
                    max: 360,
                    value: hue,
                    label: '色相 ${hue.round()}',
                    onChanged: (value) => controller.preview(
                        color: HSVColor.fromAHSV(1, value, .65, .6).toColor()),
                    onChangeEnd: (_) => save()),
              ],
            ],
          ]),
    );
  }
}

class SettingsCard extends StatelessWidget {
  const SettingsCard(
      {super.key,
      required this.icon,
      required this.title,
      this.subtitle,
      this.onTap,
      this.readOnly = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool readOnly;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final miuix = MiuixTheme.of(context);
    final grouped =
        context.dependOnInheritedWidgetOfExactType<_PulseSettingsScope>() !=
            null;
    final edgeToEdge = grouped && miuix;
    final row = InkWell(
      borderRadius: edgeToEdge ? null : BorderRadius.circular(grouped ? 8 : 20),
      highlightColor: miuix ? colors.onSurface.withValues(alpha: .08) : null,
      splashFactory: edgeToEdge ? NoSplash.splashFactory : null,
      onTap: onTap,
      child: Opacity(
        opacity: onTap != null || readOnly ? 1 : .4,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: PulseSettingsGroup.rowInset,
            vertical: grouped ? 0 : (miuix ? 15 : 12),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 22),
            child: Row(children: [
              Expanded(
                child: Text(title,
                    maxLines: grouped ? 1 : null,
                    overflow: grouped ? TextOverflow.ellipsis : null),
              ),
              if (subtitle != null) ...[
                const SizedBox(width: 10),
                Flexible(
                    child: Text(subtitle!,
                        textAlign: TextAlign.end,
                        maxLines: grouped ? 1 : null,
                        overflow: grouped ? TextOverflow.ellipsis : null,
                        style: TextStyle(
                            fontSize: 12,
                            height: 1.45,
                            color: colors.onSurfaceVariant))),
              ],
            ]),
          ),
        ),
      ),
    );
    return grouped
        ? SizedBox(height: PulseSettingsGroup.rowHeightOf(context), child: row)
        : Card(child: row);
  }
}

class PulseSectionLabel extends StatelessWidget {
  const PulseSectionLabel(this.label, {super.key, this.fontWeight});
  final String label;
  final FontWeight? fontWeight;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.fromLTRB(3, 14, 3, 7),
      child: Text(label,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(fontWeight: fontWeight)));
}

class PulseSettingsGroup extends StatelessWidget {
  const PulseSettingsGroup({super.key, required this.children});

  static const rowInset = 14.0;
  static const rowHeight = 56.0;

  static double rowHeightOf(BuildContext context) {
    final body = Theme.of(context).textTheme.bodyMedium;
    final scaledSize =
        MediaQuery.textScalerOf(context).scale(body?.fontSize ?? 14);
    return math.max(rowHeight, scaledSize * (body?.height ?? 1.45) + 20);
  }

  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final edgeToEdge = MiuixTheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: edgeToEdge
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(_materialCardRadius))
            : null,
        child: _PulseSettingsScope(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

class _PulseSettingsScope extends InheritedWidget {
  const _PulseSettingsScope({required super.child});
  @override
  bool updateShouldNotify(_PulseSettingsScope oldWidget) => false;
}
