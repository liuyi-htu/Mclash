import 'interface_strings.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'glass_style.dart';
import 'glass_bottom_bar.dart';

class AddActionIcon extends StatelessWidget {
  const AddActionIcon(
      {super.key, this.enabled = true, this.icon = Icons.add_rounded});
  final bool enabled;
  final IconData icon;
  static const borderRadius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (InterfaceTheme.isStandard(context)) {
      return IgnorePointer(
        child: FloatingActionButton(
          heroTag: null,
          onPressed: () {},
          elevation: enabled ? 6 : 0,
          backgroundColor: enabled
              ? colors.primaryContainer
              : colors.surfaceContainerHighest,
          foregroundColor: enabled
              ? colors.onPrimaryContainer
              : colors.onSurface.withValues(alpha: .38),
          child: Icon(icon, size: 24),
        ),
      );
    }
    return Opacity(
      opacity: enabled ? 1 : .4,
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: colors.primaryContainer,
          borderRadius: borderRadius,
        ),
        child: Icon(icon, color: colors.primary, size: 24),
      ),
    );
  }
}

class AddActionButton extends StatelessWidget {
  const AddActionButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.icon = Icons.add_rounded,
  });
  final String tooltip;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: context.tr(tooltip),
        child: Semantics(
          button: true,
          enabled: onPressed != null,
          label: context.tr(tooltip),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: AddActionIcon(enabled: onPressed != null, icon: icon),
            ),
          ),
        ),
      );
}

FloatingActionButtonLocation managementAddButtonLocation(
        BuildContext context) =>
    floatingActionLocation(context);

FloatingActionButtonLocation floatingActionLocation(BuildContext context) {
  if (!_hasBottomNavigationBar(context)) {
    return FloatingActionButtonLocation.endFloat;
  }
  final barHeight = PulseBottomBar.floatingHeightOf(context);
  if (barHeight != null) {
    final view = View.of(context);
    return _BottomAlignedActionLocation(
        PulseBottomBar.floatingBottomInset + 2 * barHeight,
        systemBottomInset: view.viewPadding.bottom / view.devicePixelRatio);
  }
  final view = View.of(context);
  final dockedHeight = InterfaceTheme.isStandard(context)
      ? (NavigationBarTheme.of(context).height ?? 80)
      : PulseBottomBar.dockedHeightOf(context);
  return _BottomAlignedActionLocation(
      dockedHeight + kFloatingActionButtonMargin,
      systemBottomInset: view.viewPadding.bottom / view.devicePixelRatio);
}

bool _hasBottomNavigationBar(BuildContext context) {
  var found = false;
  context.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is Scaffold && widget.bottomNavigationBar != null) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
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
