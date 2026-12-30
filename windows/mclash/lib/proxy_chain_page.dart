import 'interface_strings.dart';
import 'dialog_typography.dart';
import 'proxy_edit_access.dart';
import 'management_panel.dart';
import 'management_style.dart';
import 'package:flutter/material.dart';
import 'proxy_chain.dart';
import 'proxy_chain_dialog.dart';

class ProxyChainPage extends StatefulWidget {
  const ProxyChainPage({
    super.key,
    required this.content,
    required this.onSave,
  });

  final String content;
  final Future<void> Function(String content) onSave;

  @override
  State<ProxyChainPage> createState() => _ProxyChainPageState();
}

class _ProxyChainPageState extends State<ProxyChainPage> {
  late String _content = widget.content;
  int _activeIndex = 0;
  bool _saving = false;
  String? _error;

  Future<void> _edit([String? id]) async {
    final nodes = savedProxyNodeNames(_content);
    final sets = readProxyChainSets(_content);
    final chainId = id ?? nextProxyChainSetId(_content);
    final initial = sets[chainId] ?? const <String, List<String>>{};
    await showProxyChainDialog(
      context: context,
      nodes: nodes,
      prepend: true,
      chainLabel: '链式节点 $chainId',
      initialNodes: initial['front'] ?? const [],
      initialTargets: initial['frontTargets'] ?? const [],
      excludedTargets: [
        for (final entry in sets.entries)
          if (entry.key != chainId) ...[
            ...entry.value['front'] ?? <String>[],
            ...entry.value['back'] ?? <String>[]
          ]
      ],
      onSave: (current, other) => _save(setProxyChainSet(
          _content, chainId, other,
          prepend: true, targets: current)),
      onDelete: id == null ? null : () => _delete(chainId),
    );
  }

  Future<void> _save(String next) async {
    if (!ProxyEditAccess.allowed(context)) {
      throw StateError('请先停止代理再修改配置');
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(next);
      if (mounted) setState(() => _content = next);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _delete(String id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ProxyEditAccess.inherit(
          context,
          (context) => DialogTypography(
                  child: AlertDialog(
                title: UiText('删除链式节点 $id？'),
                actions: [
                  DestructiveActionButton(
                      onPressed: !ProxyEditAccess.allowed(context)
                          ? null
                          : () => Navigator.of(context).pop(true),
                      child: const UiText('删除')),
                ],
              ))),
    );
    if (confirmed != true || !mounted) return false;
    await _save(setProxyChainSet(_content, id, const [],
        prepend: true, targets: const []));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final editable = ProxyEditAccess.allowed(context);
    final colors = Theme.of(context).colorScheme;
    final existing = readProxyChainSets(_content)
        .entries
        .where((entry) => (entry.value['front'] ?? []).isNotEmpty)
        .toList();
    final safeIndex =
        existing.isEmpty ? 0 : _activeIndex.clamp(0, existing.length - 1);
    final selected = existing.isEmpty ? null : existing[safeIndex];
    final front = selected?.value['front'] ?? const <String>[];
    final targets = selected?.value['frontTargets'] ?? const <String>[];
    return PopScope(
      canPop: !_saving,
      child: ManagementPanelShell(
        title: '链式节点',
        loading: _saving,
        error: _error,
        activeIndex: safeIndex,
        onSelect: (index) => setState(() => _activeIndex = index),
        pills: [
          for (final entry in existing)
            ManagementPillItem(
              label: '${context.tr('链式节点')} ${entry.key}',
              count: (entry.value['front']?.length ?? 0) +
                  (entry.value['frontTargets']?.length ?? 0),
            ),
        ],
        actions: [
          ManagementToolbarButton(
            tooltip: '新增链式节点',
            icon: Icons.add_rounded,
            onPressed: !editable || _saving ? null : () => _edit(),
          ),
        ],
        bodyBuilder: (context, topInset, bottomInset) {
          if (selected == null) {
            return Padding(
              padding: EdgeInsets.fromLTRB(24, topInset, 24, bottomInset),
              child: Center(
                child: UiText(
                  '暂无链式节点，点击右上角“＋”添加。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            );
          }
          return ListView(
            padding: EdgeInsets.fromLTRB(16, topInset, 16, bottomInset),
            children: [
              ManagementGlassCard(
                title: '${context.tr('链式节点')} ${selected.key}',
                tag: '${context.tr('前置节点')} ${front.length}',
                trailingText: '${context.tr('作用节点')} ${targets.length}',
                trailing: IconButton(
                  tooltip: context.tr('编辑'),
                  onPressed:
                      !editable || _saving ? null : () => _edit(selected.key),
                  icon: const Icon(Icons.edit_rounded, size: 19),
                  color: colors.onSurface,
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 28,
                  ),
                ),
                onTap: !editable || _saving ? null : () => _edit(selected.key),
                subtitleWidget: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context)
                      .copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Text(
                      '${front.join(' → ')}${targets.isEmpty ? '' : '  ·  ${context.tr('作用节点')} ${targets.length}'}',
                      maxLines: 1,
                      softWrap: false,
                    ),
                  ),
                ),
              ),
              const ManagementSectionTitle('前置节点'),
              for (var i = 0; i < front.length; i++)
                ManagementGlassCard(
                  title: front[i],
                  tag: '${context.tr('前置')} ${i + 1}',
                  trailingText: _hopLabel(context, i),
                  onTap:
                      !editable || _saving ? null : () => _edit(selected.key),
                ),
              if (targets.isNotEmpty) ...[
                const ManagementSectionTitle('作用节点'),
                for (final target in targets)
                  ManagementGlassCard(
                    title: target,
                    tag: context.tr('作用对象'),
                    onTap:
                        !editable || _saving ? null : () => _edit(selected.key),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

String _hopLabel(BuildContext context, int index) {
  final n = index + 1;
  if (context.usesEnglish) return 'Hop $n';
  const digits = ['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
  if (n < 10) return '第${digits[n]}跳';
  if (n == 10) return '第十跳';
  if (n < 20) return '第十${digits[n % 10]}跳';
  if (n < 100) {
    final tens = digits[n ~/ 10];
    final ones = n % 10 == 0 ? '' : digits[n % 10];
    return '第$tens十$ones跳';
  }
  return '第$n跳';
}
