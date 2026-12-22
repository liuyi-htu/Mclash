import 'package:flutter/material.dart';
import 'pulse_icons.dart';
import 'glass_style.dart';

PreferredSizeWidget pulseAppBar(BuildContext context,
    {String badge = '',
    String title = 'Mclash',
    List<Widget> actions = const [],
    PreferredSizeWidget? bottom,
    bool? hideTitle}) {
  final colors = Theme.of(context).colorScheme;
  final miuix = MiuixTheme.of(context);
  final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
  final compact = hideTitle ?? true;
  final showTitle = !compact || (landscape && title == '代理面板');
  const titleSize = 23.0;
  final showBadge = title == 'Mclash' && badge.isNotEmpty && !landscape;
  final hasHeader = showTitle || showBadge || actions.isNotEmpty;
  final textHeight = MediaQuery.textScalerOf(context).scale(titleSize) * 1.45;
  final compactHeight = actions.isNotEmpty
      ? 48.0
      : (MediaQuery.textScalerOf(context).scale(11) * 1.45 + 8)
          .clamp(32.0, double.infinity);
  final titleHeight = compact
      ? (showTitle
          ? textHeight.clamp(compactHeight, double.infinity)
          : compactHeight)
      : textHeight;
  // The first rail icon is centered 24px below the safe-area top.
  final topPadding = compact ? 0.0 : (24 - titleHeight / 2).clamp(0.0, 24.0);
  return PreferredSize(
    preferredSize: Size.fromHeight(
        (hasHeader ? topPadding + titleHeight + (compact ? 0 : 14) : 0) +
            (bottom?.preferredSize.height ?? 0)),
    child: SafeArea(
        bottom: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (hasHeader)
            Padding(
                padding:
                    EdgeInsets.fromLTRB(18, topPadding, 18, compact ? 0 : 14),
                child: SizedBox(
                    height: titleHeight,
                    child: Row(children: [
                      Expanded(
                          child: Row(children: [
                        if (showTitle)
                          Flexible(
                              child: Text(title,
                                  key: const ValueKey('pulse-page-title'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontFamily: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.fontFamily,
                                      fontSize: titleSize,
                                      height: 1.45,
                                      fontWeight: miuix
                                          ? FontWeight.w700
                                          : FontWeight.lerp(FontWeight.w600,
                                              FontWeight.w700, .5),
                                      letterSpacing: -.5,
                                      color: colors.onSurface))),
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

class PulseDashboard extends StatelessWidget {
  const PulseDashboard(
      {super.key,
      required this.running,
      required this.busy,
      required this.status,
      this.detail,
      this.appVersion,
      this.serviceMode,
      this.downloadTotal,
      this.uploadTotal,
      required this.download,
      required this.upload,
      required this.mode,
      required this.changingMode,
      required this.onToggle,
      required this.onMode,
      required this.onRefresh});
  final bool running, busy, changingMode;
  final String status, download, upload;
  final String? mode, detail, downloadTotal, uploadTotal, serviceMode;
  final Future<String>? appVersion;
  final VoidCallback? onToggle;
  final ValueChanged<String> onMode;
  final Future<void> Function() onRefresh;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final miuix = MiuixTheme.of(context);
    final dark = colors.brightness == Brightness.dark;
    final miuixLight = miuix && !dark;
    final working = miuix && running && !busy;
    final stopped = miuix && !running && !busy && status == '未启动';
    final statusLabel = working
        ? '工作中'
        : switch (status) {
            '运行中' => '服务运行中',
            '未启动' => stopped ? '未启动' : '服务已停止',
            _ => status,
          };
    final toggle = busy ? null : onToggle;
    final showStartHint = miuix && !running && toggle != null;
    final actionLabel = busy
        ? '处理中'
        : running
            ? '停止服务'
            : '启动服务';
    final radius = BorderRadius.circular(20);
    final progress = SizedBox.square(
      dimension: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: colors.primary),
    );
    final statusDetails = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(statusLabel,
            style: TextStyle(
                fontSize: stopped ? 16 : 19,
                height: 1.45,
                fontWeight: FontWeight.w600,
                color: colors.primary)),
        if (working) ...[
          FutureBuilder<String>(
            future: appVersion,
            builder: (context, snapshot) => Text(
              '版本：${snapshot.data ?? '—'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (serviceMode != null) ...[
            const SizedBox(height: 10),
            Text(serviceMode!,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600)),
          ],
        ] else
          Text(stopped && showStartHint ? '点按启动' : (detail ?? 'Mihomo'),
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        if (!stopped && showStartHint) ...[
          const SizedBox(height: 4),
          Text('点按启动', style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
    return RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
                0,
                MediaQuery.sizeOf(context).width < 380 ? 12 : 16,
                18),
            children: [
              Container(
                key: const ValueKey('service-status-card'),
                padding: miuix ? null : const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: working
                        ? (dark
                            ? const Color(0xFF1A3825)
                            : const Color(0xFFDFFAE4))
                        : colors.surfaceContainerLow,
                    border: working || stopped
                        ? null
                        : Border.all(color: colors.outlineVariant),
                    boxShadow: [
                      if (!miuixLight && !working && !stopped)
                        BoxShadow(
                            color:
                                const Color(0xFF828282).withValues(alpha: .2),
                            blurRadius: 14,
                            offset: const Offset(0, 3))
                    ],
                    borderRadius: radius),
                child: miuix
                    ? ClipRRect(
                        borderRadius: radius,
                        child: Material(
                          type: MaterialType.transparency,
                          child: Tooltip(
                            message: actionLabel,
                            child: Semantics(
                              button: true,
                              toggled: running,
                              enabled: toggle != null,
                              child: InkWell(
                                onTap: toggle,
                                child: Stack(
                                  children: [
                                    if (working)
                                      PositionedDirectional(
                                        end: -27,
                                        bottom: -31,
                                        child: const ExcludeSemantics(
                                          child: Icon(
                                            Icons.check_circle_outline_rounded,
                                            size: 110,
                                            color: MiuixTheme.successGreen,
                                          ),
                                        ),
                                      ),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                          minHeight: stopped
                                              ? 68
                                              : (working ? 116 : 104)),
                                      child: Padding(
                                        padding: EdgeInsetsDirectional.fromSTEB(
                                            16,
                                            stopped ? 12 : 16,
                                            working ? 88 : 16,
                                            stopped ? 12 : 16),
                                        child: Row(children: [
                                          if (stopped) ...[
                                            ExcludeSemantics(
                                              child: Icon(
                                                  Icons.error_outline_rounded,
                                                  size: 24,
                                                  color: colors.onSurface),
                                            ),
                                            const SizedBox(width: 12),
                                          ],
                                          Expanded(child: statusDetails),
                                          if (busy) ...[
                                            const SizedBox(width: 10),
                                            progress,
                                          ],
                                        ]),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : Row(children: [
                        Expanded(child: statusDetails),
                        const SizedBox(width: 10),
                        Semantics(
                          toggled: running,
                          child: Material(
                            key: const ValueKey('service-toggle'),
                            elevation: running && !busy ? 3 : 0,
                            shadowColor:
                                const Color(0xFF828282).withValues(alpha: .2),
                            color: running && !busy
                                ? pulseGlassFill(context)
                                : colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                            child: IconButton(
                              onPressed: toggle,
                              tooltip: actionLabel,
                              constraints: const BoxConstraints.tightFor(
                                  width: 48, height: 48),
                              padding: EdgeInsets.zero,
                              icon: busy
                                  ? progress
                                  : PulseIcon(Icons.power_settings_new,
                                      color: running
                                          ? colors.primary
                                          : colors.onSurfaceVariant),
                            ),
                          ),
                        ),
                      ]),
              ),
              const SizedBox(height: 14),
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Text('运行模式',
                      style: Theme.of(context).textTheme.bodySmall)),
              const SizedBox(height: 8),
              PulseModeControl(
                  mode: mode,
                  onChanged: running && !busy && !changingMode ? onMode : null),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
                        total: uploadTotal == null ? null : '本次 $uploadTotal')),
              ]),
              const SizedBox(height: 12),
            ]));
  }
}

class PulseModeControl extends StatelessWidget {
  const PulseModeControl({super.key, required this.mode, this.onChanged});
  final String? mode;
  final ValueChanged<String>? onChanged;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final miuix = MiuixTheme.of(context);

    Widget option(String value, String label) {
      final selected = mode == value;
      final radius = BorderRadius.circular(11);
      final button = InkWell(
        borderRadius: radius,
        onTap: onChanged == null ? null : () => onChanged!(value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(label,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected && !miuix
                        ? colors.primary
                        : (selected
                            ? colors.onSurface
                            : colors.onSurfaceVariant),
                  )),
            ),
          ),
        ),
      );
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          enabled: onChanged != null,
          child: Opacity(
            opacity: onChanged == null ? .4 : 1,
            child: miuix && selected
                ? GlassSurface(
                    key: const ValueKey('selected-mode-glass'),
                    blur: true,
                    selected: true,
                    radius: 11,
                    child: button,
                  )
                : Material(
                    elevation: selected ? 3 : 0,
                    shadowColor: const Color(0xFF828282).withValues(alpha: .2),
                    color:
                        selected ? pulseGlassFill(context) : Colors.transparent,
                    borderRadius: radius,
                    child: button,
                  ),
          ),
        ),
      );
    }

    return Material(
      color:
          miuix ? colors.surfaceContainerHighest : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(children: [
          option('rule', '规则'),
          const SizedBox(width: 4),
          option('global', '全局'),
          const SizedBox(width: 4),
          option('direct', '直连'),
        ]),
      ),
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
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Speed(label: label, value: value),
          if (total != null)
            Text(total!,
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
        ]),
      ));
}

class _Speed extends StatelessWidget {
  const _Speed({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final parts = value.trim().split(RegExp(r'\s+'));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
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
      const SizedBox(height: 4),
    ]);
  }
}

