import 'dart:ui' as ui;
import 'package:flutter/material.dart';

class InterfaceTheme extends ThemeExtension<InterfaceTheme> {
  const InterfaceTheme({this.mclash = false});
  final bool mclash;

  static bool isMclash(BuildContext context) =>
      Theme.of(context).extension<InterfaceTheme>()?.mclash ?? false;

  static bool isStandard(BuildContext context) => !isMclash(context);

  @override
  InterfaceTheme copyWith({bool? mclash}) =>
      InterfaceTheme(mclash: mclash ?? this.mclash);

  @override
  InterfaceTheme lerp(covariant InterfaceTheme? other, double t) =>
      t < .5 ? this : (other ?? this);
}

Color pulseGlassFill(BuildContext context) =>
    const Color(0xFFBEBEBE).withValues(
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
    final colors = Theme.of(context).colorScheme;
    if (InterfaceTheme.isStandard(context)) {
      return Card(
        color: selected ? colors.primaryContainer : null,
        clipBehavior: Clip.antiAlias,
        child: child,
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fill = navigation
        ? colors.surfaceContainerLow.withValues(alpha: dark ? .62 : .34)
        : selected
            ? pulseGlassFill(context)
            : colors.surfaceContainerLow;
    Widget material = Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: fill,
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
