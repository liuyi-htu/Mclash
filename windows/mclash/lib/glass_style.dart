import 'dart:ui' as ui;
import 'package:flutter/material.dart';

class MiuixTheme extends ThemeExtension<MiuixTheme> {
  const MiuixTheme({required this.enabled});
  final bool enabled;

  static const controlBlue = Color(0xFF3482FF);
  static const addButtonBlue = Color(0xFF448BFF);
  static const saveButtonBlue = Color(0xFF1E72E8);
  static const successGreen = Color(0xFF36D167);

  static ButtonStyle? saveButtonStyle(BuildContext context,
      [ButtonStyle? base]) {
    if (!of(context)) return base;
    final blue = FilledButton.styleFrom(
      backgroundColor: saveButtonBlue,
      foregroundColor: Colors.white,
    );
    return base?.merge(blue) ?? blue;
  }

  static bool of(BuildContext context) =>
      Theme.of(context).extension<MiuixTheme>()?.enabled ?? false;

  static Color navigationGlass(Brightness brightness) =>
      brightness == Brightness.dark
          ? const Color(0xC9282828)
          : const Color(0x7DFFFFFF);

  static Color navigationInk(Brightness brightness) =>
      brightness == Brightness.dark ? Colors.white : Colors.black;

  @override
  MiuixTheme copyWith({bool? enabled}) =>
      MiuixTheme(enabled: enabled ?? this.enabled);

  @override
  MiuixTheme lerp(covariant MiuixTheme? other, double t) =>
      t < .5 ? this : (other ?? this);
}

Color pulseGlassFill(BuildContext context) => MiuixTheme.of(context)
    ? Theme.of(context).colorScheme.primaryContainer
    : const Color(0xFFBEBEBE).withValues(
        alpha: Theme.of(context).brightness == Brightness.dark ? .16 : .12);

/// One clipped blur for bounded controls; list cards only paint their material.
class GlassSurface extends StatelessWidget {
  const GlassSurface(
      {super.key,
      required this.child,
      this.selected = false,
      this.proxy = false,
      this.borderSide,
      this.blur = false,
      this.navigation = false,
      this.lifted = false,
      this.radius = 20});
  final Widget child;
  final bool selected, proxy, blur, navigation, lifted;
  final double radius;
  final BorderSide? borderSide;

  @override
  Widget build(BuildContext context) {
    final rounding = BorderRadius.circular(radius);
    final colors = Theme.of(context).colorScheme;
    if (MiuixTheme.of(context)) {
      final surface = navigation
          ? MiuixTheme.navigationGlass(colors.brightness)
          : colors.surfaceContainerLow.withValues(alpha: .72);
      final fill = selected
          ? Color.lerp(
              surface.withValues(alpha: 1),
              colors.primary,
              .18,
            )!
              .withValues(alpha: .56)
          : surface;
      final material = Material(
        color: fill,
        shape: RoundedRectangleBorder(
          borderRadius: rounding,
          side: borderSide ??
              BorderSide(color: colors.outlineVariant.withValues(alpha: .65)),
        ),
        child: child,
      );
      return ClipRRect(
        borderRadius: rounding,
        child: blur
            ? BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: material,
              )
            : material,
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill =
        selected ? pulseGlassFill(context) : colors.surfaceContainerLow;
    Widget material = Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: fill,
          gradient: proxy
              ? RadialGradient(
                  center: Alignment.topRight,
                  radius: 1.25,
                  colors: [
                    colors.primary.withValues(alpha: .09),
                    Colors.transparent
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(radius),
          border: Border.fromBorderSide(borderSide ??
              BorderSide(
                  width: proxy ? 1.5 : 1,
                  color: selected && proxy
                      ? colors.primary.withValues(alpha: .65)
                      : selected
                          ? const Color(0xFFA0A0A0).withValues(alpha: .16)
                          : colors.outlineVariant)),
        ),
        child: child,
      ),
    );
    if (blur) {
      material = BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: material);
    }
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: (dark ? Colors.black : const Color(0xFF828282))
                .withValues(alpha: dark ? .3 : .2),
            blurRadius: lifted ? 24 : (selected ? 10 : 14),
            spreadRadius: lifted ? 4 : 0,
            offset: const Offset(0, 3),
          )
        ],
      ),
      child: ClipRRect(
          borderRadius: BorderRadius.circular(radius), child: material),
    );
  }
}
