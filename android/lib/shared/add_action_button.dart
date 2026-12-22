import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'glass_style.dart';
import 'glass_bottom_bar.dart';

class AddActionIcon extends StatelessWidget {
  const AddActionIcon({super.key, this.enabled = true});
  final bool enabled;
  static const borderRadius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final miuix = MiuixTheme.of(context);
    return Opacity(
      opacity: enabled ? 1 : .4,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: miuix ? MiuixTheme.actionBlue : colors.primaryContainer,
          borderRadius: borderRadius,
        ),
        child: Icon(Icons.add_rounded,
            color: miuix ? Colors.white : colors.primary, size: 24),
      ),
    );
  }
}

class AddActionButton extends StatelessWidget {
  const AddActionButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
  });
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          enabled: onPressed != null,
          label: tooltip,
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: AddActionIcon(enabled: onPressed != null),
            ),
          ),
        ),
      );
}

FloatingActionButtonLocation managementAddButtonLocation(
        BuildContext context) =>
    floatingActionLocation(context, reserveDockedSpace: true);

FloatingActionButtonLocation floatingActionLocation(BuildContext context,
    {bool reserveDockedSpace = false}) {
  final barHeight = PulseBottomBar.floatingHeightOf(context);
  if (barHeight != null) {
    final view = View.of(context);
    return _BottomAlignedActionLocation(
        PulseBottomBar.floatingBottomInset + 2 * barHeight,
        systemBottomInset: view.viewPadding.bottom / view.devicePixelRatio);
  }
  if (reserveDockedSpace) {
    return _BottomAlignedActionLocation(
        (NavigationBarTheme.of(context).height ?? 80) +
            kFloatingActionButtonMargin);
  }
  return FloatingActionButtonLocation.endFloat;
}

double floatingActionBottomPadding(BuildContext context, double minimum,
    {bool includeBottomBar = true}) {
  final barHeight = PulseBottomBar.floatingHeightOf(context);
  if (barHeight == null) return minimum;
  final bottomBarSpace = includeBottomBar
      ? barHeight +
          PulseBottomBar.floatingBottomInset +
          MediaQuery.viewPaddingOf(context).bottom
      : 0.0;
  return math.max(
      minimum, bottomBarSpace + barHeight + 56 + kFloatingActionButtonMargin);
}

class _BottomAlignedActionLocation extends FloatingActionButtonLocation {
  const _BottomAlignedActionLocation(this.bottomClearance,
      {this.systemBottomInset = 0});
  final double bottomClearance;
  final double systemBottomInset;

  // Scaffold animates when the location changes, even on a rebuild.
  @override
  bool operator ==(Object other) =>
      other is _BottomAlignedActionLocation &&
      bottomClearance == other.bottomClearance &&
      systemBottomInset == other.systemBottomInset;

  @override
  int get hashCode => Object.hash(bottomClearance, systemBottomInset);

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) {
    final offset = FloatingActionButtonLocation.endFloat.getOffset(geometry);
    if (geometry.minInsets.bottom > 0) return offset;
    final alignedTop = geometry.scaffoldSize.height -
        math.max(geometry.minViewPadding.bottom, systemBottomInset) -
        bottomClearance -
        geometry.floatingActionButtonSize.height;
    return Offset(offset.dx,
        math.min(offset.dy, math.max(geometry.contentTop, alignedTop)));
  }
}
