import 'interface_strings.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_appearance.dart';
import 'glass_style.dart';

/// Matches the theme sheet's bottom-up route while respecting busy PopScopes.
/// Awaiting removal also keeps text controllers alive during the exit animation.
Future<T?> showSettingsSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final theme = Theme.of(context);
  final glass = !InterfaceTheme.isStandard(context) &&
      (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
  final route = ModalBottomSheetRoute<T>(
    builder: (sheetContext) => _SettingsSheetFrame(
      dismissible: barrierDismissible,
      glass: glass,
      child: builder(sheetContext),
    ),
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: barrierDismissible,
    // The native drag handler calls pop directly and bypasses busy PopScopes.
    // Our handle uses maybePop, just like tapping outside or pressing Back.
    enableDrag: false,
    showDragHandle: false,
    backgroundColor:
        glass ? Colors.transparent : theme.colorScheme.surfaceContainerLow,
    elevation: glass ? 0 : null,
    constraints: const BoxConstraints(maxWidth: 640),
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    settings: const RouteSettings(name: 'settings-sheet'),
  );
  final result = await navigator.push(route);
  await route.completed;
  return result;
}

class _SettingsSheetFrame extends StatefulWidget {
  const _SettingsSheetFrame({
    required this.child,
    required this.dismissible,
    this.glass = false,
  });
  final Widget child;
  final bool dismissible;
  final bool glass;
  @override
  State<_SettingsSheetFrame> createState() => _SettingsSheetFrameState();
}

class _SettingsSheetFrameState extends State<_SettingsSheetFrame> {
  double _drag = 0;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final keyboard = MediaQuery.viewInsetsOf(context).bottom;
          final available =
              (constraints.maxHeight - keyboard).clamp(0.0, double.infinity);
          final handle = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: widget.dismissible ? (_) => _drag = 0 : null,
            onVerticalDragUpdate:
                widget.dismissible ? (d) => _drag += d.delta.dy : null,
            onVerticalDragEnd: widget.dismissible
                ? (d) {
                    if (_drag > 48 || (d.primaryVelocity ?? 0) > 500) {
                      Navigator.of(context).maybePop();
                    }
                  }
                : null,
            child: Semantics(
              label: context.tr('下拉关闭'),
              button: widget.dismissible,
              onTap: widget.dismissible
                  ? () => Navigator.of(context).maybePop()
                  : null,
              child: SizedBox(
                  height: 32,
                  child: Center(
                      child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: .4),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ))),
            ),
          );
          final contents = available < 128
              ? SingleChildScrollView(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [handle, widget.child]))
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [handle, Flexible(child: widget.child)]);
          final inner = SafeArea(top: false, child: contents);
          final theme = Theme.of(context);
          final dark = theme.brightness == Brightness.dark;
          final colors = theme.colorScheme;
          final framed = widget.glass
              ? ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(24)),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow
                            .withValues(alpha: dark ? .62 : .58),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(24)),
                        border: Border.all(
                          color: colors.outlineVariant
                              .withValues(alpha: dark ? .75 : .85),
                        ),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: inner,
                      ),
                    ),
                  ),
                )
              : inner;
          return AnimatedPadding(
            padding: EdgeInsets.only(bottom: keyboard),
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: available),
                child: framed),
          );
        },
      );
}

/// Shared frosted glass wrapper for modal bottom sheets when glass effect is on.
Widget glassModalSheetFrame(
  BuildContext context, {
  required Widget child,
  bool showHandle = true,
}) {
  final glass = !InterfaceTheme.isStandard(context) &&
      (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
  if (!glass) return child;
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final colors = theme.colorScheme;
  final content = showHandle
      ? Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 32,
              height: 4,
              decoration: BoxDecoration(
                color: colors.onSurfaceVariant.withValues(alpha: .4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Flexible(child: child),
          ],
        )
      : child;
  return ClipRRect(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow.withValues(alpha: dark ? .62 : .58),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(
            color: colors.outlineVariant.withValues(alpha: dark ? .75 : .85),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: content,
        ),
      ),
    ),
  );
}

/// Shared title, scrollable body and actions for settings sheets.
class SettingsSheetContent extends StatelessWidget {
  const SettingsSheetContent(
      {super.key, this.title, this.content, this.actions});
  final Widget? title, content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final heading = title == null
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: DefaultTextStyle.merge(
                  style: Theme.of(context).textTheme.titleLarge,
                  child:
                      Semantics(namesRoute: true, header: true, child: title!),
                ),
              );
        final body = Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: content ?? const SizedBox.shrink());
        final buttons = actions == null || actions!.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions!),
              );
        if (!constraints.hasBoundedHeight || constraints.maxHeight < 180) {
          return SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                if (heading != null) heading,
                body,
                if (buttons != null) buttons
              ]));
        }
        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (heading != null) heading,
              Flexible(child: SingleChildScrollView(child: body)),
              if (buttons != null) buttons
            ]);
      });
}
