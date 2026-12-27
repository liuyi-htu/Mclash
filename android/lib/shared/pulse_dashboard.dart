import 'interface_strings.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'app_appearance.dart';
import 'pulse_icons.dart';
import 'glass_bottom_bar.dart';
export 'glass_bottom_bar.dart';
import 'glass_style.dart';
import 'mclash_refresh_indicator.dart';

const _navigationRailMinWidth = 720.0;

class _PulseRailScope extends InheritedWidget {
  const _PulseRailScope({required this.hasRail, required super.child});

  final bool hasRail;

  @override
  bool updateShouldNotify(_PulseRailScope oldWidget) =>
      hasRail != oldWidget.hasRail;
}

PreferredSizeWidget pulseAppBar(BuildContext context,
    {String badge = '',
    String title = 'Mclash',
    List<Widget> actions = const [],
    PreferredSizeWidget? bottom,
    bool? hideTitle,
    double collapse = 0}) {
  final colors = Theme.of(context).colorScheme;
  final standard = InterfaceTheme.isStandard(context);
  final titleStyle = standard
      ? Theme.of(context).textTheme.titleLarge?.copyWith(
            color: colors.onSurface,
          )
      : TextStyle(
          fontFamily: Theme.of(context).textTheme.titleMedium?.fontFamily,
          fontSize: 23,
          height: 1.45,
          fontWeight: FontWeight.lerp(FontWeight.w600, FontWeight.w700, .5),
          letterSpacing: -.5,
          color: colors.onSurface,
        );
  final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
  final compact = hideTitle ?? landscape;
  final showTitle = !compact || (landscape && title == '代理面板');
  final titleSize = titleStyle?.fontSize ?? 22.0;
  final showBadge = title == 'Mclash' && badge.isNotEmpty && !landscape;
  final hasHeader = showTitle || showBadge || actions.isNotEmpty;
  final textHeight = MediaQuery.textScalerOf(context).scale(titleSize) *
      (titleStyle?.height ?? 1.45);
  final compactHeight = actions.isNotEmpty
      ? 48.0
      : (MediaQuery.textScalerOf(context).scale(11) * 1.45 + 8)
          .clamp(32.0, double.infinity);
  final titleHeight = compact
      ? (showTitle
          ? textHeight.clamp(compactHeight, double.infinity)
          : compactHeight)
      : textHeight;
  // Nested pages inherit the rail state even after SafeArea reduces their width.
  final hasRail =
      context.dependOnInheritedWidgetOfExactType<_PulseRailScope>()?.hasRail ??
          MediaQuery.sizeOf(context).width >= _navigationRailMinWidth;
  final topPadding = compact
      ? 0.0
      : hasRail
          ? (24 - titleHeight / 2).clamp(0.0, 24.0) * (1 - collapse)
          : 10.0 + 12.0 * (1 - collapse);
  final bottomPadding = compact ? 0.0 : 8.0 + 6.0 * (1 - collapse);
  return PreferredSize(
    preferredSize: Size.fromHeight(
        (hasHeader ? topPadding + titleHeight + bottomPadding : 0) +
            (bottom?.preferredSize.height ?? 0)),
    child: SafeArea(
        bottom: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hasHeader)
            Padding(
                padding: EdgeInsets.fromLTRB(18, topPadding, 18, bottomPadding),
                child: SizedBox(
                    height: titleHeight,
                    child: Row(children: [
                      Expanded(
                          child: Row(children: [
                        if (showTitle)
                          Flexible(
                              child: Text(context.tr(title),
                                  key: const ValueKey('pulse-page-title'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: titleStyle)),
                        if (showBadge) ...[
                          if (showTitle) const SizedBox(width: 9),
                          Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                  color: colors.primaryContainer,
                                  borderRadius: BorderRadius.circular(10)),
                              child: Text(badge,
                                  style: TextStyle(
                                      fontFamily: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.fontFamily,
                                      fontSize: 11,
                                      height: 1.45,
                                      color: colors.primary))),
                        ],
                      ])),
                      if (actions.isNotEmpty)
                        Theme(
                            data: Theme.of(context).copyWith(
                                iconButtonTheme: IconButtonThemeData(
                                    style: IconButton.styleFrom(
                                        minimumSize: const Size(40, 32),
                                        padding: EdgeInsets.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap))),
                            child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: actions)),
                    ]))),
          if (bottom != null) bottom,
        ])),
  );
}

