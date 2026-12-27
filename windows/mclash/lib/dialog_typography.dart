import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_appearance.dart';
import 'glass_style.dart';

TextStyle? pulseDialogTitleStyle(BuildContext context) {
  if (InterfaceTheme.isStandard(context)) return null;
  final theme = Theme.of(context);
  return theme.textTheme.titleMedium?.copyWith(
    fontSize: 18,
    height: 1.45,
    fontWeight: FontWeight.w600,
    color: theme.colorScheme.onSurface,
  );
}

ShapeBorder? pulseDialogShape(BuildContext context, {double radius = 20}) {
  if (InterfaceTheme.isStandard(context)) return null;
  final theme = Theme.of(context);
  final glass = AppearanceScope.maybeOf(context)?.translucentBars ?? false;
  final dark = theme.brightness == Brightness.dark;
  return RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(radius),
    side: glass
        ? BorderSide(
            color: theme.colorScheme.outlineVariant
                .withValues(alpha: dark ? .75 : .85),
          )
        : BorderSide.none,
  );
}

/// Shared type sizes for modal titles, controls, body text and hints.
/// System text scaling and platform font families remain inherited.
class DialogTypography extends StatelessWidget {
  const DialogTypography({
    super.key,
    required this.child,
    this.regularWeight = false,
  });
  final Widget child;
  final bool regularWeight;

  @override
  Widget build(BuildContext context) {
    if (InterfaceTheme.isStandard(context)) return child;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    // Dropdowns and text fields use titleMedium, which is semibold in the
    // page theme. Modal controls should use the same regular weight as body text.
    TextStyle? body(TextStyle? style) => style?.copyWith(
        fontSize: 14,
        height: 1.45,
        letterSpacing: 0,
        fontWeight: FontWeight.w400);
    final title = theme.textTheme.titleMedium?.copyWith(
        fontSize: 18,
        height: 1.45,
        letterSpacing: 0,
        fontWeight: regularWeight ? FontWeight.normal : FontWeight.w600,
        color: colors.onSurface);
    final hint = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.45,
      letterSpacing: 0,
      fontWeight: regularWeight ? FontWeight.normal : null,
    );
    final control = body(theme.textTheme.labelLarge);
    final glass = AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    final wrapped = glass && child is AlertDialog
        ? BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: child,
          )
        : child;
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          titleLarge: title,
          titleMedium: body(theme.textTheme.titleMedium),
          titleSmall: body(theme.textTheme.titleSmall),
          bodyLarge: body(theme.textTheme.bodyLarge),
          bodyMedium: body(theme.textTheme.bodyMedium),
          bodySmall: hint,
          labelLarge: control,
          labelMedium: body(theme.textTheme.labelMedium),
          labelSmall: hint,
        ),
        dialogTheme: theme.dialogTheme.copyWith(
          titleTextStyle: title,
          contentTextStyle: body(theme.textTheme.bodyMedium),
        ),
        listTileTheme: theme.listTileTheme.copyWith(
          titleTextStyle: body(theme.textTheme.bodyMedium),
          subtitleTextStyle: hint,
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          labelStyle: body(theme.textTheme.bodyMedium),
          floatingLabelStyle: body(theme.textTheme.bodyMedium),
          hintStyle: body(theme.textTheme.bodyMedium),
          helperStyle: hint,
          errorStyle: hint?.copyWith(color: colors.error),
        ),
        textButtonTheme: TextButtonThemeData(
          style: (theme.textButtonTheme.style ?? const ButtonStyle())
              .copyWith(textStyle: WidgetStatePropertyAll(control)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: (theme.filledButtonTheme.style ?? const ButtonStyle())
              .copyWith(textStyle: WidgetStatePropertyAll(control)),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: (theme.outlinedButtonTheme.style ?? const ButtonStyle())
              .copyWith(textStyle: WidgetStatePropertyAll(control)),
        ),
      ),
      child: wrapped,
    );
  }
}
