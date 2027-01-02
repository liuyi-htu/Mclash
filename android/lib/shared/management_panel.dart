import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'app_appearance.dart';
import 'browser_loading_overlay.dart';
import 'glass_style.dart';
import 'interface_strings.dart';

class ManagementPillItem {
  const ManagementPillItem({
    required this.label,
    this.count,
    this.highlighted = false,
  });

  final String label;
  final int? count;
  final bool highlighted;
}

class ManagementPanelShell extends StatefulWidget {
  const ManagementPanelShell({
    super.key,
    required this.title,
    this.actions = const [],
    this.pills = const [],
    this.activeIndex = 0,
    this.onSelect,
    this.loading = false,
    this.error,
    required this.bodyBuilder,
  });

  final String title;
  final List<Widget> actions;
  final List<ManagementPillItem> pills;
  final int activeIndex;
  final ValueChanged<int>? onSelect;
  final bool loading;
  final String? error;
  final Widget Function(
    BuildContext context,
    double topInset,
    double bottomInset,
  ) bodyBuilder;

  @override
  State<ManagementPanelShell> createState() => _ManagementPanelShellState();
}

class _ManagementPanelShellState extends State<ManagementPanelShell> {
  final _pillKeys = <int, GlobalKey>{};
  final _headerKey = GlobalKey();
  double? _floatingHeaderHeight;

  @override
  void initState() {
    super.initState();
    _scheduleHeaderMeasure();
  }

  @override
  void didUpdateWidget(ManagementPanelShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleHeaderMeasure();
    if (oldWidget.activeIndex == widget.activeIndex) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _pillKeys[widget.activeIndex]?.currentContext;
      if (!mounted || tab == null) return;
      Scrollable.ensureVisible(
        tab,
        alignment: .5,
        duration: const Duration(milliseconds: 180),
      );
    });
  }

  void _scheduleHeaderMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.pills.isEmpty && widget.error == null) {
        if (_floatingHeaderHeight != 0) {
          setState(() => _floatingHeaderHeight = 0);
        }
        return;
      }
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
    final appBarInset =
        translucent ? MediaQuery.paddingOf(context).top + kToolbarHeight : 0.0;
    final hasHeader = widget.pills.isNotEmpty || widget.error != null;
    final fallbackHeader = widget.pills.isNotEmpty ? 62.0 : 0.0;
    final headerHeight =
        hasHeader ? (_floatingHeaderHeight ?? fallbackHeader) : 0.0;
    final totalTopInset = appBarInset + headerHeight;
    final bottomInset = 20.0 + MediaQuery.paddingOf(context).bottom;
    final safeIndex = widget.pills.isEmpty
        ? 0
        : widget.activeIndex.clamp(0, widget.pills.length - 1);

    final floatingHeader = !hasHeader
        ? null
        : Padding(
            key: _headerKey,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.pills.isNotEmpty)
                  _ManagementPillBar(
                    pills: widget.pills,
                    activeIndex: safeIndex,
                    pillKeys: _pillKeys,
                    glass: translucent,
                    onSelect: widget.onSelect,
                  ),
                if (widget.error case final error?) ...[
                  if (widget.pills.isNotEmpty) const SizedBox(height: 8),
                  GlassSurface(
                    proxy: true,
                    glassFill: translucent,
                    radius: 14,
                    showShadow: false,
                    borderSide: BorderSide(
                      color: colors.error.withValues(alpha: .45),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: UiText(
                        error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.error,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );

    return Scaffold(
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
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Text(
            context.tr(widget.title),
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
        actions: widget.actions,
      ),
      body: BrowserLoadingOverlay(
        active: widget.loading,
        topOffset: MediaQuery.paddingOf(context).top + kToolbarHeight,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onHorizontalDragEnd:
                        widget.pills.length <= 1 || widget.onSelect == null
                            ? null
                            : (details) {
                                final velocity = details.primaryVelocity ?? 0;
                                if (velocity.abs() < 180) return;
                                final forward = (velocity < 0) ==
                                    (Directionality.of(context) ==
                                        TextDirection.ltr);
                                final next = safeIndex + (forward ? 1 : -1);
                                if (next >= 0 && next < widget.pills.length) {
                                  widget.onSelect!(next);
                                }
                              },
                    child: widget.bodyBuilder(
                      context,
                      totalTopInset + 4,
                      bottomInset,
                    ),
                  ),
                ),
                if (floatingHeader != null)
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
      ),
    );
  }
}

class _ManagementPillBar extends StatelessWidget {
  const _ManagementPillBar({
    required this.pills,
    required this.activeIndex,
    required this.pillKeys,
    required this.glass,
    required this.onSelect,
  });

