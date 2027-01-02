import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../services/native_proxy_service.dart';
import '../shared/dialog_typography.dart';
import '../shared/glass_style.dart';
import '../shared/interface_strings.dart';
import '../shared/management_panel.dart';
import '../shared/settings_sheet.dart';
import '../shared/top_notice.dart';

class DebugLogEntry {
  const DebugLogEntry({
    required this.id,
    required this.label,
    required this.description,
  });

  final String id;
  final String label;
  final String description;
}

class DebugLogsPage extends StatefulWidget {
  const DebugLogsPage({
    super.key,
    required this.proxyStatus,
    required this.rootMode,
    required this.initialLogLevel,
    this.onLogLevelChanged,
    this.service,
  });

  final ValueListenable<ProxyStatus> proxyStatus;
  final bool rootMode;
  final String initialLogLevel;
  final ValueChanged<String>? onLogLevelChanged;
  final NativeProxyService? service;

  static const List<String> supportedLevels = [
    'silent',
    'error',
    'warning',
    'info',
    'debug',
  ];

  @override
  State<DebugLogsPage> createState() => _DebugLogsPageState();
}

enum _LogFilter { error, warn, info, debug }

class _DebugLogsPageState extends State<DebugLogsPage> {
  late final NativeProxyService _service =
      widget.service ?? NativeProxyService.instance;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();

  late final List<DebugLogEntry> _logs = [
    const DebugLogEntry(
      id: 'core.log',
      label: 'core.log',
      description: '内核运行日志',
    ),
    const DebugLogEntry(
      id: 'app.log',
      label: 'app.log',
      description: '服务启动、停止和控制日志',
    ),
    if (widget.rootMode)
      const DebugLogEntry(
        id: 'daemon.log',
        label: 'daemon.log',
        description: 'Root 代理守护进程日志',
      )
    else
      const DebugLogEntry(
        id: 'hev.log',
        label: 'hev.log',
        description: 'IPv4/IPv6 TUN 转发日志',
      ),
  ];

  final Map<String, String> _contents = {};
  int _activeIndex = 0;
  bool _loading = false;
  bool _wrapLines = false;
  bool _searchOpen = false;
  String _query = '';
  late String _logLevel = widget.initialLogLevel;

  DebugLogEntry get _activeLog => _logs[_activeIndex];
  bool get _canEdit =>
      widget.proxyStatus.value == ProxyStatus.stopped ||
      widget.proxyStatus.value == ProxyStatus.running;

