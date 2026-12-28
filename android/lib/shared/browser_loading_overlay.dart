import 'interface_strings.dart';
import 'package:flutter/material.dart';

class BrowserLoadingOverlay extends StatefulWidget {
  const BrowserLoadingOverlay({
    super.key,
    required this.active,
    required this.child,
    this.topOffset = 0,
  });

  final bool active;
  final Widget child;
  final double topOffset;

  @override
  State<BrowserLoadingOverlay> createState() => _BrowserLoadingOverlayState();
}

class _BrowserLoadingOverlayState extends State<BrowserLoadingOverlay>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this);
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(covariant BrowserLoadingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      _start();
    } else {
      _progress
          .animateTo(1,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut)
          .then((_) {
        if (mounted && !widget.active) setState(() => _visible = false);
      });
    }
  }

  void _start() {
    _visible = true;
    _progress.value = .08;
    _progress.animateTo(.9,
        duration: const Duration(milliseconds: 2400),
        curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final color = Theme.of(context).colorScheme.primary;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned(
          top: widget.topOffset,
          left: 0,
          right: 0,
          height: 2,
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: (reduceMotion ? widget.active : _visible) ? 1 : 0,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              child: Semantics(
                label: context.tr('正在加载'),
                child: AnimatedBuilder(
                  animation: _progress,
                  child: ColoredBox(color: color),
                  builder: (context, child) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: reduceMotion ? .4 : _progress.value,
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
