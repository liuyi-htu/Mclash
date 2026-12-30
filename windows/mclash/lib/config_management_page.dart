import 'interface_strings.dart';
import 'dart:async';

import 'group_health_settings.dart';
import 'dialog_typography.dart';
import 'proxy_edit_access.dart';
import 'management_panel.dart';
import 'management_style.dart';
// Keep these APIs compatible with the Flutter 3.32 CI toolchain.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'config_management.dart';
import 'config_rule.dart';
import 'rule_provider_management.dart';
import 'proxy_chain.dart';
import 'subscription_filter.dart';
import 'group_ip_filter.dart';
import 'group_proxy_chain.dart';

enum ConfigManagementMode { rules, groups }

class ConfigManagementPage extends StatefulWidget {
  const ConfigManagementPage(
      {super.key,
      required this.content,
      required this.mode,
      required this.onSave,
      this.loadDefaultConfig});
  final String content;
  final ConfigManagementMode mode;
  final Future<void> Function(String) onSave;
  final Future<String> Function()? loadDefaultConfig;
  @override
  State<ConfigManagementPage> createState() => _ConfigManagementPageState();
}

class _ConfigManagementPageState extends State<ConfigManagementPage> {
  late String _content = widget.mode == ConfigManagementMode.groups
      ? addMissingDefaultConfigGroups(widget.content)
      : widget.content;
  int _filterIndex = 0;
  bool _saving = false;
  String? _error;