  @override
  void initState() {
    super.initState();
    _loadCurrentLog(scrollToEnd: true);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentLog({bool scrollToEnd = false}) async {
    final targetId = _activeLog.id;
    setState(() => _loading = true);
    try {
      final text = await _service.getDebugLog(targetId);
      if (!mounted) return;
      setState(() => _contents[targetId] = text);
      if (scrollToEnd) _scrollToBottom();
    } catch (error) {
      if (!mounted) return;
      setState(() => _contents[targetId] = '读取失败：$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  _LogFilter? _detectLevel(String line) {
    final upper = line.toUpperCase();
    if (upper.contains(' ERROR ') ||
        upper.contains('ERROR:') ||
        upper.contains('[ERROR]') ||
        upper.contains('FATAL') ||
        upper.contains('LEVEL=ERROR')) {
      return _LogFilter.error;
    }
    if (upper.contains(' WARN ') ||
        upper.contains('WARNING') ||
        upper.contains('[WARN]') ||
        upper.contains('LEVEL=WARNING')) {
      return _LogFilter.warn;
    }
    if (upper.contains(' DEBUG ') ||
        upper.contains('[DEBUG]') ||
        upper.contains('LEVEL=DEBUG')) {
      return _LogFilter.debug;
    }
    if (upper.contains(' INFO ') ||
        upper.contains('[INFO]') ||
        upper.contains('LEVEL=INFO')) {
      return _LogFilter.info;
    }
    return null;
  }

  List<String> _filteredLines() {
    final raw = _contents[_activeLog.id] ?? '';
    if (raw.isEmpty) return const [];
    final q = _query.trim().toLowerCase();
    return raw.split('\n').where((line) {
      if (q.isNotEmpty && !line.toLowerCase().contains(q)) {
        return false;
      }
      return true;
    }).toList(growable: false);
  }

  Color _lineColor(BuildContext context, String line) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (_detectLevel(line)) {
      _LogFilter.error => colors.error,
      _LogFilter.warn =>
        dark ? const Color(0xFFFFB74D) : const Color(0xFFB26A00),
      _LogFilter.info => colors.onSurface,
      _LogFilter.debug => colors.onSurfaceVariant,
      _ => colors.onSurface,
    };
  }

  Future<void> _setLogLevel(String level) async {
    if (!_canEdit || level == _logLevel) return;
    try {
      final saved = await _service.setCoreLogLevel(level);
      if (!mounted) return;
      setState(() => _logLevel = saved);
      widget.onLogLevelChanged?.call(saved);
      showTopSnackBar(
        context,
        SnackBar(
          content: UiText('日志等级已设为 $saved，下次启动代理生效'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      showTopSnackBar(context, SnackBar(content: UiText('$error')));
    }
  }

  Future<void> _copyFiltered() async {
    final text = _filteredLines().join('\n');
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showTopSnackBar(context, const SnackBar(content: UiText('日志已复制')));
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showSettingsSheet<bool>(
          context: context,
          builder: (dialogContext) => DialogTypography(
            child: SettingsSheetContent(
              title: UiText(
                '清除调试日志',
                style: pulseDialogTitleStyle(dialogContext),
              ),
              content: const UiText(
                '将清空 App 启动日志、core.log 和最近一次启动错误。此操作不会删除配置文件。',
                style: TextStyle(fontSize: 14, height: 1.45),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const UiText('取消'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const UiText('清除'),
                ),
              ],
            ),
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await _service.clearDebugLogs();
      if (!mounted) return;
      setState(() => _contents.clear());
      await _loadCurrentLog();
      if (!mounted) return;
      showTopSnackBar(context, const SnackBar(content: UiText('调试日志已清除')));
    } catch (error) {
      if (!mounted) return;
      showTopSnackBar(context, SnackBar(content: UiText('$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lines = _filteredLines();

    return ValueListenableBuilder<ProxyStatus>(
      valueListenable: widget.proxyStatus,
      builder: (context, status, _) => ManagementPanelShell(
        title: '调试日志',
        loading: _loading,
        activeIndex: _activeIndex,
        onSelect: (index) {
          if (index == _activeIndex || index < 0 || index >= _logs.length) {
            return;
          }
          setState(() => _activeIndex = index);
          _loadCurrentLog(scrollToEnd: true);
        },
        pills: [
          for (final log in _logs) ManagementPillItem(label: log.label),
        ],
        actions: [
          ManagementToolbarButton(
            tooltip: _searchOpen ? '关闭搜索' : '搜索',
            icon: _searchOpen ? Icons.search_off_rounded : Icons.search_rounded,
            onPressed: () {
              setState(() {
                _searchOpen = !_searchOpen;
                if (!_searchOpen) {
                  _searchController.clear();
                  _query = '';
                }
              });
            },
          ),
          ManagementToolbarButton(
            tooltip: '刷新',
            icon: Icons.refresh_rounded,
            onPressed:
                _loading ? null : () => _loadCurrentLog(scrollToEnd: true),
          ),
          ManagementToolbarButton(
            tooltip: '复制',
            icon: Icons.copy_rounded,
            onPressed: lines.isEmpty ? null : _copyFiltered,
          ),
          PopupMenuButton<String>(
            popUpAnimationStyle: AnimationStyle.noAnimation,
            position: PopupMenuPosition.under,
            offset: const Offset(0, 6),
            elevation: 0,
            shadowColor: Colors.transparent,
            padding: EdgeInsets.zero,
            style: IconButton.styleFrom(
              fixedSize: const Size(48, 48),
              padding: EdgeInsets.zero,
            ),
            iconSize: 28,
            tooltip: context.tr('更多操作'),
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              if (value == 'wrap') {
                setState(() => _wrapLines = !_wrapLines);
              } else if (value == 'clear') {
                _confirmClearAll();
              } else if (value.startsWith('level:')) {
                _setLogLevel(value.substring('level:'.length));
              }
            },
            itemBuilder: (context) => [
              for (final level in DebugLogsPage.supportedLevels)
                PopupMenuItem(
                  value: 'level:$level',
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      UiText(
                        '等级：$level',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 22,
                        child: level == _logLevel
                            ? Icon(Icons.check_rounded,
                                size: 18, color: colors.primary)
                            : null,
                      ),
                    ],
                  ),
                ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'wrap',
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _wrapLines
                          ? Icons.wrap_text_rounded
                          : Icons.notes_rounded,
                      size: 20,
                    ),
                    const SizedBox(width: 11),
                    UiText(
                      _wrapLines ? '取消自动换行' : '自动换行',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear',
                enabled: _canEdit,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline, size: 20, color: colors.error),
                    const SizedBox(width: 11),
                    UiText(
                      '清除',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: colors.error),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        bodyBuilder: (context, topInset, bottomInset) {
          final side = MediaQuery.sizeOf(context).width < 380 ? 12.0 : 16.0;
          return Padding(
            padding: EdgeInsets.fromLTRB(side, topInset, side, bottomInset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_searchOpen) ...[
                  GlassSurface(
                    proxy: true,
                    radius: 18,
                    showShadow: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              autofocus: true,
                              onChanged: (value) =>
                                  setState(() => _query = value),
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(fontSize: 13.5),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: context.tr('搜索日志关键词'),
                                prefixIcon:
                                    const Icon(Icons.search_rounded, size: 19),
                                suffixIcon: _query.isEmpty
                                    ? null
                                    : IconButton(
                                        icon: const Icon(Icons.close_rounded,
                                            size: 18),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _query = '');
                                        },
                                      ),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide:
                                      BorderSide(color: colors.outlineVariant),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '${lines.length} 行',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: GlassSurface(
                    proxy: true,
                    radius: 18,
                    showShadow: false,
                    child: Stack(
                      children: [
                        if (lines.isEmpty)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.article_outlined,
                                    size: 32,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 8),
                                  UiText(
                                    _query.isNotEmpty
                                        ? '没有匹配的日志行'
                                        : _activeLog.description,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else
                          SelectionArea(
                            child: _wrapLines
                                ? ListView.builder(
                                    controller: _scrollController,
                                    padding: const EdgeInsets.fromLTRB(
                                        12, 12, 12, 48),
                                    itemCount: lines.length,
                                    itemBuilder: (context, index) {
                                      final line = lines[index];
                                      return Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 3),
                                        child: Text(
                                          line,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            fontFamily: 'monospace',
                                            fontSize: 11.5,
                                            height: 1.45,
                                            color: _lineColor(context, line),
                                          ),
                                        ),
                                      );
                                    },
                                  )
                                : SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: SizedBox(
                                      width: 960,
                                      child: ListView.builder(
                                        controller: _scrollController,
                                        padding: const EdgeInsets.fromLTRB(
                                            12, 12, 12, 48),
                                        itemCount: lines.length,
                                        itemBuilder: (context, index) {
                                          final line = lines[index];
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 3),
                                            child: Text(
                                              line,
                                              softWrap: false,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                fontFamily: 'monospace',
                                                fontSize: 11.5,
                                                height: 1.45,
                                                color:
                                                    _lineColor(context, line),
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                          ),
                        if (lines.length > 20)
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: IconButton.filledTonal(
                              tooltip: context.tr('跳到最新'),
                              iconSize: 20,
                              style: IconButton.styleFrom(
                                fixedSize: const Size(38, 38),
                                padding: EdgeInsets.zero,
                              ),
                              onPressed: _scrollToBottom,
                              icon: const Icon(
                                  Icons.vertical_align_bottom_rounded),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