class PulseBottomBar extends StatelessWidget {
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
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final miuix = MiuixTheme.of(context);
    final navigationInk = MiuixTheme.navigationInk(colors.brightness);
    final content = Container(
        decoration: BoxDecoration(
            color: miuix ? Colors.transparent : colors.surfaceContainerLow,
            border: miuix
                ? null
                : Border(top: BorderSide(color: colors.outlineVariant))),
        child: SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(6, 7, 6, 9),
                child: Row(children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                        child: Semantics(
                            selected: index == i,
                            button: true,
                            child: InkWell(
                                onTap: () => onSelected(i),
                                child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 5),
                                    child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                              width: 48,
                                              height: 28,
                                              alignment: Alignment.center,
                                              decoration: BoxDecoration(
                                                  color: index == i
                                                      ? (miuix
                                                          ? colors.primary
                                                              .withValues(
                                                                  alpha: .18)
                                                          : colors
                                                              .primaryContainer)
                                                      : Colors.transparent,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          15)),
                                              child: PulseIcon(icons[i],
                                                  color: miuix
                                                      ? (index == i
                                                          ? MiuixTheme
                                                              .controlBlue
                                                          : navigationInk)
                                                      : index == i
                                                          ? colors.primary
                                                          : colors
                                                              .onSurfaceVariant)),
                                          const SizedBox(height: 3),
                                          Text(labels[i],
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  height: 1.45,
                                                  color: miuix
                                                      ? (index == i
                                                          ? MiuixTheme
                                                              .controlBlue
                                                          : navigationInk)
                                                      : index == i
                                                          ? colors.primary
                                                          : colors
                                                              .onSurfaceVariant,
                                                  fontWeight: index == i
                                                      ? FontWeight.w600
                                                      : FontWeight.w400)),
                                        ])))))
                ]))));
    return miuix
        ? GlassSurface(blur: true, navigation: true, radius: 0, child: content)
        : content;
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
        return SafeArea(
          top: false,
          bottom: false,
          child: Row(children: [
            SafeArea(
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
                          label: Text(PulseBottomBar.labels[i]))
                  ]),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: page)
          ]),
        );
      });
}
