import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_appearance.dart';
import 'glass_style.dart';
import 'interface_strings.dart';
import 'mclash_refresh_indicator.dart';
import 'single_page_config.dart';
import 'subscription_usage.dart';
import 'top_notice.dart';

class SinglePageGroupOption {
  const SinglePageGroupOption({
    required this.name,
    required this.label,
  });

  final String name;
  final String label;
}

class SinglePageScreen extends StatefulWidget {
  const SinglePageScreen({
    super.key,
    required this.config,
    this.settings = const SizedBox.shrink(),
    required this.actions,
    required this.activeIndex,
    this.running = false,
    this.status = '',
    this.onToggle,
    required this.onCategory,
    required this.nodeBuilder,
    required this.onRefresh,
    required this.groupLabel,
    this.groupSwitchTooltip = '',
    this.groupOptions = const [],
    this.selectedGroup,
    this.onSelectGroup,
    this.showGroupDropdown = true,
    this.leadingNodes = const [],
    this.categoryExtraCounts = const {},
    this.exits = const [],
    this.refreshingExits = false,
    this.onRefreshExits,
    this.progress,
    this.routingNotice,
    this.showDrawer = true,
    this.showBottomBar = true,
  });

  final SinglePageConfig config;
  final Widget settings;
  final List<Widget> actions;
  final int activeIndex;
  final bool running;
  final String status;
  final VoidCallback? onToggle;
  final ValueChanged<int> onCategory;
  final Widget Function(SinglePageCategory category, String node) nodeBuilder;
  final Future<void> Function() onRefresh;
  final String groupLabel;
  final String groupSwitchTooltip;
  final List<SinglePageGroupOption> groupOptions;
  final String? selectedGroup;
  final ValueChanged<String>? onSelectGroup;
  final bool showGroupDropdown;
  final List<Widget> leadingNodes;
  final Map<int, int> categoryExtraCounts;
  final List<SinglePageExitInfo> exits;
  final bool refreshingExits;
  final VoidCallback? onRefreshExits;
  final PreferredSizeWidget? progress;
  final String? routingNotice;
  final bool showDrawer;
  final bool showBottomBar;

  @override
  State<SinglePageScreen> createState() => _SinglePageScreenState();
}