  final List<ManagementPillItem> pills;
  final int activeIndex;
  final Map<int, GlobalKey> pillKeys;
  final bool glass;
  final ValueChanged<int>? onSelect;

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
                  mainAxisAlignment: MainAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < pills.length; i++)
                      _ManagementPillSegment(
                        key: pillKeys.putIfAbsent(i, GlobalKey.new),
                        index: i,
                        item: pills[i],
                        selected: i == activeIndex,
                        dark: dark,
                        colors: colors,
                        theme: theme,
                        onTap: onSelect == null ? null : () => onSelect!(i),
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

class _ManagementPillSegment extends StatelessWidget {
  const _ManagementPillSegment({
    super.key,
    required this.index,
    required this.item,
    required this.selected,
    required this.dark,
    required this.colors,
    required this.theme,
    required this.onTap,
  });

  final int index;
  final ManagementPillItem item;
  final bool selected;
  final bool dark;
  final ColorScheme colors;
  final ThemeData theme;
  final VoidCallback? onTap;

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
          key: ValueKey('management-pill-$index'),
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
                if (item.highlighted) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    context.tr(item.label),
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
                if (item.count case final count?) ...[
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ManagementGlassCard extends StatelessWidget {
  const ManagementGlassCard({
    super.key,
    required this.title,
    this.titleTooltip,
    this.leading,
    this.tag,
    this.subtitle,
    this.subtitleWidget,
    this.trailingText,
    this.trailing,
    this.muted = false,
    this.selected = false,
    this.onTap,
    this.margin = const EdgeInsets.only(bottom: 6),
  });

  final String title;
  final String? titleTooltip;
  final Widget? leading;
  final String? tag;
  final String? subtitle;
  final Widget? subtitleWidget;
  final String? trailingText;
  final Widget? trailing;
  final bool muted;
  final bool selected;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final glass = AppearanceScope.maybeOf(context)?.translucentBars ?? false;
    final mutedColor = colors.onSurfaceVariant.withValues(alpha: 0.72);
    final tagColor = muted
        ? mutedColor
        : (dark ? const Color(0xFFFF8C2B) : const Color(0xFFD96B00));

    final titleWidget = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleMedium?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w500,
        height: 1.25,
        color:
            muted ? mutedColor : (selected ? colors.primary : colors.onSurface),
      ),
    );

    final tagStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.25,
      fontWeight: FontWeight.w500,
      color: tagColor,
    );
    final metaStyle = theme.textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.25,
      color: muted ? mutedColor : colors.onSurfaceVariant,
    );

    final hasBottomRow = tag != null ||
        subtitle != null ||
        subtitleWidget != null ||
        trailingText != null;

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: titleTooltip == null
                  ? titleWidget
                  : Tooltip(message: titleTooltip!, child: titleWidget),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 6),
              trailing!,
            ] else
              const SizedBox(height: 28),
          ],
        ),
        if (hasBottomRow) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: subtitleWidget != null
                ? DefaultTextStyle.merge(
                    style: metaStyle,
                    child: subtitleWidget!,
                  )
                : subtitle != null
                    ? Row(
                        children: [
                          if (tag != null) ...[
                            Flexible(
                              child: Text(
                                tag!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tagStyle,
                              ),
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Text(
                              subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: trailingText == null
                                  ? TextAlign.start
                                  : TextAlign.center,
                              style: metaStyle,
                            ),
                          ),
                          if (trailingText != null) ...[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                trailingText!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: metaStyle,
                              ),
                            ),
                          ],
                        ],
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final maxTagWidth = constraints.hasBoundedWidth
                              ? constraints.maxWidth * 0.45
                              : double.infinity;
                          return Row(
                            children: [
                              if (tag != null)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: maxTagWidth,
                                  ),
                                  child: Text(
                                    tag!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: tagStyle,
                                  ),
                                ),
                              if (tag != null && trailingText != null)
                                const SizedBox(width: 12),
                              if (trailingText != null)
                                Expanded(
                                  child: Text(
                                    trailingText!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: tag != null
                                        ? TextAlign.end
                                        : TextAlign.start,
                                    style: metaStyle,
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
          ),
        ],
      ],
    );

    return Padding(
      padding: margin,
      child: GlassSurface(
        proxy: true,
        selected: selected,
        glassFill: glass,
        radius: 18,
        showShadow: false,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 6, 8),
              child: leading == null
                  ? content
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        leading!,
                        const SizedBox(width: 10),
                        Expanded(child: content),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class ManagementToolbarButton extends StatelessWidget {
  const ManagementToolbarButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.iconSize = 28,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final double iconSize;
  final Color? color;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: context.tr(tooltip),
        onPressed: onPressed,
        icon: Icon(icon, size: iconSize),
        color: color,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          fixedSize: const Size(48, 48),
          padding: EdgeInsets.zero,
        ),
      );
}

class ManagementSectionTitle extends StatelessWidget {
  const ManagementSectionTitle(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
      child: UiText(
        label,
        style: theme.textTheme.bodySmall?.copyWith(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class ManagementCompactSwitch extends StatelessWidget {
  const ManagementCompactSwitch({
    super.key,
    required this.value,
    required this.tooltip,
    required this.onChanged,
  });

  final bool value;
  final String tooltip;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: SizedBox(
          height: 28,
          child: FittedBox(
            fit: BoxFit.contain,
            child: Switch(
              value: value,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: onChanged,
            ),
          ),
        ),
      );
}