  Future<void> _save(FutureOr<String> Function() change) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final update = change();
      final next = update is String ? update : await update;
      if (!mounted) return;
      if (!ProxyEditAccess.allowed(context)) {
        throw StateError('请先停止代理再修改配置');
      }
      await widget.onSave(next);
      if (mounted) setState(() => _content = next);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _change(FutureOr<String> Function() change) async {
    try {
      await _save(change);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  String get _restoreTitle =>
      widget.mode == ConfigManagementMode.rules ? '恢复默认规则' : '恢复默认代理组';

  Future<void> _restoreDefaults() async {
    final loadTemplate = widget.loadDefaultConfig;
    if (loadTemplate == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ProxyEditAccess.inherit(context, _restoreDefaultsDialog),
    );
    if (confirmed != true || !mounted) return;
    await _change(() async {
      final template = await loadTemplate();
      return widget.mode == ConfigManagementMode.rules
          ? restoreDefaultConfigRules(_content, template)
          : restoreDefaultConfigGroups(_content, template);
    });
  }

  Widget _restoreDefaultsDialog(BuildContext context) => DialogTypography(
        child: AlertDialog(
          title: Text(
              '${context.tr(_restoreTitle)}${context.usesEnglish ? '?' : '？'}'),
          content: UiText(widget.mode == ConfigManagementMode.rules
              ? '这会用默认规则替换当前列表中的规则、顺序和启用状态。'
              : '这会恢复默认代理组、顺序和启用状态，并保留链路代理组。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const UiText('取消'),
            ),
            DestructiveActionButton(
              onPressed: ProxyEditAccess.allowed(context)
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const UiText('恢复'),
            ),
          ],
        ),
      );

  Future<void> _rule([int? index]) async {
    final List<ConfigRule> rules;
    final ConfigRule? initial;
    final _RuleDialogResult? result;
    try {
      rules = managedConfigRules(_content);
      initial = index == null ? null : rules[index];
      result = await _ruleDialog(
        context,
        _content,
        initial?.text,
        configPolicies(_content, enabledGroupsOnly: true),
        canAddMatch: !rules.any((rule) => rule.isMatch),
      );
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
      return;
    }
    if (result == null || !mounted) return;
    final dialogResult = result;
    final text = dialogResult.text;
    if (text == null) {
      if (index == null || rules[index].isMatch) return;
      rules.removeAt(index);
    } else if (index == null) {
      rules.add(ConfigRule(text));
    } else {
      rules[index] = ConfigRule(text, enabled: rules[index].enabled);
    }
    final ruleEnabled =
        text == null ? false : (index == null ? true : rules[index].enabled);
    await _change(() => applyRuleEditWithProvider(
          _content,
          nextRules: rules,
          saveRules: updateConfigRules,
          oldRuleText: initial?.text,
          newRuleText: text,
          ruleEnabled: ruleEnabled,
          providerName: dialogResult.providerName,
          providerOldName: dialogResult.providerOldName,
          provider: dialogResult.provider,
        ));
  }

  Future<void> _setRuleEnabled(int index, bool enabled) => _change(() {
        final rules = managedConfigRules(_content);
        final ruleText = rules[index].text;
        rules[index] = ConfigRule(ruleText, enabled: enabled);
        final next = updateConfigRules(_content, rules);
        return enabled
            ? enableRuleProvidersForRule(next, ruleText)
            : disableUnusedRuleProvidersForRule(next, ruleText);
      });

  Future<void> _group([Map<String, dynamic>? group]) async {
    final result = await _groupDialog(context, _content, group);
    if (result == null || !mounted) return;
    if (result.content case final content?) {
      await _change(() => content);
    } else if (group != null) {
      await _deleteGroup(group['name'] as String);
    }
  }

  Future<void> _deleteGroup(String name) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (context) => DialogTypography(
                    child: AlertDialog(
                  title: UiText('删除 $name？'),
                  actions: [
                    DestructiveActionButton(
                        onPressed: !ProxyEditAccess.allowed(context)
                            ? null
                            : () => Navigator.pop(context, true),
                        child: const UiText('删除'))
                  ],
                ))));
    if (confirmed == true && mounted) {
      await _change(() => deleteConfigGroup(_content, name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = ProxyEditAccess.allowed(context);
    final mode = widget.mode;
    final rules = managedConfigRules(_content);
    final groups = configGroups(_content);
    final managed = readProxyChainGroups(_content);
    final colors = Theme.of(context).colorScheme;
    final isRules = mode == ConfigManagementMode.rules;
    final totalCount = isRules ? rules.length : groups.length;
    final enabledCount = isRules
        ? rules.where((rule) => rule.enabled).length
        : groups.where(isConfigGroupEnabled).length;
    final disabledCount = totalCount - enabledCount;
    final filteredRules = [
      for (var i = 0; i < rules.length; i++)
        if (_filterIndex == 2 ||
            (_filterIndex == 0 && rules[i].enabled) ||
            (_filterIndex == 1 && !rules[i].enabled))
          (index: i, rule: rules[i]),
    ];
    final filteredGroups = [
      for (var i = 0; i < groups.length; i++)
        if (_filterIndex == 2 ||
            (_filterIndex == 0 && isConfigGroupEnabled(groups[i])) ||
            (_filterIndex == 1 && !isConfigGroupEnabled(groups[i])))
          (index: i, group: groups[i]),
    ];
    final dragCardTheme =
        CardTheme.of(context).copyWith(shadowColor: Colors.transparent);
    Widget dragProxy(Widget child, int index, Animation<double> animation) =>
        CardTheme(data: dragCardTheme, child: child);
    final menuStyle = Theme.of(context).textTheme.bodyMedium;
    return PopScope(
      canPop: !_saving,
      child: ManagementPanelShell(
        title: isRules ? '规则管理' : '代理组管理',
        loading: _saving,
        error: _error,
        activeIndex: _filterIndex,
        onSelect: (index) => setState(() => _filterIndex = index),
        pills: [
          ManagementPillItem(label: '已启用', count: enabledCount),
          ManagementPillItem(label: '已停用', count: disabledCount),
          ManagementPillItem(label: '全部', count: totalCount),
        ],
        actions: [
          ManagementToolbarButton(
            tooltip: isRules ? '新增规则' : '新增代理组',
            icon: Icons.add_rounded,
            onPressed: !editable || _saving
                ? null
                : () => isRules ? _rule() : _group(),
          ),
          if (widget.loadDefaultConfig != null)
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
              enabled: editable && !_saving,
              tooltip: context.tr('更多操作'),
              icon: const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                if (value == 'restore') _restoreDefaults();
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'restore',
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.restore_rounded, size: 20),
                      const SizedBox(width: 11),
                      Flexible(
                        child: UiText(
                          _restoreTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: menuStyle,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
        bodyBuilder: (context, topInset, bottomInset) {
          final isEmpty =
              isRules ? filteredRules.isEmpty : filteredGroups.isEmpty;
          if (isEmpty) {
            return Padding(
              padding: EdgeInsets.fromLTRB(24, topInset, 24, bottomInset),
              child: Center(
                child: UiText(
                  _filterIndex == 0
                      ? (isRules ? '暂无已启用规则' : '暂无已启用代理组')
                      : _filterIndex == 1
                          ? (isRules ? '暂无已停用规则' : '暂无已停用代理组')
                          : (isRules ? '暂无规则' : '暂无代理组'),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            );
          }
          final padding = EdgeInsets.fromLTRB(16, topInset, 16, bottomInset);
          if (_filterIndex != 2) {
            return AbsorbPointer(
              absorbing: _saving,
              child: ListView.builder(
                padding: padding,
                itemCount:
                    isRules ? filteredRules.length : filteredGroups.length,
                itemBuilder: (context, i) {
                  if (isRules) {
                    final item = filteredRules[i];
                    return _RuleRow(
                      key: ValueKey('${item.index}:${item.rule.text}'),
                      rule: item.rule,
                      index: item.index,
                      editable: editable && !_saving,
                      showDragHandle: false,
                      onEdit: () => _rule(item.index),
                      onEnabledChanged: (enabled) =>
                          _setRuleEnabled(item.index, enabled),
                    );
                  }
                  final item = filteredGroups[i];
                  final name = item.group['name'] as String;
                  return _GroupRow(
                    key: ValueKey(name),
                    group: item.group,
                    index: item.index,
                    editable: editable && !_saving,
                    managed: managed.containsKey(name),
                    showDragHandle: false,
                    onEdit: () => _group(item.group),
                    onEnabledChanged: (enabled) => _change(
                        () => setConfigGroupEnabled(_content, name, enabled)),
                  );
                },
              ),
            );
          }
          return AbsorbPointer(
            absorbing: _saving,
            child: isRules
                ? ReorderableListView.builder(
                    padding: padding,
                    itemCount: rules.length,
                    buildDefaultDragHandles: false,
                    proxyDecorator: dragProxy,
                    onReorder: (oldIndex, newIndex) {
                      if (!editable || _saving || rules[oldIndex].isMatch) {
                        return;
                      }
                      if (newIndex > oldIndex) newIndex--;
                      if (rules.last.isMatch && newIndex == rules.length - 1) {
                        newIndex--;
                      }
                      if (newIndex == oldIndex) return;
                      final reordered = [...rules];
                      reordered.insert(newIndex, reordered.removeAt(oldIndex));
                      _change(() => updateConfigRules(_content, reordered));
                    },
                    itemBuilder: (context, index) => _RuleRow(
                      key: ValueKey('$index:${rules[index].text}'),
                      rule: rules[index],
                      index: index,
                      editable: editable && !_saving,
                      showDragHandle: true,
                      onEdit: () => _rule(index),
                      onEnabledChanged: (enabled) =>
                          _setRuleEnabled(index, enabled),
                    ),
                  )
                : ReorderableListView.builder(
                    padding: padding,
                    itemCount: groups.length,
                    buildDefaultDragHandles: false,
                    proxyDecorator: dragProxy,
                    onReorder: (oldIndex, newIndex) {
                      if (!editable || _saving) return;
                      if (newIndex > oldIndex) newIndex--;
                      if (newIndex == oldIndex) return;
                      final names = [
                        for (final group in groups) group['name'] as String
                      ];
                      names.insert(newIndex, names.removeAt(oldIndex));
                      _change(() => reorderConfigGroups(_content, names));
                    },
                    itemBuilder: (context, index) {
                      final group = groups[index];
                      final name = group['name'] as String;
                      return _GroupRow(
                        key: ValueKey(name),
                        group: group,
                        index: index,
                        editable: editable && !_saving,
                        managed: managed.containsKey(name),
                        showDragHandle: true,
                        onEdit: () => _group(group),
                        onEnabledChanged: (enabled) => _change(() =>
                            setConfigGroupEnabled(_content, name, enabled)),
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    super.key,
    required this.rule,
    required this.index,
    required this.editable,
    required this.showDragHandle,
    required this.onEdit,
    required this.onEnabledChanged,
  });

  final ConfigRule rule;
  final int index;
  final bool editable;
  final bool showDragHandle;
  final VoidCallback onEdit;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final parts = rule.text.split(',');
    final type = parts.first.trim().toUpperCase();
    final policyIndex = switch (type) {
      'MATCH' => 1,
      // Logical and regex rules can contain commas in the match expression.
      'AND' ||
      'OR' ||
      'NOT' ||
      'SUB-RULE' ||
      'DOMAIN-REGEX' ||
      'PROCESS-NAME-REGEX' ||
      'PROCESS-PATH-REGEX' =>
        parts.length - 1,
      _ => 2,
    };
    final expression = parts.take(policyIndex).skip(1).join(',').trim();
    final policy = policyIndex > 0 && policyIndex < parts.length
        ? parts[policyIndex].trim()
        : '';
    final title = switch (rule.text) {
      'AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((GEOSITE,CN)))),REJECT' ||
      'AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((RULE-SET,geosite-cn)))),REJECT' =>
        context.tr('国外 UDP 443 拦截'),
      'GEOSITE,category-ads-all,REJECT' ||
      'RULE-SET,geosite-ads,REJECT' =>
        context.tr('广告过滤'),
      _
          when (type == 'GEOSITE' && expression == 'category-ai-!cn') ||
              (type == 'RULE-SET' && expression == 'geosite-ai') =>
        context.tr('国外 AI 服务'),
      _ when type == 'MATCH' => context.tr('匹配其余流量'),
      _ => expression.isEmpty ? rule.text : expression,
    };
    final trailingMeta = [
      if (policy.isNotEmpty)
        type == 'SUB-RULE'
            ? context.tr('子规则 $policy')
            : context.proxyGroupLabel(policy),
      ...parts.skip(policyIndex + 1).map((part) => part.trim()),
    ].join(' · ');
    return ManagementGlassCard(
      title: title,
      titleTooltip: rule.text,
      tag: type,
      trailingText: trailingMeta.isEmpty ? null : trailingMeta,
      muted: !rule.enabled,
      onTap: editable ? onEdit : null,
      trailing: _ManagementRowControls(
        index: index,
        enabled: rule.enabled,
        switchTooltip: context.tr(
          rule.isMatch ? 'MATCH 兜底规则始终启用' : '规则 ${index + 1} 开关',
        ),
        onEnabledChanged: editable && !rule.isMatch ? onEnabledChanged : null,
        showDragHandle: showDragHandle,
        draggable: editable && !rule.isMatch,
        dragTooltip: context.tr(rule.isMatch ? 'MATCH 兜底规则固定在末尾' : '拖动排序'),
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    super.key,
    required this.group,
    required this.index,
    required this.editable,
    required this.managed,
    required this.showDragHandle,
    required this.onEdit,
    required this.onEnabledChanged,
  });

  final Map<String, dynamic> group;
  final int index;
  final bool editable;
  final bool managed;
  final bool showDragHandle;
  final VoidCallback onEdit;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final name = group['name'] as String;
    final enabled = isConfigGroupEnabled(group);
    final protected = isProtectedConfigGroup(name);
    final label = context.proxyGroupLabel(name);
    final memberCount = (group['proxies'] as List? ?? []).length;
    return ManagementGlassCard(
      title: context.proxyGroupLabel(name == 'AI 服务' ? '🧠 AI 服务' : name),
      titleTooltip: label,
      tag: managed ? context.tr('链路管理') : '${group['type']}',
      trailingText:
          managed ? context.tr('由链式节点管理') : context.tr('$memberCount 个成员'),
      muted: !enabled,
      onTap: editable && !managed ? onEdit : null,
      trailing: _ManagementRowControls(
        index: index,
        enabled: enabled,
        switchTooltip: context.tr(
          protected
              ? '$label 始终启用'
              : managed
                  ? '由链式节点管理'
                  : '$label 开关',
        ),
        onEnabledChanged:
            editable && !protected && !managed ? onEnabledChanged : null,
        showDragHandle: showDragHandle,
        draggable: editable,
        dragTooltip: context.tr('拖动排序'),
      ),
    );
  }
}

class _ManagementRowControls extends StatelessWidget {
  const _ManagementRowControls({
    required this.index,
    required this.enabled,
    required this.switchTooltip,
    required this.onEnabledChanged,
    required this.showDragHandle,
    required this.draggable,
    required this.dragTooltip,
  });

  final int index;
  final bool enabled;
  final String switchTooltip;
  final ValueChanged<bool>? onEnabledChanged;
  final bool showDragHandle;
  final bool draggable;
  final String dragTooltip;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ManagementCompactSwitch(
            value: enabled,
            tooltip: switchTooltip,
            onChanged: onEnabledChanged,
          ),
          if (showDragHandle)
            ReorderableDragStartListener(
              enabled: draggable,
              index: index,
              child: Tooltip(
                message: dragTooltip,
                child: SizedBox(
                  width: 34,
                  height: 28,
                  child: Icon(
                    Icons.drag_handle,
                    size: 19,
                    color: draggable
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : Theme.of(context).disabledColor,
                  ),
                ),
              ),
            ),
        ],
      );
}

const _ruleTypes = [
  'DOMAIN',
  'DOMAIN-SUFFIX',
  'DOMAIN-KEYWORD',
  'DOMAIN-REGEX',
  'GEOSITE',
  'GEOIP',
  'IP-CIDR',
  'IP-CIDR6',
  'SRC-IP-CIDR',
  'DST-PORT',
  'SRC-PORT',
  'PROCESS-NAME',
  'PROCESS-PATH',
  'RULE-SET',
  'NETWORK',
  'MATCH'
];

typedef _RuleDialogResult = ({
  String? text,
  String? providerName,
  String? providerOldName,
  Map<String, dynamic>? provider,
});

String? _formatRuleProviderRefHint(String content, String name) {
  final refs = countRuleProviderReferences(content, name);
  if (refs.total <= 1 && refs.dns == 0 && refs.subRules == 0) return null;
  final parts = <String>[
    if (refs.rules > 0) '${refs.rules} 条规则',
    if (refs.subRules > 0) '${refs.subRules} 条子规则',
    if (refs.dns > 0) '${refs.dns} 条 DNS 策略',
  ];
  return '该规则集当前被 ${parts.join('、')}引用，修改或改名将同步影响所有引用处。';
}

const _ghProxyPrefix = 'https://v6.gh-proxy.org/';

List<String> _ruleProviderDownloadProxyOptions(
  List<String> policies, {
  String? current,
}) {
  const excluded = {'REJECT', 'REJECT-DROP', 'PASS'};
  final seen = <String>{};
  final result = <String>[];
  void add(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || excluded.contains(trimmed.toUpperCase())) return;
    if (seen.add(trimmed)) result.add(trimmed);
  }

  if (policies.contains(defaultHttpProviderProxyGroup)) {
    add(defaultHttpProviderProxyGroup);
  }
  for (final policy in policies) {
    add(policy);
  }
  add('DIRECT');
  if (current != null &&
      current.trim().isNotEmpty &&
      seen.add(current.trim())) {
    result.add(current.trim());
  }
  return result;
}

String _defaultRuleProviderDownloadProxy(List<String> options) {
  if (options.contains(defaultHttpProviderProxyGroup)) {
    return defaultHttpProviderProxyGroup;
  }
  return options.first;
}

bool _isAcceleratedProviderUrl(String url) {
  final trimmed = url.trim();
  return trimmed.isEmpty || trimmed.startsWith(_ghProxyPrefix);
}

String _applyProviderDownloadSource(String url, bool accelerated) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (accelerated) {
    if (trimmed.startsWith(_ghProxyPrefix)) return trimmed;
    if (trimmed.startsWith('https://') || trimmed.startsWith('http://')) {
      return '$_ghProxyPrefix$trimmed';
    }
    return trimmed;
  }
  if (trimmed.startsWith(_ghProxyPrefix)) {
    return trimmed.substring(_ghProxyPrefix.length);
  }
  return trimmed;
}

Future<_RuleDialogResult?> _ruleDialog(BuildContext context, String content,
    String? initial, List<String> policies,
    {required bool canAddMatch}) async {
  final protectedMatch = initial != null && isMatchRule(initial);
  final parts = initial?.split(',') ?? [];
  var type = protectedMatch
      ? 'MATCH'
      : (parts.isEmpty ? 'DOMAIN-SUFFIX' : parts.first);
  final savedPolicy = protectedMatch && parts.length > 1
      ? parts[1].trim()
      : initial == null
          ? null
          : rulePolicy(initial);
  final missingPolicy = savedPolicy != null && !policies.contains(savedPolicy);
  var advanced = !protectedMatch &&
      (!_ruleTypes.contains(type) || parts.contains('src') || missingPolicy);
  if (advanced) type = 'DOMAIN-SUFFIX';
  var noResolve = parts.isNotEmpty && parts.last == 'no-resolve';
  var target = missingPolicy ? 'DIRECT' : savedPolicy ?? 'DIRECT';
  final existingProviders = configRuleProviders(content);
  final expression = TextEditingController(
      text: parts.length > 2 && !advanced ? parts[1] : '');
  final raw = TextEditingController(text: initial ?? '');

  final initialProviderName =
      !advanced && type == 'RULE-SET' && parts.length > 2
          ? parts[1].trim()
          : null;
  String? activeProviderKey = initialProviderName != null &&
          existingProviders.containsKey(initialProviderName)
      ? initialProviderName
      : null;
  var editingInitialProvider = activeProviderKey != null;
  Map<String, dynamic>? loadedProvider =
      activeProviderKey != null ? existingProviders[activeProviderKey] : null;
  var providerType = loadedProvider?['type'] as String? ?? 'http';
  if (!['http', 'file', 'inline'].contains(providerType)) {
    providerType = 'http';
  }
  var providerFormat = loadedProvider?['format'] as String? ??
      (loadedProvider == null ? 'mrs' : 'yaml');
  if (providerType == 'inline' && providerFormat == 'mrs') {
    providerFormat = 'yaml';
  }
  var providerBehavior = loadedProvider?['behavior'] as String? ?? 'domain';
  if (providerFormat == 'mrs' && providerBehavior == 'classical') {
    providerBehavior = 'domain';
  }
  final providerUrl =
      TextEditingController(text: '${loadedProvider?['url'] ?? ''}');
  var useAcceleratedDownload = _isAcceleratedProviderUrl(providerUrl.text);
  final providerInterval =
      TextEditingController(text: '${loadedProvider?['interval'] ?? 86400}');
  final providerPath =
      TextEditingController(text: '${loadedProvider?['path'] ?? ''}');
  final initialProxyText = '${loadedProvider?['proxy'] ?? ''}'.trim();
  final baseProxyOptions = _ruleProviderDownloadProxyOptions(
    policies,
    current: initialProxyText,
  );
  var providerProxy = initialProxyText.isNotEmpty
      ? initialProxyText
      : _defaultRuleProviderDownloadProxy(baseProxyOptions);
  final providerPayload = TextEditingController(
      text: (loadedProvider?['payload'] as List? ?? const []).join('\n'));

  void applyExistingProvider(String name) {
    final data = existingProviders[name];
    if (data == null) return;
    activeProviderKey = name;
    editingInitialProvider =
        initialProviderName != null && name == initialProviderName;
    loadedProvider = data;
    providerType = data['type'] as String? ?? 'http';
    if (!['http', 'file', 'inline'].contains(providerType)) {
      providerType = 'http';
    }
    providerFormat = data['format'] as String? ?? 'yaml';
    if (providerType == 'inline' && providerFormat == 'mrs') {
      providerFormat = 'yaml';
    }
    providerBehavior = data['behavior'] as String? ?? 'domain';
    if (providerFormat == 'mrs' && providerBehavior == 'classical') {
      providerBehavior = 'domain';
    }
    providerUrl.text = '${data['url'] ?? ''}';
    useAcceleratedDownload = _isAcceleratedProviderUrl(providerUrl.text);
    providerInterval.text = '${data['interval'] ?? 86400}';
    providerPath.text = '${data['path'] ?? ''}';
    final loadedProxy = '${data['proxy'] ?? ''}'.trim();
    providerProxy = loadedProxy.isNotEmpty
        ? loadedProxy
        : _defaultRuleProviderDownloadProxy(
            _ruleProviderDownloadProxyOptions(policies),
          );
    providerPayload.text = (data['payload'] as List? ?? const []).join('\n');
  }

  void resetNewProvider() {
    activeProviderKey = null;
    editingInitialProvider = false;
    loadedProvider = null;
    providerType = 'http';
    providerFormat = 'mrs';
    providerBehavior = 'domain';
    providerUrl.clear();
    useAcceleratedDownload = true;
    providerInterval.text = '86400';
    providerPath.clear();
    providerProxy = _defaultRuleProviderDownloadProxy(
      _ruleProviderDownloadProxyOptions(policies),
    );
    providerPayload.clear();
  }

  void syncProviderForTypedName(String value) {
    final trimmed = value.trim();
    if (existingProviders.containsKey(trimmed)) {
      if (trimmed != activeProviderKey) {
        applyExistingProvider(trimmed);
      }
    } else if (initialProviderName != null &&
        existingProviders.containsKey(initialProviderName)) {
      if (activeProviderKey != initialProviderName) {
        applyExistingProvider(initialProviderName);
      }
    } else if (activeProviderKey != null) {
      resetNewProvider();
    }
  }

  String? error;
  try {
    return await showDialog<_RuleDialogResult>(
        context: context,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (context) => StatefulBuilder(builder: (context, update) {
                  final allowed = ProxyEditAccess.allowed(context);
                  final isRuleSet = !advanced && type == 'RULE-SET';
                  final typedName = expression.text.trim();
                  final lookupName = existingProviders.containsKey(typedName)
                      ? typedName
                      : (editingInitialProvider &&
                              initialProviderName != null &&
                              existingProviders.containsKey(initialProviderName)
                          ? initialProviderName
                          : null);
                  final refHint = isRuleSet && lookupName != null
                      ? _formatRuleProviderRefHint(content, lookupName)
                      : null;
                  final formatOptions = providerType == 'inline'
                      ? const ['yaml', 'text']
                      : const ['mrs', 'yaml', 'text'];
                  if (!formatOptions.contains(providerFormat)) {
                    providerFormat = formatOptions.first;
                  }
                  final behaviorOptions = providerFormat == 'mrs'
                      ? const ['domain', 'ipcidr']
                      : const ['domain', 'ipcidr', 'classical'];
                  if (!behaviorOptions.contains(providerBehavior)) {
                    providerBehavior = 'domain';
                  }
                  final autoPathHint = defaultRuleProviderPath(
                      typedName.isEmpty ? 'example' : typedName,
                      providerFormat);
                  final colors = Theme.of(context).colorScheme;
                  return DialogTypography(
                      child: AlertDialog(
                    title: UiText(initial == null ? '新增规则' : '编辑规则',
                        style: pulseDialogTitleStyle(context)),
                    shape: pulseDialogShape(context, radius: 20),
                    content: SizedBox(
                        width: 420,
                        child: SingleChildScrollView(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                              SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: UiText('编辑完整单条规则',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium),
                                  value: advanced,
                                  onChanged: protectedMatch || !allowed
                                      ? null
                                      : (value) => update(() {
                                            advanced = value;
                                            if (!advanced &&
                                                type == 'RULE-SET') {
                                              syncProviderForTypedName(
                                                  expression.text);
                                            }
                                            error = null;
                                          })),
                              const SizedBox(height: 10),
                              if (advanced)
                                TextField(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    enabled: allowed,
                                    controller: raw,
                                    minLines: 2,
                                    maxLines: 6,
                                    decoration: managementFieldDecoration(
                                        context, 'Mihomo 规则'))
                              else ...[
                                DropdownButtonFormField<String>(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    value: type,
                                    isExpanded: true,
                                    decoration: managementFieldDecoration(
                                        context, '规则类型'),
                                    items: [
                                      for (final item in _ruleTypes)
                                        if (item != 'MATCH' ||
                                            canAddMatch ||
                                            protectedMatch)
                                          DropdownMenuItem(
                                              value: item,
                                              child: Text(item,
                                                  overflow:
                                                      TextOverflow.ellipsis))
                                    ],
                                    onChanged: protectedMatch || !allowed
                                        ? null
                                        : (value) => update(() {
                                              type = value!;
                                              if (type == 'RULE-SET') {
                                                syncProviderForTypedName(
                                                    expression.text);
                                              }
                                              error = null;
                                            })),
                                if (type != 'MATCH') ...[
                                  const SizedBox(height: 10),
                                  TextField(
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                      enabled: allowed,
                                      controller: expression,
                                      onChanged: type == 'RULE-SET'
                                          ? (value) => update(() {
                                                syncProviderForTypedName(value);
                                              })
                                          : null,
                                      decoration: managementFieldDecoration(
                                        context,
                                        type == 'RULE-SET' ? '规则集名称' : '匹配内容',
                                      ).copyWith(
                                        hintText: context.trOptional(
                                            type == 'RULE-SET'
                                                ? '输入新名称或点右侧选择已有规则集'
                                                : null),
                                        suffixIcon: type == 'RULE-SET' &&
                                                existingProviders.isNotEmpty
                                            ? PopupMenuButton<String>(
                                                enabled: allowed,
                                                tooltip: context.tr('选择已有规则集'),
                                                icon: const Icon(
                                                    Icons.arrow_drop_down),
                                                onSelected: (name) =>
                                                    update(() {
                                                  expression.text = name;
                                                  applyExistingProvider(name);
                                                  error = null;
                                                }),
                                                itemBuilder: (context) => [
                                                  for (final name
                                                      in existingProviders.keys)
                                                    PopupMenuItem(
                                                      value: name,
                                                      child: Text(name,
                                                          overflow: TextOverflow
                                                              .ellipsis),
                                                    ),
                                                ],
                                              )
                                            : null,
                                      )),
                                ],
                                const SizedBox(height: 10),
                                DropdownButtonFormField<String>(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    value: target,
                                    isExpanded: true,
                                    decoration: managementFieldDecoration(
                                        context, '目标策略'),
                                    items: [
                                      for (final policy in policies)
                                        DropdownMenuItem(
                                            value: policy,
                                            child: Text(
                                                context.proxyGroupLabel(policy),
                                                overflow:
                                                    TextOverflow.ellipsis))
                                    ],
                                    onChanged: !allowed
                                        ? null
                                        : (value) => target = value!),
                                if (['GEOIP', 'IP-CIDR', 'IP-CIDR6', 'RULE-SET']
                                    .contains(type))
                                  CheckboxListTile(
                                      contentPadding: EdgeInsets.zero,
                                      title: const UiText(
                                          '不触发 DNS 解析（no-resolve）'),
                                      value: noResolve,
                                      onChanged: !allowed
                                          ? null
                                          : (value) =>
                                              update(() => noResolve = value!)),
                                if (isRuleSet) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainerHighest
                                          .withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: colors.outlineVariant
                                            .withValues(alpha: 0.7),
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(Icons.folder_copy_outlined,
                                                size: 16,
                                                color: colors.primary),
                                            const SizedBox(width: 6),
                                            UiText('规则集配置',
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelLarge
                                                    ?.copyWith(
                                                        color: colors.primary)),
                                            if (providerType != 'http') ...[
                                              const Spacer(),
                                              UiText('来源：$providerType',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                          color: colors
                                                              .onSurfaceVariant)),
                                            ],
                                          ],
                                        ),
                                        if (refHint != null) ...[
                                          const SizedBox(height: 8),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10, vertical: 8),
                                            decoration: BoxDecoration(
                                              color: colors.secondaryContainer
                                                  .withValues(alpha: 0.55),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              refHint,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                      color: colors
                                                          .onSecondaryContainer),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: DropdownButtonFormField<
                                                  String>(
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium,
                                                value: providerFormat,
                                                isExpanded: true,
                                                decoration:
                                                    managementFieldDecoration(
                                                        context, '文件格式'),
                                                items: [
                                                  for (final item
                                                      in formatOptions)
                                                    DropdownMenuItem(
                                                        value: item,
                                                        child: Text(item))
                                                ],
                                                onChanged: !allowed
                                                    ? null
                                                    : (value) => update(() {
                                                          providerFormat =
                                                              value!;
                                                          if (providerFormat ==
                                                                  'mrs' &&
                                                              providerBehavior ==
                                                                  'classical') {
                                                            providerBehavior =
                                                                'domain';
                                                          }
                                                        }),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: DropdownButtonFormField<
                                                  String>(
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium,
                                                value: providerBehavior,
                                                isExpanded: true,
                                                decoration:
                                                    managementFieldDecoration(
                                                        context, '规则行为'),
                                                items: [
                                                  for (final item
                                                      in behaviorOptions)
                                                    DropdownMenuItem(
                                                        value: item,
                                                        child: Text(item))
                                                ],
                                                onChanged: !allowed
                                                    ? null
                                                    : (value) => update(() =>
                                                        providerBehavior =
                                                            value!),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (providerType == 'http') ...[
                                          const SizedBox(height: 10),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: DropdownButtonFormField<
                                                    bool>(
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodyMedium,
                                                  value: useAcceleratedDownload,
                                                  isExpanded: true,
                                                  decoration:
                                                      managementFieldDecoration(
                                                          context, '下载源'),
                                                  items: const [
                                                    DropdownMenuItem(
                                                      value: true,
                                                      child: UiText(
                                                        '加速下载',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                    DropdownMenuItem(
                                                      value: false,
                                                      child: UiText(
                                                        '官方直源',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                  ],
                                                  onChanged: !allowed
                                                      ? null
                                                      : (value) => update(() {
                                                            useAcceleratedDownload =
                                                                value ?? true;
                                                            final converted =
                                                                _applyProviderDownloadSource(
                                                              providerUrl.text,
                                                              useAcceleratedDownload,
                                                            );
                                                            if (converted !=
                                                                providerUrl
                                                                    .text) {
                                                              providerUrl.text =
                                                                  converted;
                                                            }
                                                          }),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: DropdownButtonFormField<
                                                    String>(
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .bodyMedium,
                                                  value: providerProxy,
                                                  isExpanded: true,
                                                  decoration:
                                                      managementFieldDecoration(
                                                          context, '下载策略'),
                                                  items: [
                                                    for (final option
                                                        in _ruleProviderDownloadProxyOptions(
                                                      policies,
                                                      current: providerProxy,
                                                    ))
                                                      DropdownMenuItem(
                                                        value: option,
                                                        child: Text(
                                                          context
                                                              .proxyGroupLabel(
                                                                  option),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                  ],
                                                  onChanged: !allowed
                                                      ? null
                                                      : (value) => update(() =>
                                                          providerProxy =
                                                              value!),
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          TextField(
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                              enabled: allowed,
                                              controller: providerUrl,
                                              onChanged: (value) {
                                                final trimmed = value.trim();
                                                if (trimmed.isEmpty) return;
                                                final nextAccelerated = trimmed
                                                    .startsWith(_ghProxyPrefix);
                                                if (nextAccelerated !=
                                                    useAcceleratedDownload) {
                                                  update(() =>
                                                      useAcceleratedDownload =
                                                          nextAccelerated);
                                                }
                                              },
                                              decoration: managementFieldDecoration(
                                                      context, '下载链接')
                                                  .copyWith(
                                                      hintText: useAcceleratedDownload
                                                          ? 'https://v6.gh-proxy.org/https://...'
                                                          : 'https://raw.githubusercontent.com/...')),
                                          const SizedBox(height: 10),
                                          TextField(
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                              enabled: allowed,
                                              controller: providerInterval,
                                              keyboardType:
                                                  TextInputType.number,
                                              decoration:
                                                  managementFieldDecoration(
                                                      context, '更新间隔（秒）')),
                                          const SizedBox(height: 10),
                                          TextField(
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                              enabled: allowed,
                                              controller: providerPath,
                                              decoration:
                                                  managementFieldDecoration(
                                                          context, '缓存路径（可选）')
                                                      .copyWith(
                                                          hintText:
                                                              autoPathHint)),
                                        ] else if (providerType == 'file') ...[
                                          const SizedBox(height: 10),
                                          TextField(
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                              enabled: allowed,
                                              controller: providerPath,
                                              decoration:
                                                  managementFieldDecoration(
                                                          context, '本地文件路径')
                                                      .copyWith(
                                                          hintText:
                                                              autoPathHint)),
                                        ] else if (providerType ==
                                            'inline') ...[
                                          const SizedBox(height: 10),
                                          TextField(
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium,
                                              enabled: allowed,
                                              controller: providerPayload,
                                              minLines: 3,
                                              maxLines: 6,
                                              keyboardType:
                                                  TextInputType.multiline,
                                              decoration:
                                                  managementFieldDecoration(
                                                      context, '内嵌规则（每行一条）')),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                              if (error != null) ...[
                                const SizedBox(height: 8),
                                UiText(error!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: colors.error)),
                              ],
                            ]))),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const UiText('取消'),
                      ),
                      if (initial != null && !protectedMatch)
                        TextButton(
                          style: TextButton.styleFrom(
                              foregroundColor:
                                  Theme.of(context).colorScheme.error),
                          onPressed: allowed
                              ? () => Navigator.pop(context, (
                                    text: null,
                                    providerName: null,
                                    providerOldName: null,
                                    provider: null,
                                  ))
                              : null,
                          child: const UiText('删除'),
                        ),
                      FilledButton(
                          onPressed: !allowed
                              ? null
                              : () {
                                  if (!advanced &&
                                      type != 'MATCH' &&
                                      expression.text.trim().isEmpty) {
                                    update(() => error = type == 'RULE-SET'
                                        ? '请填写规则集名称'
                                        : '请填写匹配内容');
                                    return;
                                  }
                                  if (isRuleSet) {
                                    final pName = expression.text.trim();
                                    if (RegExp(r'[,()\r\n]').hasMatch(pName)) {
                                      update(
                                          () => error = '名称不能为空，且不能包含逗号、括号或换行');
                                      return;
                                    }
                                    final isExistingTarget =
                                        existingProviders.containsKey(pName);
                                    final oldName = isExistingTarget
                                        ? pName
                                        : (editingInitialProvider &&
                                                initialProviderName != null &&
                                                existingProviders.containsKey(
                                                    initialProviderName)
                                            ? initialProviderName
                                            : null);
                                    final base = oldName != null
                                        ? existingProviders[oldName]
                                        : null;
                                    final nextProvider = <String, dynamic>{
                                      ...?base,
                                      'type': providerType,
                                      'behavior': providerBehavior,
                                      'format': providerFormat,
                                    };
                                    for (final key in [
                                      'url',
                                      'interval',
                                      'path',
                                      'proxy',
                                      'payload',
                                    ]) {
                                      nextProvider.remove(key);
                                    }
                                    if (providerType == 'http') {
                                      final rawUrl =
                                          _applyProviderDownloadSource(
                                        providerUrl.text,
                                        useAcceleratedDownload,
                                      );
                                      final uri = Uri.tryParse(rawUrl);
                                      if (uri == null ||
                                          !['http', 'https']
                                              .contains(uri.scheme) ||
                                          uri.host.isEmpty) {
                                        update(() =>
                                            error = '请输入有效的 HTTP / HTTPS 下载链接');
                                        return;
                                      }
                                      final intervalText =
                                          providerInterval.text.trim();
                                      final seconds = intervalText.isEmpty
                                          ? 86400
                                          : int.tryParse(intervalText);
                                      if (seconds == null || seconds < 0) {
                                        update(() => error = '更新间隔必须是非负整数');
                                        return;
                                      }
                                      nextProvider['url'] = rawUrl;
                                      nextProvider['interval'] = seconds;
                                      if (providerProxy.trim().isNotEmpty) {
                                        nextProvider['proxy'] =
                                            providerProxy.trim();
                                      }
                                      final pathText = providerPath.text.trim();
                                      if (pathText.isNotEmpty) {
                                        nextProvider['path'] = pathText;
                                      } else if (oldName == null) {
                                        nextProvider['path'] =
                                            defaultRuleProviderPath(
                                                pName, providerFormat);
                                      }
                                    } else if (providerType == 'file') {
                                      final pathText = providerPath.text.trim();
                                      if (pathText.isEmpty) {
                                        update(() => error = '请输入本地文件路径');
                                        return;
                                      }
                                      nextProvider['path'] = pathText;
                                    } else if (providerType == 'inline') {
                                      final lines = providerPayload.text
                                          .split('\n')
                                          .map((line) => line.trim())
                                          .where((line) => line.isNotEmpty)
                                          .toList();
                                      if (lines.isEmpty) {
                                        update(() => error = '请填写内嵌规则，每行一条');
                                        return;
                                      }
                                      nextProvider['payload'] = lines;
                                    }
                                    final nextPath = nextProvider['path'];
                                    if (nextPath is String &&
                                        nextPath.isNotEmpty &&
                                        existingProviders.entries.any((entry) =>
                                            entry.key != oldName &&
                                            entry.value['path'] == nextPath)) {
                                      update(() => error = '规则集文件路径已被使用');
                                      return;
                                    }
                                    final isRename =
                                        oldName != null && oldName != pName;
                                    final rule = [
                                      'RULE-SET',
                                      isRename ? oldName : pName,
                                      target,
                                      if (noResolve) 'no-resolve',
                                    ].join(',');
                                    Navigator.pop(context, (
                                      text: rule,
                                      providerName: pName,
                                      providerOldName: oldName,
                                      provider: nextProvider,
                                    ));
                                    return;
                                  }
                                  final rule = advanced
                                      ? raw.text.trim()
                                      : [
                                          type,
                                          if (type != 'MATCH')
                                            expression.text.trim(),
                                          target,
                                          if (noResolve &&
                                              ['GEOIP', 'IP-CIDR', 'IP-CIDR6']
                                                  .contains(type))
                                            'no-resolve'
                                        ].join(',');
                                  if (rule.isEmpty) {
                                    update(() => error = '请填写规则');
                                    return;
                                  }
                                  if (isMatchRule(rule) &&
                                      !protectedMatch &&
                                      !canAddMatch) {
                                    update(() => error = '只能添加一条 MATCH 兜底规则');
                                    return;
                                  }
                                  Navigator.pop(context, (
                                    text: rule,
                                    providerName: null,
                                    providerOldName: null,
                                    provider: null,
                                  ));
                                },
                          child: const UiText('保存'))
                    ],
                  ));
                })));
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expression.dispose();
    raw.dispose();
    providerUrl.dispose();
    providerInterval.dispose();
    providerPath.dispose();
    providerPayload.dispose();
  }
}

Future<({String? content})?> _groupDialog(
    BuildContext context, String content, Map<String, dynamic>? initial) async {
  final initialFilter =
      readSubscriptionFilters(content)[initial?['name']] ?? '';
  final initialIpFilter = readGroupIpFilters(content)[initial?['name']] ?? '';
  final initialPorts = readGroupFilterPorts(initialIpFilter);
  var ipFilter = initialPorts == null ? initialIpFilter : groupPortFilter;
  final ports = TextEditingController(text: initialPorts?.join(', '));
  final filter = TextEditingController(text: initialFilter);
  final name = TextEditingController(text: initial?['name'] as String? ?? '');
  final protectedName = isProtectedConfigGroup(initial?['name'] as String?);
  final health = GroupHealthSettings(initial);
  var type = initial?['type'] as String? ?? 'select';
  final types = {
    'select',
    'url-test',
    'fallback',
    'load-balance',
    if (initial != null) type
  };
  final selected = initial == null
      ? savedProxyNodeNames(content)
      : List<String>.from(initial['proxies'] as List? ?? []);
  if (selected.isEmpty) selected.add('DIRECT');
  final builtins = groupBuiltinPolicies(content, initial);
  var builtinPolicy = builtins.join('+');
  var upstream = initial?[groupChainUpstreamKey] as String?;
  var chainEnabled = upstream != null;
  final upstreamGroups = configGroups(content)
      .where((group) =>
          group['name'] != initial?['name'] &&
          group['name'] != 'GLOBAL' &&
          isConfigGroupEnabled(group))
      .map((group) => group['name'] as String)
      .toList();
  final upstreamNodes = savedProxyNodeNames(content);
  final upstreams = {...upstreamGroups, ...upstreamNodes};
  String? error;
  try {
    return await showDialog<({String? content})>(
        context: context,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (context) => StatefulBuilder(
                builder: (context, update) => DialogTypography(
                        child: AlertDialog(
                      title: UiText(initial == null ? '新增代理组' : '编辑代理组',
                          style: pulseDialogTitleStyle(context)),
                      shape: pulseDialogShape(context, radius: 20),
                      content: SizedBox(
                          width: 420,
                          child: SingleChildScrollView(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                TextFormField(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    controller: protectedName ? null : name,
                                    initialValue: protectedName
                                        ? context.proxyGroupLabel(name.text)
                                        : null,
                                    enabled: ProxyEditAccess.allowed(context) &&
                                        !isProtectedConfigGroup(
                                            initial?['name'] as String?),
                                    decoration: managementFieldDecoration(
                                        context, '名称')),
                                const SizedBox(height: 10),
                                DropdownButtonFormField<String>(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    value: type,
                                    decoration: managementFieldDecoration(
                                        context, '类型'),
                                    items: [
                                      for (final item in types)
                                        DropdownMenuItem(
                                            value: item,
                                            child: Text(item,
                                                overflow:
                                                    TextOverflow.ellipsis))
                                    ],
                                    onChanged: !ProxyEditAccess.allowed(context)
                                        ? null
                                        : (value) =>
                                            update(() => type = value!)),
                                GroupHealthFields(settings: health, type: type),
                                const SizedBox(height: 10),
                                DropdownButtonFormField<bool>(
                                  style: Theme.of(context).textTheme.bodyMedium,
                                  value: chainEnabled,
                                  decoration: managementFieldDecoration(
                                      context, '链式代理'),
                                  items: const [
                                    DropdownMenuItem(
                                        value: false, child: Text('off')),
                                    DropdownMenuItem(
                                        value: true, child: Text('on')),
                                  ],
                                  onChanged: !ProxyEditAccess.allowed(context)
                                      ? null
                                      : (value) => update(() {
                                            chainEnabled = value!;
                                            error = null;
                                          }),
                                ),
                                if (chainEnabled) ...[
                                  const SizedBox(height: 10),
                                  DropdownButtonFormField<String>(
                                    key: const ValueKey('group-chain-upstream'),
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    value: upstream,
                                    isExpanded: true,
                                    decoration: managementFieldDecoration(
                                        context, '前置代理'),
                                    hint: const UiText('请选择代理组或节点'),
                                    items: [
                                      if (upstream != null &&
                                          !upstreams.contains(upstream))
                                        DropdownMenuItem(
                                          value: upstream,
                                          enabled: false,
                                          child: UiText(
                                              '${context.proxyGroupLabel(upstream!)}（不可用）'),
                                        ),
                                      for (final (label, options) in [
                                        ('代理组', upstreamGroups),
                                        ('节点', upstreamNodes),
                                      ])
                                        if (options.isNotEmpty) ...[
                                          DropdownMenuItem(
                                            enabled: false,
                                            child: UiText(label,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .labelMedium),
                                          ),
                                          for (final option in options)
                                            DropdownMenuItem(
                                              value: option,
                                              child: Text(
                                                  context
                                                      .proxyGroupLabel(option),
                                                  overflow:
                                                      TextOverflow.ellipsis),
                                            ),
                                        ],
                                    ],
                                    onChanged: !ProxyEditAccess.allowed(context)
                                        ? null
                                        : (value) => update(() {
                                              upstream = value;
                                              error = null;
                                            }),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                DropdownButtonFormField<String>(
                                  key: const ValueKey('group-builtin-policy'),
                                  style: Theme.of(context).textTheme.bodyMedium,
                                  value: builtinPolicy,
                                  isExpanded: true,
                                  decoration: managementFieldDecoration(
                                      context, '内置策略'),
                                  items: const [
                                    DropdownMenuItem(
                                        value: '', child: Text('off')),
                                    DropdownMenuItem(
                                        value: 'DIRECT', child: Text('DIRECT')),
                                    DropdownMenuItem(
                                        value: 'REJECT', child: Text('REJECT')),
                                    DropdownMenuItem(
                                        value: 'DIRECT+REJECT',
                                        child: Text('DIRECT + REJECT')),
                                  ],
                                  onChanged: (value) =>
                                      update(() => builtinPolicy = value!),
                                ),
                                const SizedBox(height: 10),
                                DropdownButtonFormField<String>(
                                  style: Theme.of(context).textTheme.bodyMedium,
                                  value: ipFilter,
                                  isExpanded: true,
                                  decoration: managementFieldDecoration(
                                      context, 'IP 筛选'),
                                  items: [
                                    for (final option
                                        in groupIpFilterLabels.entries)
                                      DropdownMenuItem(
                                        value: option.key,
                                        child: Text(option.value,
                                            overflow: TextOverflow.ellipsis),
                                      ),
                                  ],
                                  onChanged: !ProxyEditAccess.allowed(context)
                                      ? null
                                      : (value) =>
                                          update(() => ipFilter = value!),
                                ),
                                if (ipFilter == groupPortFilter) ...[
                                  const SizedBox(height: 10),
                                  TextField(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    enabled: ProxyEditAccess.allowed(context),
                                    controller: ports,
                                    decoration: managementFieldDecoration(
                                        context, '1–65535'),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                TextField(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    enabled: ProxyEditAccess.allowed(context),
                                    controller: filter,
                                    minLines: 1,
                                    maxLines: 4,
                                    decoration: managementFieldDecoration(
                                        context, '正则表达式')),
                                const SizedBox(height: 10),
                                if (error != null)
                                  UiText(error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error)),
                                Container(
                                  constraints: BoxConstraints(
                                    maxHeight:
                                        (MediaQuery.sizeOf(context).height *
                                                0.32)
                                            .clamp(96.0, 240.0),
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .outlineVariant),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: ListView.builder(
                                    primary: false,
                                    shrinkWrap: true,
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 4),
                                    itemCount: selected.length,
                                    itemBuilder: (context, index) => ListTile(
                                      minTileHeight: 48,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              horizontal: 14),
                                      title: ScrollConfiguration(
                                        behavior:
                                            ScrollConfiguration.of(context)
                                                .copyWith(scrollbars: false),
                                        child: SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Text(selected[index],
                                              maxLines: 1,
                                              softWrap: false,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ]))),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const UiText('取消'),
                        ),
                        if (initial != null &&
                            !isProtectedConfigGroup(initial['name'] as String?))
                          TextButton(
                            style: TextButton.styleFrom(
                                foregroundColor:
                                    Theme.of(context).colorScheme.error),
                            onPressed: ProxyEditAccess.allowed(context)
                                ? () => Navigator.pop(context, (content: null))
                                : null,
                            child: const UiText('删除'),
                          ),
                        FilledButton(
                            onPressed: !ProxyEditAccess.allowed(context)
                                ? null
                                : () {
                                    final healthError = health.validate(type);
                                    if (name.text.trim().isEmpty) {
                                      update(() => error = '请填写名称');
                                      return;
                                    }
                                    if (healthError != null) {
                                      update(() => error = healthError);
                                      return;
                                    }
                                    if (chainEnabled &&
                                        !upstreams.contains(upstream)) {
                                      update(() => error = '请选择有效的前置代理');
                                      return;
                                    }
                                    final group = <String, dynamic>{
                                      ...?initial,
                                      'name': name.text.trim(),
                                      'type': type,
                                      'proxies': selected
                                    };
                                    if (chainEnabled) {
                                      group[groupChainUpstreamKey] = upstream;
                                    } else {
                                      group.remove(groupChainUpstreamKey);
                                    }
                                    health.apply(group, type);
                                    try {
                                      var selectedIpFilter = ipFilter;
                                      if (ipFilter == groupPortFilter) {
                                        final selectedPorts =
                                            parseGroupFilterPorts(ports.text);
                                        if (selectedPorts == null) {
                                          update(() => error =
                                              '请输入 1–65535 的端口号，多个端口用逗号分隔');
                                          return;
                                        }
                                        selectedIpFilter =
                                            '$groupPortFilter:${selectedPorts.join(',')}';
                                      }
                                      final next = updateConfigGroup(
                                          content, group,
                                          includeDirect: builtinPolicy
                                              .split('+')
                                              .contains('DIRECT'),
                                          includeReject: builtinPolicy
                                              .split('+')
                                              .contains('REJECT'),
                                          oldName: initial?['name'] as String?,
                                          ipFilter: selectedIpFilter ==
                                                  initialIpFilter
                                              ? null
                                              : selectedIpFilter,
                                          filter: initial != null &&
                                                  filter.text.trim() ==
                                                      initialFilter
                                              ? null
                                              : filter.text.trim());
                                      Navigator.pop(context, (content: next));
                                    } catch (failure) {
                                      update(() => error = failure.toString());
                                    }
                                  },
                            child: const UiText('保存'))
                      ],
                    )))));
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    filter.dispose();
    name.dispose();
    ports.dispose();
  }
}