class _SinglePageScreenState extends State<SinglePageScreen> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _categoryKeys = <int, GlobalKey>{};
  final _headerKey = GlobalKey();
  double? _floatingHeaderHeight;

  @override
  void initState() {
    super.initState();
    _scheduleHeaderMeasure();
  }

  @override
  void didUpdateWidget(SinglePageScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleHeaderMeasure();
    if (oldWidget.activeIndex == widget.activeIndex) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _categoryKeys[widget.activeIndex]?.currentContext;
      if (!mounted || tab == null) return;
      Scrollable.ensureVisible(tab,
          alignment: .5, duration: const Duration(milliseconds: 180));
    });
  }

  void _scheduleHeaderMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final size = _headerKey.currentContext?.size;
      if (size == null) return;
      if (_floatingHeaderHeight == null ||
          (size.height - _floatingHeaderHeight!).abs() > 0.5) {
        setState(() => _floatingHeaderHeight = size.height);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final translucent =
        AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    final config = widget.config;
    final category = config.categories[widget.activeIndex];
    final appBarInset = translucent
        ? MediaQuery.paddingOf(context).top +
            kToolbarHeight +
            (widget.progress?.preferredSize.height ?? 0)
        : 0.0;
    final headerHeight =
        _floatingHeaderHeight ?? (category.subscription ? 174.0 : 62.0);
    final totalTopInset = appBarInset + headerHeight;
    final hasItems =
        widget.leadingNodes.isNotEmpty || category.nodes.isNotEmpty;

    final drawerContent = SafeArea(
      child: ListView(
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png',
                    width: 38,
                    height: 38,
                    gaplessPlayback: true,
                    filterQuality: FilterQuality.medium,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: config.profilePicker ??
                      Text(
                        'Mclash',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface,
                        ),
                      ),
                ),
              ],
            ),
          ),
          if (config.management.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PulseSectionLabel('配置管理'),
                  PulseSettingsGroup(children: config.management),
                ],
              ),
            ),
          widget.settings,
        ],
      ),
    );

    final floatingHeader = Padding(
      key: _headerKey,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CategoryPillBar(
            categories: config.categories,
            activeIndex: category.index,
            categoryKeys: _categoryKeys,
            extraCounts: widget.categoryExtraCounts,
            glass: translucent,
            onCategory: widget.onCategory,
          ),
          if (category.subscription) ...[
            const SizedBox(height: 8),
            _SubscriptionSummary(category: category, glass: translucent),
          ],
        ],
      ),
    );

    return Scaffold(
      key: _scaffoldKey,
      extendBody: true,
      extendBodyBehindAppBar: translucent,
      appBar: AppBar(
        backgroundColor: translucent ? Colors.transparent : colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: pulseSystemOverlayStyle(theme.brightness),
        titleSpacing: 4,
        flexibleSpace: translucent
            ? ClipRect(
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface.withValues(alpha: dark ? .72 : .68),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              )
            : null,
        title: widget.onSelectGroup != null &&
                widget.groupOptions.length == 2 &&
                !widget.showGroupDropdown
            ? Tooltip(
                message: context.tr(widget.groupSwitchTooltip.isEmpty
                    ? '切换代理组'
                    : widget.groupSwitchTooltip),
                child: InkWell(
                  key: const ValueKey('single-page-group-switch'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    final next = widget.groupOptions.firstWhere(
                      (option) => option.name != widget.selectedGroup,
                      orElse: () => widget.groupOptions.first,
                    );
                    widget.onSelectGroup!(next.name);
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      widget.groupLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 20,
                        letterSpacing: -.2,
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              )
            : widget.onSelectGroup != null && widget.groupOptions.length > 1
                ? PopupMenuButton<String>(
                    key: const ValueKey('single-page-group-switch'),
                    popUpAnimationStyle: AnimationStyle.noAnimation,
                    elevation: 0,
                    shadowColor: Colors.transparent,
                    position: PopupMenuPosition.under,
                    offset: const Offset(0, 6),
                    borderRadius: BorderRadius.circular(12),
                    tooltip: context.tr(widget.groupSwitchTooltip.isEmpty
                        ? '切换代理组'
                        : widget.groupSwitchTooltip),
                    onSelected: widget.onSelectGroup,
                    itemBuilder: (context) => [
                      for (final option in widget.groupOptions)
                        PopupMenuItem<String>(
                          value: option.name,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  option.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ),
                              if (option.name == widget.selectedGroup) ...[
                                const SizedBox(width: 10),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: colors.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              widget.groupLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontSize: 20,
                                letterSpacing: -.2,
                                color: colors.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  )
                : widget.groupSwitchTooltip.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 4),
                        child: Text(
                          widget.groupLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 20,
                            letterSpacing: -.2,
                            color: colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    : Tooltip(
                        message: context.tr(widget.groupSwitchTooltip),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 4),
                          child: Text(
                            widget.groupLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 20,
                              letterSpacing: -.2,
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
        actions: [config.addButton, ...widget.actions],
        bottom: widget.progress,
      ),
      drawer: !widget.showDrawer
          ? null
          : Drawer(
              backgroundColor:
                  translucent ? Colors.transparent : colors.surface,
              surfaceTintColor: Colors.transparent,
              elevation: translucent ? 0 : null,
              shape: const RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.horizontal(right: Radius.circular(24)),
              ),
              child: translucent
                  ? ClipRRect(
                      borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(24)),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerLow
                                .withValues(alpha: dark ? .78 : .76),
                            border: Border(
                              right: BorderSide(
                                color: colors.outlineVariant
                                    .withValues(alpha: dark ? .75 : .85),
                              ),
                            ),
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: drawerContent,
                          ),
                        ),
                      ),
                    )
                  : drawerContent,
            ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    if (velocity.abs() < 180) return;
                    final forward = (velocity < 0) ==
                        (Directionality.of(context) == TextDirection.ltr);
                    final next = category.index + (forward ? 1 : -1);
                    if (next < 0) {
                      if (widget.showDrawer) {
                        _scaffoldKey.currentState?.openDrawer();
                      }
                    } else if (next < config.categories.length) {
                      widget.onCategory(next);
                    }
                  },
                  child: MclashRefreshIndicator(
                    edgeOffset: totalTopInset,
                    onRefresh: widget.onRefresh,
                    child: CustomScrollView(
                      key: PageStorageKey(
                          'single-page-nodes-${config.profileId}-${widget.groupLabel}-${category.index}'),
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            totalTopInset + 4,
                            16,
                            widget.routingNotice == null ? 0 : 4,
                          ),
                          sliver: SliverList.list(children: [
                            if (widget.routingNotice case final notice?)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 6),
                                child: UiText(notice,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    )),
                              ),
                          ]),
                        ),
                        if (!hasItems)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Center(
                              child: config.loading
                                  ? const CircularProgressIndicator()
                                  : UiText(
                                      config.profileId == null
                                          ? '尚未添加配置'
                                          : '暂无节点',
                                      style: TextStyle(
                                          color: colors.onSurfaceVariant),
                                    ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              0,
                              16,
                              (widget.showBottomBar ? 108 : 20) +
                                  MediaQuery.paddingOf(context).bottom,
                            ),
                            sliver: SliverList.builder(
                              itemCount: widget.leadingNodes.length +
                                  category.nodes.length,
                              itemBuilder: (context, index) {
                                if (index < widget.leadingNodes.length) {
                                  return widget.leadingNodes[index];
                                }
                                final nodeIndex =
                                    index - widget.leadingNodes.length;
                                return widget.nodeBuilder(
                                  category,
                                  category.nodes[nodeIndex],
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: appBarInset,
                left: 0,
                right: 0,
                child: floatingHeader,
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: !widget.showBottomBar
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 688),
                  child: GlassSurface(
                    navigation: true,
                    blur: translucent,
                    radius: 28,
                    showShadow: true,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 62),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: InkWell(
                                key: const ValueKey('single-page-bottom-bar'),
                                borderRadius: const BorderRadius.horizontal(
                                    left: Radius.circular(28)),
                                onTap: widget.running
                                    ? widget.onRefreshExits
                                    : widget.onToggle,
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(18, 10, 8, 10),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: _BottomBarStatus(
                                      running: widget.running,
                                      status: widget.status,
                                      exits: widget.exits,
                                      refreshingExits: widget.refreshingExits,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            _MclashBottomToggle(
                              running: widget.running,
                              onToggle: widget.onToggle,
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
}

class _BottomBarStatus extends StatelessWidget {
  const _BottomBarStatus({
    required this.running,
    required this.status,
    required this.exits,
    required this.refreshingExits,
  });

  final bool running;
  final String status;
  final List<SinglePageExitInfo> exits;
  final bool refreshingExits;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final caption = theme.textTheme.bodySmall;
    if (!running || (exits.isEmpty && !refreshingExits)) {
      return UiText(
        status,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyMedium,
      );
    }
    if (exits.isEmpty && refreshingExits) {
      return Row(
        children: [
          SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: UiText(
              '检测中...',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        if (refreshingExits) ...[
          SizedBox.square(
            dimension: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colors.primary,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final exit in exits)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: Row(
                    children: [
                      if (exit.flag.isNotEmpty) ...[
                        Text(
                          exit.flag,
                          style: caption?.copyWith(
                            fontFamily: 'CountryFlags',
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          exit.localizedLocation(context),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: caption?.copyWith(color: colors.onSurface),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${exit.latencyMs} ms',
                        style: caption?.copyWith(
                          color: exit.latencyColor ?? colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MclashBottomToggle extends StatelessWidget {
  const _MclashBottomToggle({
    required this.running,
    required this.onToggle,
  });

  final bool running;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final busy = onToggle == null;
    final label = context.tr(running ? '停止' : '启动');
    return Semantics(
      key: const ValueKey('single-page-service-toggle'),
      button: true,
      toggled: running,
      enabled: !busy,
      label: label,
      child: Tooltip(
        message: label,
        child: SizedBox(
          width: 92,
          child: InkWell(
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(28)),
            onTap: onToggle,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                if (busy)
                  Center(
                    child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: colors.primary,
                      ),
                    ),
                  )
                else
                  Positioned(
                    right: -20,
                    bottom: -23,
                    child: IgnorePointer(
                      child: Icon(
                        running
                            ? Icons.check_circle_outline_rounded
                            : Icons.remove_circle_outline_rounded,
                        size: 82,
                        color: running
                            ? colors.primary
                            : colors.onSurfaceVariant
                                .withValues(alpha: dark ? .32 : .24),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryPillBar extends StatelessWidget {
  const _CategoryPillBar({
    required this.categories,
    required this.activeIndex,
    required this.categoryKeys,
    required this.extraCounts,
    required this.glass,
    required this.onCategory,
  });

  final List<SinglePageCategory> categories;
  final int activeIndex;
  final Map<int, GlobalKey> categoryKeys;
  final Map<int, int> extraCounts;
  final bool glass;
  final ValueChanged<int> onCategory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return GlassSurface(
      navigation: true,
      blur: glass,
      radius: 26,
      showShadow: true,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(
          builder: (context, constraints) => ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              scrollbars: false,
              dragDevices: {
                ui.PointerDeviceKind.touch,
                ui.PointerDeviceKind.mouse,
                ui.PointerDeviceKind.trackpad,
              },
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final item in categories)
                      _CategorySegment(
                        key:
                            categoryKeys.putIfAbsent(item.index, GlobalKey.new),
                        item: item,
                        count:
                            item.nodes.length + (extraCounts[item.index] ?? 0),
                        selected: item.index == activeIndex,
                        dark: dark,
                        colors: colors,
                        theme: theme,
                        onTap: () => onCategory(item.index),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategorySegment extends StatelessWidget {
  const _CategorySegment({
    super.key,
    required this.item,
    required this.count,
    required this.selected,
    required this.dark,
    required this.colors,
    required this.theme,
    required this.onTap,
  });

  final SinglePageCategory item;
  final int count;
  final bool selected;
  final bool dark;
  final ColorScheme colors;
  final ThemeData theme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activePillColor = selected
        ? (dark
            ? Colors.white.withValues(alpha: .14)
            : Colors.black.withValues(alpha: .08))
        : Colors.transparent;
    final labelColor = selected ? colors.onSurface : colors.onSurfaceVariant;
    final badgeFill = selected
        ? colors.onSurface.withValues(alpha: dark ? .88 : .82)
        : colors.onSurfaceVariant.withValues(alpha: dark ? .28 : .16);
    final badgeTextColor =
        selected ? colors.surface : (dark ? colors.surface : colors.onSurface);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('single-page-category-${item.index}'),
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            decoration: BoxDecoration(
              color: activePillColor,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 13.5,
                      height: 1.3,
                      color: labelColor,
                      fontWeight:
                          selected ? FontWeight.w500 : FontWeight.normal,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: badgeFill,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: badgeTextColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubscriptionSummary extends StatelessWidget {
  const _SubscriptionSummary({required this.category, required this.glass});

  final SinglePageCategory category;
  final bool glass;

  Uri? get _websiteTarget {
    if (category.website case final website?) return website;
    final raw = category.subscriptionUrl;
    if (raw == null || raw.isEmpty) return null;
    try {
      final origin = Uri.parse(raw).origin;
      return Uri.parse(origin);
    } on FormatException {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<void> _openWebsite(BuildContext context, Uri website) async {
    final opened =
        await launchUrl(website, mode: LaunchMode.externalApplication)
            .onError((_, __) => false);
    if (!opened && context.mounted) showErrorNotice(context, '无法打开机场官网');
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final usage = category.usage;
    final fraction = subscriptionRemainingFraction(usage);
    final websiteTarget = _websiteTarget;
    return GlassSurface(
      navigation: true,
      blur: glass,
      radius: 18,
      showShadow: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: category.onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 7, 8, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context)
                          .copyWith(scrollbars: false),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Text(
                          category.label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: MediaQuery.sizeOf(context).width < 380
                                ? 13
                                : 14,
                            height: 1.25,
                            fontWeight: FontWeight.normal,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 34,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: context.tr('更新机场'),
                      color: colors.onSurfaceVariant,
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                      onPressed: category.onUpdate,
                    ),
                  ),
                  SizedBox(
                    width: 34,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: context
                          .tr(category.website == null ? '打开订阅域名' : '打开机场官网'),
                      color: colors.onSurfaceVariant,
                      icon: const Icon(Icons.link_rounded, size: 19),
                      onPressed: websiteTarget == null
                          ? null
                          : () => _openWebsite(context, websiteTarget),
                    ),
                  ),
                  SizedBox(
                    width: 34,
                    height: 30,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      tooltip: context.tr('删除机场'),
                      color: colors.onSurfaceVariant,
                      icon: const Icon(Icons.delete_outline, size: 19),
                      onPressed: category.onDelete,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              ScrollConfiguration(
                behavior:
                    ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Text(
                    '${category.index}. ${context.tr(subscriptionUsageSummary(usage)).replaceAll('\n', ' · ')}',
                    maxLines: 1,
                    softWrap: false,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(height: 1.25),
                  ),
                ),
              ),
              if (fraction != null) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 4,
                    color: colors.primary,
                    backgroundColor: colors.outlineVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
