import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_appearance.dart';
import 'glass_style.dart';
import 'interface_strings.dart';
import 'pulse_icons.dart';

class PulseBottomBar extends StatefulWidget {
  const PulseBottomBar(
      {super.key, required this.index, required this.onSelected});
  final int index;
  final ValueChanged<int> onSelected;
  static const icons = [
    Icons.home_outlined,
    Icons.hub_outlined,
    Icons.inventory_2_outlined,
    Icons.settings_outlined
  ];
  static const labels = ['首页', '代理', '配置', '设置'];
  static const floatingBottomInset = 16.0;
  static const _floatingPanelPadding = 6.0;

  static double? floatingHeightOf(BuildContext context) {
    if (InterfaceTheme.isStandard(context) || !_isFloating(context)) {
      return null;
    }
    return _destinationHeight(context, floating: true) +
        2 * _floatingPanelPadding;
  }

  static bool _isFloating(BuildContext context) =>
      AppearanceScope.maybeOf(context)?.floatingBottomBar ?? true;

  static double _destinationHeight(BuildContext context,
          {required bool floating}) =>
      math.max(floating ? 54.0 : 44.0,
          26 + MediaQuery.textScalerOf(context).scale(11) * 1.45);

  static double dockedHeightOf(BuildContext context) =>
      _destinationHeight(context, floating: false) + 20;

  @override
  State<PulseBottomBar> createState() => _PulseBottomBarState();
}

class _PulseBottomBarState extends State<PulseBottomBar> {
  final _nodes = List.generate(4, (_) => FocusNode());
  double? _dragPosition;
  bool _pointerCancelled = false;

  @override
  void didUpdateWidget(covariant PulseBottomBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index &&
        _nodes.any((node) => node.hasFocus)) {
      _nodes[widget.index].requestFocus();
    }
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _move(double x, double cellWidth) {
    final next = (x / cellWidth - .5).clamp(0.0, 3.0);
    final target = next.round();
    if (_nodes.any((node) => node.hasFocus) && !_nodes[target].hasFocus) {
      _nodes[target].requestFocus();
    }
    setState(() => _dragPosition = next);
  }

  void _cancelDrag() {
    if (_nodes.any((node) => node.hasFocus) && !_nodes[widget.index].hasFocus) {
      _nodes[widget.index].requestFocus();
    }
    setState(() => _dragPosition = null);
  }

