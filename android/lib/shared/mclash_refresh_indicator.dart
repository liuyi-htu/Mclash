import 'interface_strings.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_appearance.dart';
import 'glass_style.dart';

enum _RefreshPhase { idle, pulling, armed, refreshing, done }

/// Unified custom pull-to-refresh indicator that adapts to the active glass setting.
///
/// - When glass is enabled (and the theme is not standard), displays a floating
///   translucent [GlassSurface] pill with subtle damped content shift.
/// - When glass is disabled (including standard theme), pushes the full scroll
///   content down and reveals a minimal progress ring with no background box.
class MclashRefreshIndicator extends StatefulWidget {
  const MclashRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
    this.glass,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final double edgeOffset;
  final bool? glass;

  @override
  State<MclashRefreshIndicator> createState() => _MclashRefreshIndicatorState();
}

class _MclashRefreshIndicatorState extends State<MclashRefreshIndicator>
    with TickerProviderStateMixin {
  static const _activationDeadzone = 80.0;
  static const _triggerOffset = 72.0;
  static const _maxPullOffset = 104.0;
  static const _glassHoldOffset = 54.0;
  static const _pushHoldOffset = 62.0;
  static const _glassChildFactor = 0.45;
  static const _dampingScale = 130.0;
  static const _doneHoldDuration = Duration(milliseconds: 320);
  static const _settleDuration = Duration(milliseconds: 260);
  static const _popDuration = Duration(milliseconds: 220);

  late final AnimationController _offsetController;
  late final AnimationController _spinController;
  late final AnimationController _popController;
  late final Animation<double> _popScale;

  @override
  void initState() {
    super.initState();
    _offsetController = AnimationController.unbounded(vsync: this)
      ..addListener(_onOffsetTick);
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
    _popController = AnimationController(
      vsync: this,
      duration: _popDuration,
    );
    _popScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.07)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.07, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 55,
      ),
    ]).animate(_popController);
  }

  Timer? _doneTimer;
  _RefreshPhase _phase = _RefreshPhase.idle;
  double _rawDrag = 0;
  double _pullOffset = 0;
  bool _eligible = false;
  bool _dragging = false;
  bool _hapticFired = false;
  bool _pendingIdle = false;

  void _onOffsetTick() {
    if (!mounted) return;
    setState(() {
      _pullOffset = math.max(0, _offsetController.value);
    });
  }

  bool _resolveGlass(BuildContext context) {
    if (InterfaceTheme.isStandard(context)) return false;
    if (widget.glass != null) return widget.glass!;
    return AppearanceScope.maybeOf(context)?.translucentBars ?? false;
  }

  double _dampedOffset(double raw) {
    final effective = raw - _activationDeadzone;
    if (effective <= 0) return 0;
    return _maxPullOffset * (1 - math.exp(-effective / _dampingScale));
  }

  double _rawFromOffset(double offset) {
    if (offset <= 0) return 0;
    final ratio = (offset / _maxPullOffset).clamp(0.0, 0.999);
    return _activationDeadzone - _dampingScale * math.log(1 - ratio);
  }

  void _applyPull(double nextRaw) {
    _rawDrag = math.max(0, nextRaw);
    final nextOffset = _dampedOffset(_rawDrag);
    _offsetController.value = nextOffset;
    _pullOffset = nextOffset;
    if (nextOffset <= 0.5) {
      _hapticFired = false;
      if (_phase != _RefreshPhase.idle) {
        setState(() => _phase = _RefreshPhase.idle);
      }
      return;
    }
    if (nextOffset >= _triggerOffset) {
      if (!_hapticFired) {
        _hapticFired = true;
        HapticFeedback.selectionClick();
        _popController.forward(from: 0);
      }
      if (_phase != _RefreshPhase.armed) {
        setState(() => _phase = _RefreshPhase.armed);
      }
    } else {
      if (nextOffset < _triggerOffset) {
        _hapticFired = false;
      }
      if (_phase != _RefreshPhase.pulling) {
        setState(() => _phase = _RefreshPhase.pulling);
      }
    }
  }

  Future<void> _animateOffsetTo(double target, {bool toIdle = false}) async {
    _pendingIdle = toIdle;
    _offsetController.value = _pullOffset;
    try {
      await _offsetController.animateTo(
        target,
        duration: _settleDuration,
        curve: target == 0 ? Curves.easeOutCubic : Curves.easeOut,
      );
    } on TickerCanceled {
      return;
    }
    if (!mounted) return;
    if (_pendingIdle && toIdle) {
      _pendingIdle = false;
      setState(() {
        _rawDrag = 0;
        _pullOffset = 0;
        _hapticFired = false;
        _phase = _RefreshPhase.idle;
      });
    }
  }

  Future<void> _startRefresh() async {
    if (_phase == _RefreshPhase.refreshing || _phase == _RefreshPhase.done) {
      return;
    }
    _doneTimer?.cancel();
    _doneTimer = null;
    _pendingIdle = false;
    final glass = _resolveGlass(context);
    final holdOffset = glass ? _glassHoldOffset : _pushHoldOffset;
    setState(() {
      _phase = _RefreshPhase.refreshing;
    });
    _spinController.repeat();
    unawaited(_animateOffsetTo(holdOffset));
    try {
      await widget.onRefresh();
      if (!mounted) return;
      _spinController.stop();
      setState(() {
        _phase = _RefreshPhase.done;
      });
      _doneTimer = Timer(_doneHoldDuration, () {
        if (!mounted) return;
        unawaited(_animateOffsetTo(0, toIdle: true));
      });
    } catch (_) {
      if (!mounted) return;
      _spinController.stop();
      setState(() {
        _phase = _RefreshPhase.idle;
      });
      unawaited(_animateOffsetTo(0, toIdle: true));
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (_phase == _RefreshPhase.refreshing || _phase == _RefreshPhase.done) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        _pendingIdle = false;
        _offsetController.stop();
        _eligible = notification.metrics.extentBefore <= 0.5 || _pullOffset > 0;
        _rawDrag = _eligible ? _rawFromOffset(_pullOffset) : 0;
        _dragging = _eligible;
      }
      return false;
    }
    if (notification is OverscrollNotification) {
      if (_eligible && notification.dragDetails != null) {
        if (notification.overscroll < 0) {
          _dragging = true;
          _applyPull(_rawDrag - notification.overscroll);
        } else if (_rawDrag > 0 && notification.overscroll > 0) {
          _applyPull(_rawDrag - notification.overscroll);
        }
      }
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (_eligible && notification.dragDetails != null) {
        final metrics = notification.metrics;
        if (metrics.pixels < metrics.minScrollExtent) {
          _dragging = true;
          _applyPull(metrics.minScrollExtent - metrics.pixels);
        } else if (_rawDrag > 0 && (notification.scrollDelta ?? 0) > 0) {
          _applyPull(_rawDrag - notification.scrollDelta!);
        } else if (_rawDrag == 0 &&
            metrics.pixels > metrics.minScrollExtent + 0.5) {
          _eligible = false;
          _dragging = false;
        }
      }
      return false;
    }
    if (notification is ScrollEndNotification) {
      final wasActive = _dragging ||
          _phase == _RefreshPhase.pulling ||
          _phase == _RefreshPhase.armed;
      _dragging = false;
      _eligible = false;
      if (!wasActive) return false;
      if (_phase == _RefreshPhase.armed) {
        unawaited(_startRefresh());
      } else if (_pullOffset > 0 || _phase == _RefreshPhase.pulling) {
        unawaited(_animateOffsetTo(0, toIdle: true));
      } else {
        _rawDrag = 0;
      }
    }
    return false;
  }

  @override
  void dispose() {
    _doneTimer?.cancel();
    _doneTimer = null;
    _offsetController.dispose();
    _spinController.dispose();
    _popController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glass = _resolveGlass(context);
    final showIndicator = _phase != _RefreshPhase.idle || _pullOffset > 0.5;
    final progress = (_pullOffset / _triggerOffset).clamp(0.0, 1.0);
    final childDy = glass ? _pullOffset * _glassChildFactor : _pullOffset;

    return NotificationListener<OverscrollIndicatorNotification>(
      onNotification: (notification) {
        if (notification.depth == 0 && notification.leading) {
          notification.disallowIndicator();
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Transform.translate(
              offset: Offset(0, childDy),
              child: widget.child,
            ),
            if (showIndicator)
              if (glass)
                _buildGlassPill(context, progress)
              else
                _buildMinimalRing(context, progress),
          ],
        ),
      ),
    );
  }

  Color _successColor(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFF4CC38A)
      : const Color(0xFF1F9D68);

  Widget _buildGlassPill(BuildContext context, double progress) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final opacity = ((_pullOffset - 4) / 24).clamp(0.0, 1.0);
    final slideProgress = (_pullOffset / _glassHoldOffset).clamp(0.0, 1.25);
    final top = widget.edgeOffset - 22.0 + 32.0 * slideProgress;
    final done = _phase == _RefreshPhase.done;
    final label = switch (_phase) {
      _RefreshPhase.armed => '松手刷新',
      _RefreshPhase.refreshing => '正在刷新',
      _RefreshPhase.done => '已更新',
      _ => '下拉刷新',
    };
    final accent = done ? _successColor(theme.brightness) : colors.primary;

    return Positioned(
      top: top,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Opacity(
            opacity: opacity,
            child: ScaleTransition(
              scale: _popScale,
              child: GlassSurface(
                key: const ValueKey('mclash-refresh-glass-pill'),
                blur: true,
                navigation: true,
                radius: 999,
                borderSide: BorderSide(
                  color:
                      colors.outlineVariant.withValues(alpha: dark ? .65 : .80),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _IndicatorGlyph(
                        phase: _phase,
                        progress: progress,
                        spinAnimation: _spinController,
                        color: accent,
                        trackColor:
                            colors.outlineVariant.withValues(alpha: .35),
                        size: 17,
                      ),
                      const SizedBox(width: 8),
                      UiText(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 13,
                          height: 1.2,
                          fontWeight: FontWeight.w500,
                          color: done ? accent : colors.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinimalRing(BuildContext context, double progress) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final opacity = ((_pullOffset - 6) / 28).clamp(0.0, 1.0);
    final done = _phase == _RefreshPhase.done;
    final label = switch (_phase) {
      _RefreshPhase.armed => '松手刷新',
      _RefreshPhase.refreshing => '正在刷新…',
      _RefreshPhase.done => '已刷新',
      _ => '下拉刷新',
    };
    final accent = done ? _successColor(theme.brightness) : colors.primary;

    return Positioned(
      top: widget.edgeOffset,
      left: 0,
      right: 0,
      height: math.max(0, _pullOffset),
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Center(
            key: const ValueKey('mclash-refresh-minimal-ring'),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _IndicatorGlyph(
                    phase: _phase,
                    progress: progress,
                    spinAnimation: _spinController,
                    color: accent,
                    trackColor: colors.outlineVariant.withValues(alpha: .30),
                    size: 17,
                  ),
                  const SizedBox(width: 8),
                  UiText(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      height: 1.2,
                      color: done ? accent : colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _IndicatorGlyph extends StatelessWidget {
  const _IndicatorGlyph({
    required this.phase,
    required this.progress,
    required this.spinAnimation,
    required this.color,
    required this.trackColor,
    required this.size,
  });

  final _RefreshPhase phase;
  final double progress;
  final Animation<double> spinAnimation;
  final Color color;
  final Color trackColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (phase == _RefreshPhase.done) {
      return Icon(Icons.check_rounded, size: size, color: color);
    }
    if (phase == _RefreshPhase.refreshing) {
      return RotationTransition(
        turns: spinAnimation,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _ArcProgressPainter(
              progress: 260 / 300,
              color: color,
              trackColor: trackColor,
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ArcProgressPainter(
          progress: progress,
          color: color,
          trackColor: trackColor,
        ),
      ),
    );
  }
}

class _ArcProgressPainter extends CustomPainter {
  const _ArcProgressPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
  });

  final double progress;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.0;
    final rect = Offset.zero & size;
    final inset = rect.deflate(strokeWidth / 2);
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawArc(inset, 0, math.pi * 2, false, trackPaint);

    final sweep = (progress.clamp(0.0, 1.0)) * (math.pi * 300 / 180);
    if (sweep <= 0.01) return;
    final activePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(inset, -math.pi / 2, sweep, false, activePaint);
  }

  @override
  bool shouldRepaint(covariant _ArcProgressPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.trackColor != trackColor;
}