class _PulseHeaderInset extends InheritedWidget {
  const _PulseHeaderInset({
    required this.topInset,
    this.collapseRange = 0.0,
    required super.child,
  });

  final double topInset;
  final double collapseRange;

  @override
  bool updateShouldNotify(_PulseHeaderInset oldWidget) =>
      topInset != oldWidget.topInset ||
      collapseRange != oldWidget.collapseRange;
}

class PulseScrollingPage extends StatefulWidget {
  const PulseScrollingPage({
    super.key,
    required this.title,
    required this.child,
    this.actions = const [],
    this.bottom,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;

  static double topInsetOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_PulseHeaderInset>()
          ?.topInset ??
      0.0;

  static double collapseRangeOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_PulseHeaderInset>()
          ?.collapseRange ??
      0.0;

  @override
  State<PulseScrollingPage> createState() => _PulseScrollingPageState();
}

class PulseCollapseSlack extends StatelessWidget {
  const PulseCollapseSlack({super.key});

  @override
  Widget build(BuildContext context) {
    final collapseRange = PulseScrollingPage.collapseRangeOf(context);
    if (collapseRange <= 0) return const SliverToBoxAdapter();
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final shortage = (constraints.viewportMainAxisExtent +
                collapseRange -
                constraints.precedingScrollExtent)
            .clamp(0.0, double.infinity);
        return SliverToBoxAdapter(child: SizedBox(height: shortage));
      },
    );
  }
}

class _PulseScrollingPageState extends State<PulseScrollingPage> {
  double _scrollOffset = 0;
  int _scrollRevision = 0;

