import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'glass_style.dart';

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
              child: AddActionIcon(enabled: onPressed != null, icon: icon),
            ),
          ),
        ),
      );
}

FloatingActionButtonLocation managementAddButtonLocation(
        BuildContext context) =>
    _ConfigAlignedAddButtonLocation(
        NavigationBarTheme.of(context).height ?? 80);

class _ConfigAlignedAddButtonLocation extends FloatingActionButtonLocation {
  const _ConfigAlignedAddButtonLocation(this.navigationBarHeight);
  final double navigationBarHeight;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) {
    final offset = FloatingActionButtonLocation.endFloat.getOffset(geometry);
    if (geometry.minInsets.bottom > 0) return offset;
    final alignedTop = geometry.scaffoldSize.height -
        geometry.minViewPadding.bottom -
        navigationBarHeight -
        kFloatingActionButtonMargin -
        geometry.floatingActionButtonSize.height;
    return Offset(offset.dx, math.min(offset.dy, math.max(0, alignedTop)));
  }
}