  void _commit() {
    final next = _pointerCancelled ? null : _dragPosition?.round();
    final target = next ?? widget.index;
    if (_nodes.any((node) => node.hasFocus) && !_nodes[target].hasFocus) {
      _nodes[target].requestFocus();
    }
    setState(() => _dragPosition = null);
    if (next != null && next != widget.index) widget.onSelected(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (InterfaceTheme.isStandard(context)) {
      return NavigationBar(
        selectedIndex: widget.index,
        onDestinationSelected: widget.onSelected,
        destinations: [
          for (var i = 0; i < PulseBottomBar.labels.length; i++)
            NavigationDestination(
              icon: Icon(PulseBottomBar.icons[i]),
              selectedIcon: Icon(PulseBottomBar.icons[i]),
              label: context.tr(PulseBottomBar.labels[i]),
            ),
        ],
      );
    }
    final floating = PulseBottomBar._isFloating(context);
    final translucent =
        AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    Color destinationColor(int destination, bool selected) {
      return selected ? colors.primary : colors.onSurfaceVariant;
    }

    final height =
        PulseBottomBar._destinationHeight(context, floating: floating);
    final floatingVerticalPadding = PulseBottomBar._floatingPanelPadding;
    final floatingRadius = height / 2 + floatingVerticalPadding;
    final duration =
        _dragPosition != null || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220);
    final content = Padding(
      padding: EdgeInsets.only(
          top: floating ? 8 : 0,
          bottom: floating ? PulseBottomBar.floatingBottomInset : 0),
      child: LayoutBuilder(builder: (context, constraints) {
        final width = floating
            ? math.min(440.0, constraints.maxWidth - 32)
            : constraints.maxWidth;
        Widget bar = Padding(
          padding: EdgeInsets.symmetric(
              horizontal: 6, vertical: floating ? floatingVerticalPadding : 10),
          child: LayoutBuilder(builder: (context, inner) {
            final cellWidth = inner.maxWidth / 4;
            final position = _dragPosition ?? widget.index.toDouble();
            final selected = position.round();
            return Listener(
                onPointerDown: (_) => _pointerCancelled = false,
                onPointerCancel: (_) {
                  _pointerCancelled = true;
                  _cancelDrag();
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) =>
                      _move(d.localPosition.dx, cellWidth),
                  onHorizontalDragUpdate: (d) =>
                      _move(d.localPosition.dx, cellWidth),
                  onHorizontalDragEnd: (_) => _commit(),
                  onHorizontalDragCancel: _cancelDrag,
                  child: SizedBox(
                      height: height,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (translucent)
                            AnimatedPositioned(
                              key: const ValueKey('bottom-glass-indicator'),
                              duration: duration,
                              curve: Curves.easeOutCubic,
                              left: position * cellWidth,
                              width: cellWidth,
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                  child: TweenAnimationBuilder<double>(
                                      key: const ValueKey('bottom-glass-scale'),
                                      tween: Tween(
                                          begin: 0,
                                          end: _dragPosition != null ? 1 : 0),
                                      duration: MediaQuery.disableAnimationsOf(context)
                                          ? Duration.zero
                                          : const Duration(milliseconds: 160),
                                      curve: Curves.easeOutCubic,
                                      builder: (_, progress, child) => Transform.translate(
                                          offset: floating
                                              ? Offset.zero
                                              : Offset(
                                                  0,
                                                  -math.max(0, height * .6 / 2 - 10) *
                                                      progress),
                                          child: Transform.scale(
                                              alignment: floating
                                                  ? Alignment.center
                                                  : Alignment(
                                                      position / 1.5 - 1, 0),
                                              scaleX: 1 + .22 * progress,
                                              scaleY: 1 + .6 * progress,
                                              child: GlassSurface(
                                                  lifted: _dragPosition != null,
                                                  showShadow: progress > 0,
                                                  selected: true,
                                                  radius: floating ? height / 2 : 15,
                                                  dragProgress: floating ? progress : null,
                                                  borderRadius: floating && progress > 0 ? BorderRadius.lerp(BorderRadius.circular(height / 2), BorderRadius.circular(height * .44), progress) : null,
                                                  child: const SizedBox.expand()))))),
                            ),
                          Row(children: [
                            for (var i = 0; i < 4; i++)
                              Expanded(
                                  child: Focus(
                                focusNode: _nodes[i],
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  final key = event.logicalKey;
                                  final next = key ==
                                          LogicalKeyboardKey.arrowRight
                                      ? (i + 1) % 4
                                      : key == LogicalKeyboardKey.arrowLeft
                                          ? (i + 3) % 4
                                          : key == LogicalKeyboardKey.home
                                              ? 0
                                              : key == LogicalKeyboardKey.end
                                                  ? 3
                                                  : null;
                                  if (next == null) {
                                    return KeyEventResult.ignored;
                                  }
                                  widget.onSelected(next);
                                  _nodes[next].requestFocus();
                                  return KeyEventResult.handled;
                                },
                                child: Semantics(
                                  selected: selected == i,
                                  button: true,
                                  child: InkWell(
                                    key: ValueKey('bottom-destination-$i'),
                                    canRequestFocus: false,
                                    borderRadius: BorderRadius.circular(
                                        floating ? height / 2 : 15),
                                    onTap: () {
                                      _nodes[i].requestFocus();
                                      widget.onSelected(i);
                                    },
                                    child: SizedBox(
                                        height: height,
                                        child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            PulseIcon(PulseBottomBar.icons[i],
                                                size: 18,
                                                color: destinationColor(
                                                    i, selected == i)),
                                            const SizedBox(height: 2),
                                            UiText(PulseBottomBar.labels[i],
                                                maxLines: 1,
                                                style: TextStyle(
                                                    fontSize: 11,
                                                    height: 1.45,
                                                    color: destinationColor(
                                                        i, selected == i),
                                                    fontWeight: selected == i
                                                        ? FontWeight.w600
                                                        : FontWeight.w400)),
                                          ],
                                        )),
                                  ),
                                ),
                              )),
                          ]),
                        ],
                      )),
                ));
          }),
        );
        if (floating) {
          bar = Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
                child: GlassSurface(
                    key: const ValueKey('floating-bottom-surface'),
                    blur: translucent,
                    navigation: true,
                    showShadow: false,
                    radius: floatingRadius,
                    child: const SizedBox.shrink())),
            Material(type: MaterialType.transparency, child: bar),
          ]);
          if (translucent) {
            bar = DecoratedBox(
              key: const ValueKey('floating-bottom-shadow'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(floatingRadius),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                        alpha: colors.brightness == Brightness.dark ? .2 : .1),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: bar,
            );
          }
          return Align(
              heightFactor: 1, child: SizedBox(width: width, child: bar));
        }
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        final dark = colors.brightness == Brightness.dark;
        final docked = Material(
          key: const ValueKey('docked-bottom-surface'),
          color: translucent
              ? colors.surfaceContainer.withValues(alpha: dark ? .44 : .28)
              : colors.surfaceContainer,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                    color: colors.outlineVariant
                        .withValues(alpha: translucent ? .5 : .65)),
              ),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: width, child: bar),
              if (bottomInset > 0) SizedBox(height: bottomInset),
            ]),
          ),
        );
        if (!translucent) return docked;
        return ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
            child: docked,
          ),
        );
      }),
    );
    if (!floating) return content;
    final bottomBlockHeight = MediaQuery.paddingOf(context).bottom +
        PulseBottomBar.floatingBottomInset;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottomBlockHeight,
          child: const Listener(
            behavior: HitTestBehavior.opaque,
            child: SizedBox.expand(),
          ),
        ),
        SafeArea(top: false, child: content),
      ],
    );
  }
}