  Widget _observeScroll(
      {required double range,
      required double topInset,
      required Widget child}) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) {
        if (notification.metrics.axis == Axis.vertical &&
            notification.depth == 0) {
          final next = notification.metrics.pixels.clamp(0.0, range);
          if ((next - _scrollOffset).abs() > .5) {
            final revision = _scrollRevision;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || revision != _scrollRevision) return;
              if ((next - _scrollOffset).abs() > .5) {
                setState(() => _scrollOffset = next);
              }
            });
          }
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis == Axis.vertical &&
              notification.depth == 0) {
            _scrollRevision++;
            final next = notification.metrics.pixels.clamp(0.0, range);
            if ((next - _scrollOffset).abs() > .5) {
              setState(() => _scrollOffset = next);
            }
          }
          return false;
        },
        child: _PulseHeaderInset(
          topInset: topInset,
          collapseRange: range,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final standard = InterfaceTheme.isStandard(context);
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final hasRail = context
            .dependOnInheritedWidgetOfExactType<_PulseRailScope>()
            ?.hasRail ??
        MediaQuery.sizeOf(context).width >= _navigationRailMinWidth;
    if (landscape || hasRail) {
      return Scaffold(
        appBar: pulseAppBar(context,
            title: widget.title,
            actions: widget.actions,
            bottom: widget.bottom),
        body: widget.child,
      );
    }

    final systemTop = MediaQuery.paddingOf(context).top;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final surface = theme.scaffoldBackgroundColor;
    final translucent = !standard &&
        (AppearanceScope.maybeOf(context)?.translucentBars ?? false);

    if (!standard) {
      final bottomHeight = widget.bottom?.preferredSize.height ?? 0.0;
      const toolbarHeight = 52.0;
      final largeTitleBand =
          MediaQuery.textScalerOf(context).scale(28) * 1.3 + 12.0;
      final collapse = (_scrollOffset / largeTitleBand).clamp(0.0, 1.0);
      final expandedHeight = toolbarHeight + largeTitleBand + bottomHeight;
      final topInset = expandedHeight + systemTop;

      final headerContent = _MclashCollapsingHeader(
        title: widget.title,
        actions: widget.actions,
        bottom: widget.bottom,
        toolbarHeight: toolbarHeight,
        largeTitleBand: largeTitleBand,
        collapse: collapse,
      );
      final bgColor = translucent
          ? surface.withValues(alpha: (dark ? .44 : .28) * collapse)
          : Color.lerp(surface, theme.colorScheme.surfaceContainer, collapse)!;
      final headerBar = DecoratedBox(
        key: const ValueKey('pulse-scrolling-header'),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border(
            bottom: BorderSide(
              color: theme.colorScheme.outlineVariant
                  .withValues(alpha: .45 * collapse),
            ),
          ),
        ),
        child: SafeArea(bottom: false, child: headerContent),
      );

      return Stack(
        children: [
          _observeScroll(
            range: largeTitleBand,
            topInset: topInset,
            child: widget.child,
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: translucent && collapse > 0
                ? ClipRect(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(
                          sigmaX: 5 * collapse, sigmaY: 5 * collapse),
                      child: headerBar,
                    ),
                  )
                : headerBar,
          ),
        ],
      );
    }

    PreferredSizeWidget header(double collapse) => pulseAppBar(context,
        title: widget.title,
        actions: widget.actions,
        bottom: widget.bottom,
        collapse: collapse);
    final expanded = header(0);
    final height = expanded.preferredSize.height;
    final collapsedHeight = header(1).preferredSize.height;
    if (height == collapsedHeight) {
      return Scaffold(appBar: expanded, body: widget.child);
    }

    final range = height - collapsedHeight;
    final collapse = (_scrollOffset / range).clamp(0.0, 1.0);
    final topInset = height + systemTop;
    final headerBar = DecoratedBox(
      key: const ValueKey('pulse-scrolling-header'),
      decoration: BoxDecoration(
        color:
            Color.lerp(surface, theme.colorScheme.surfaceContainer, collapse)!,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant
                .withValues(alpha: collapse > 0 ? .45 : 0),
          ),
        ),
      ),
      child: header(collapse),
    );

    return Stack(
      children: [
        _observeScroll(
          range: range,
          topInset: topInset,
          child: widget.child,
        ),
        Positioned(top: 0, left: 0, right: 0, child: headerBar),
      ],
    );
  }
}

class _MclashCollapsingHeader extends StatelessWidget {
  const _MclashCollapsingHeader({
    required this.title,
    required this.actions,
    required this.bottom,
    required this.toolbarHeight,
    required this.largeTitleBand,
    required this.collapse,
  });

  final String title;
  final List<Widget> actions;
  final PreferredSizeWidget? bottom;
  final double toolbarHeight;
  final double largeTitleBand;
  final double collapse;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final bodyHeight = toolbarHeight + largeTitleBand * (1 - collapse);
    final fontSize = ui.lerpDouble(28, 18, collapse)!;
    final letterSpacing = ui.lerpDouble(-.6, -.2, collapse)!;
    final titleTop = ui.lerpDouble(toolbarHeight, 0, collapse)!;
    final titleHeight =
        ui.lerpDouble(largeTitleBand - 12.0, toolbarHeight, collapse)!;
    final horizontalCollapsed =
        actions.isEmpty ? 18.0 : (actions.length > 1 ? 104.0 : 56.0);
    final titleHorizontal = ui.lerpDouble(18.0, horizontalCollapsed, collapse)!;
    final titleAlignment =
        Alignment.lerp(Alignment.centerLeft, Alignment.center, collapse)!;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: bodyHeight,
          width: double.infinity,
          child: Stack(
            children: [
              Positioned(
                top: titleTop,
                left: titleHorizontal,
                right: titleHorizontal,
                height: titleHeight,
                child: Align(
                  alignment: titleAlignment,
                  child: Text(
                    context.tr(title),
                    key: const ValueKey('pulse-page-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily:
                          Theme.of(context).textTheme.titleMedium?.fontFamily,
                      fontSize: fontSize,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      letterSpacing: letterSpacing,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ),
              if (actions.isNotEmpty)
                Positioned(
                  top: 0,
                  right: 12,
                  height: toolbarHeight,
                  child: Theme(
                    data: Theme.of(context).copyWith(
                      iconButtonTheme: IconButtonThemeData(
                        style: IconButton.styleFrom(
                          minimumSize: const Size(40, 32),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (bottom != null) bottom!,
      ],
    );
  }
}

class PulseDashboard extends StatelessWidget {
  const PulseDashboard(
      {super.key,
      required this.running,
      required this.busy,
      required this.status,
      this.version,
      this.detail,
      this.downloadTotal,
      this.uploadTotal,
      this.showCoreResources = false,
      this.coreMemory,
      this.coreCpu,
      this.coreCpuPercent,
      required this.download,
      required this.upload,
      required this.mode,
      required this.changingMode,
      required this.onToggle,
      required this.onMode,
      required this.onRefresh});
  final bool running, busy, changingMode, showCoreResources;
  final String status, download, upload;
  final String? version, mode, detail, downloadTotal, uploadTotal;
  final String? coreMemory, coreCpu;
  final double? coreCpuPercent;
  final VoidCallback onToggle;
  final ValueChanged<String> onMode;
  final Future<void> Function() onRefresh;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final standard = InterfaceTheme.isStandard(context);
    final glass = AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    final toggle = busy ? null : onToggle;
    final actionLabel = busy
        ? '处理中'
        : running
            ? '停止服务'
            : '启动服务';
    final radius = BorderRadius.circular(standard ? 12 : 20);
    final progress = SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
    );
    final topInset = PulseScrollingPage.topInsetOf(context);
    final horizontalPadding =
        MediaQuery.sizeOf(context).width < 380 ? 12.0 : 16.0;

    Widget buildStatusCard() {
      if (standard) {
        final statusLabel = switch (status) {
          '运行中' => '服务运行中',
          '未启动' => '服务已停止',
          _ => status,
        };
        return Container(
          key: const ValueKey('service-status-card'),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            boxShadow: const [],
            borderRadius: radius,
          ),
          child: Row(children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  UiText(statusLabel,
                      style: TextStyle(
                          fontSize: 19,
                          height: 1.45,
                          fontWeight: FontWeight.w600,
                          color: colors.primary)),
                  UiText(detail ?? 'Mihomo',
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Semantics(
              key: const ValueKey('service-toggle'),
              toggled: running,
              child: IconButton.filledTonal(
                onPressed: toggle,
                tooltip: actionLabel,
                constraints:
                    const BoxConstraints.tightFor(width: 48, height: 48),
                padding: EdgeInsets.zero,
                icon: busy ? progress : const Icon(Icons.power_settings_new),
              ),
            ),
          ]),
        );
      }

      final isWorking = running && !busy;
      final statusTitle = busy
          ? status
          : running
              ? '工作中'
              : '未启动';
      final cardFill =
          glass ? pulseGlassFill(context) : colors.surfaceContainerLow;
      final borderColor = colors.outlineVariant
          .withValues(alpha: glass ? (dark ? .7 : .85) : 1);

      return Semantics(
        key: const ValueKey('service-toggle'),
        toggled: running,
        button: true,
        enabled: !busy,
        label: context.tr(actionLabel),
        child: Tooltip(
          message: context.tr(actionLabel),
          child: Container(
            key: const ValueKey('service-status-card'),
            decoration: BoxDecoration(
              color: cardFill,
              border: busy ? null : Border.all(color: borderColor),
              boxShadow: const [],
              borderRadius: radius,
            ),
            clipBehavior: Clip.antiAlias,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: radius,
                onTap: toggle,
                child: Stack(
                  children: [
                    if (!busy)
                      Positioned(
                        right: -24,
                        bottom: -27,
                        child: IgnorePointer(
                          child: Icon(
                            isWorking
                                ? Icons.check_circle_outline_rounded
                                : Icons.remove_circle_outline_rounded,
                            size: 96,
                            color: isWorking
                                ? colors.primary
                                : colors.onSurfaceVariant
                                    .withValues(alpha: dark ? .30 : .22),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                UiText(
                                  statusTitle,
                                  style: TextStyle(
                                    fontSize: 18.5,
                                    height: 1.25,
                                    fontWeight: FontWeight.w600,
                                    color: isWorking
                                        ? colors.primary
                                        : colors.onSurface,
                                  ),
                                ),
                                if (version != null && version!.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  UiText(
                                    '版本：$version',
                                    style: TextStyle(
                                      fontSize: 12,
                                      height: 1.35,
                                      color: colors.onSurfaceVariant,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                                const SizedBox(height: 6),
                                UiText(
                                  detail ?? 'VPN',
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.3,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          if (busy) ...[
                            const SizedBox(width: 12),
                            Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: SizedBox.square(
                                dimension: 28,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.6,
                                  color: colors.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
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

    return MclashRefreshIndicator(
        edgeOffset: topInset,
        onRefresh: onRefresh,
        child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    topInset,
                    horizontalPadding,
                    18 + MediaQuery.paddingOf(context).bottom),
                sliver: SliverList.list(children: [
                  buildStatusCard(),
                  const SizedBox(height: 14),
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: UiText('运行模式',
                          style: Theme.of(context).textTheme.bodySmall)),
                  const SizedBox(height: 8),
                  PulseModeControl(
                      mode: mode,
                      onChanged:
                          running && !busy && !changingMode ? onMode : null),
                  const SizedBox(height: 12),
                  if (showCoreResources)
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _CompactSpeedCard(
                              upload: upload,
                              download: download,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _CoreResourceCard(
                              memory: coreMemory ?? '--',
                              cpu: coreCpu ?? '--',
                              cpuPercent: coreCpuPercent,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              child: _SpeedCard(
                                  label: '下载速度',
                                  value: download,
                                  total: downloadTotal == null
                                      ? null
                                      : '本次 $downloadTotal')),
                          const SizedBox(width: 10),
                          Expanded(
                              child: _SpeedCard(
                                  label: '上传速度',
                                  value: upload,
                                  total: uploadTotal == null
                                      ? null
                                      : '本次 $uploadTotal')),
                        ]),
                  const SizedBox(height: 12),
                ]),
              ),
              const PulseCollapseSlack(),
            ]));
  }
}

class PulseModeControl extends StatefulWidget {
  const PulseModeControl({super.key, required this.mode, this.onChanged});
  final String? mode;
  final ValueChanged<String>? onChanged;

  @override
  State<PulseModeControl> createState() => _PulseModeControlState();
}

class _PulseModeControlState extends State<PulseModeControl> {
  static const _modes = ['rule', 'global', 'direct'];
  static const _labels = ['规则', '全局', '直连'];
  double? _dragPosition;
  bool _pointerCancelled = false;

  void _move(double x, double cellWidth) {
    if (widget.onChanged == null || cellWidth <= 0) return;
    setState(() => _dragPosition = (x / cellWidth - .5).clamp(0.0, 2.0));
  }

  void _commit() {
    final next = _pointerCancelled ? null : _dragPosition?.round();
    setState(() => _dragPosition = null);
    if (next != null &&
        widget.onChanged != null &&
        _modes[next] != widget.mode) {
      widget.onChanged!(_modes[next]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final glass = AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    final enabled = widget.onChanged != null;

    if (InterfaceTheme.isStandard(context)) {
      return SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'rule', label: UiText('规则')),
          ButtonSegment(value: 'global', label: UiText('全局')),
          ButtonSegment(value: 'direct', label: UiText('直连')),
        ],
        selected: widget.mode == null ? const <String>{} : {widget.mode!},
        emptySelectionAllowed: true,
        expandedInsets: EdgeInsets.zero,
        onSelectionChanged: widget.onChanged == null
            ? null
            : (values) {
                if (values.isNotEmpty) widget.onChanged!(values.first);
              },
      );
    }

    final activeIndex = _modes.indexOf(widget.mode ?? '');
    final radius = BorderRadius.circular(11);
    final duration =
        _dragPosition != null || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220);

    return Material(
      color: glass ? pulseGlassFill(context) : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: colors.outlineVariant
              .withValues(alpha: glass ? (dark ? .7 : .85) : 1),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(builder: (context, constraints) {
          const gap = 4.0;
          final cellWidth = (constraints.maxWidth - gap * 2) / 3;
          final slotStep = cellWidth + gap;
          final position = _dragPosition ??
              (activeIndex >= 0 ? activeIndex.toDouble() : null);
          final highlightedIndex = position?.round() ?? -1;

          Widget optionRow() => Row(children: [
                for (var i = 0; i < _modes.length; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  Expanded(
                    child: Semantics(
                      selected: highlightedIndex == i,
                      button: true,
                      enabled: enabled,
                      child: Opacity(
                        opacity: enabled ? 1 : .4,
                        child: Material(
                          key: ValueKey('mode-option-${_modes[i]}'),
                          elevation: 0,
                          color: !glass && activeIndex == i
                              ? pulseGlassFill(context)
                              : Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: radius,
                          ),
                          child: InkWell(
                            borderRadius: radius,
                            onTap: enabled
                                ? () => widget.onChanged!(_modes[i])
                                : null,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Center(
                                child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 4),
                                  child: UiText(
                                    _labels[i],
                                    style: TextStyle(
                                      fontSize: 13,
                                      height: 1.45,
                                      fontWeight: highlightedIndex == i
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: highlightedIndex == i
                                          ? colors.primary
                                          : colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ]);

          if (!glass) return optionRow();

          return Listener(
            onPointerDown: (_) => _pointerCancelled = false,
            onPointerCancel: (_) {
              _pointerCancelled = true;
              if (_dragPosition != null) setState(() => _dragPosition = null);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart:
                  enabled ? (d) => _move(d.localPosition.dx, slotStep) : null,
              onHorizontalDragUpdate:
                  enabled ? (d) => _move(d.localPosition.dx, slotStep) : null,
              onHorizontalDragEnd: enabled ? (_) => _commit() : null,
              onHorizontalDragCancel: enabled && _dragPosition != null
                  ? () => setState(() => _dragPosition = null)
                  : null,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (position != null)
                    AnimatedPositioned(
                      key: const ValueKey('mode-glass-indicator'),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      left: position * slotStep,
                      width: cellWidth,
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: enabled ? 1 : .4,
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(
                                begin: 0, end: _dragPosition != null ? 1 : 0),
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 160),
                            curve: Curves.easeOutCubic,
                            builder: (_, progress, __) => Transform.scale(
                              scaleX: 1 + .08 * progress,
                              scaleY: 1 + .18 * progress,
                              child: GlassSurface(
                                lifted: _dragPosition != null,
                                showShadow: progress > 0,
                                selected: true,
                                radius: 11,
                                dragProgress: progress,
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  optionRow(),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _CompactSpeedCard extends StatelessWidget {
  const _CompactSpeedCard({required this.upload, required this.download});
  final String upload, download;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const ValueKey('compact-speed-card'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UiText('网速', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            _CompactMetricRow(label: '上行', value: upload),
            const SizedBox(height: 8),
            _CompactMetricRow(label: '下行', value: download),
          ],
        ),
      ),
    );
  }
}

class _CoreResourceCard extends StatelessWidget {
  const _CoreResourceCard({
    required this.memory,
    required this.cpu,
    this.cpuPercent,
  });
  final String memory, cpu;
  final double? cpuPercent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fraction =
        cpuPercent == null ? null : (cpuPercent! / 100.0).clamp(0.0, 1.0);
    return Card(
      key: const ValueKey('core-resource-card'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            UiText('资源占用', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 10),
            _CompactMetricRow(label: '内存', value: memory),
            const SizedBox(height: 8),
            _CompactMetricRow(label: 'CPU', value: cpu),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: 4,
                width: double.infinity,
                color: colors.primary.withValues(alpha: dark ? .22 : .14),
                alignment: Alignment.centerLeft,
                child: fraction == null
                    ? null
                    : FractionallySizedBox(
                        widthFactor: fraction.clamp(0.03, 1.0),
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactMetricRow extends StatelessWidget {
  const _CompactMetricRow({required this.label, required this.value});
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        UiText(
          label,
          style: TextStyle(
            fontSize: 13,
            height: 1.4,
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              height: 1.4,
              fontWeight: FontWeight.w600,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              color: colors.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _SpeedCard extends StatelessWidget {
  const _SpeedCard({required this.label, required this.value, this.total});
  final String label, value;
  final String? total;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: _Speed(label: label, value: value, total: total),
        ),
      );
}

class _Speed extends StatelessWidget {
  const _Speed({
    required this.label,
    required this.value,
    this.total,
  });
  final String label, value;
  final String? total;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final parts = value.trim().split(RegExp(r'\s+'));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      UiText(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 4),
      Text.rich(
          TextSpan(children: [
            TextSpan(
                text: parts.first,
                style: TextStyle(
                    fontSize: 23,
                    height: 1.45,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.6,
                    color: colors.onSurface)),
            if (parts.length > 1)
              TextSpan(
                  text: ' ${parts.skip(1).join(' ')}',
                  style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: colors.onSurfaceVariant))
          ]),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      if (total != null) ...[
        const SizedBox(height: 4),
        UiText(total!,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis),
      ],
    ]);
  }
}

/// Keeps page headers and content beside the navigation rail.
class PulseNavigation extends StatelessWidget {
  const PulseNavigation(
      {super.key,
      required this.index,
      required this.onSelected,
      this.appBar,
      required this.child});
  final int index;
  final ValueChanged<int> onSelected;
  final PreferredSizeWidget? appBar;
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, constraints) {
        final page = Scaffold(appBar: appBar, body: child);
        if (constraints.maxWidth < _navigationRailMinWidth) {
          return _PulseRailScope(hasRail: false, child: page);
        }
        final rail = SafeArea(
          left: false,
          right: false,
          child: NavigationRail(
              selectedIndex: index,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: onSelected,
              destinations: [
                for (var i = 0; i < PulseBottomBar.labels.length; i++)
                  NavigationRailDestination(
                      icon: PulseIcon(PulseBottomBar.icons[i]),
                      label: UiText(PulseBottomBar.labels[i]))
              ]),
        );
        final railGlass = !InterfaceTheme.isStandard(context) &&
            (AppearanceScope.maybeOf(context)?.translucentBars ?? false);
        return _PulseRailScope(
          hasRail: true,
          child: SafeArea(
            top: false,
            bottom: false,
            child: Row(children: [
              railGlass
                  ? ClipRect(
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                        child: rail,
                      ),
                    )
                  : rail,
              const VerticalDivider(width: 1),
              Expanded(child: page)
            ]),
          ),
        );
      });
}
