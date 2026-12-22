import 'dart:async';

import 'group_health_settings.dart';
import 'dialog_typography.dart';
import 'proxy_edit_access.dart';
import 'management_style.dart';
import 'add_action_button.dart';
// Keep these APIs compatible with the Flutter 3.32 CI toolchain.
// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'config_management.dart';
import 'config_rule.dart';
import 'proxy_chain.dart';
import 'subscription_filter.dart';
import 'group_ip_filter.dart';
import 'glass_style.dart';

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

  Widget? _restoreFooter({required bool editable}) {
    if (widget.loadDefaultConfig == null) return null;
    return Column(
      children: [
        const Divider(height: 12),
        TextButton(
          onPressed: editable && !_saving ? _restoreDefaults : null,
          child: Text(_restoreTitle),
        ),
      ],
    );
  }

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
          title: Text('$_restoreTitle？'),
          content: Text(widget.mode == ConfigManagementMode.rules
              ? '这会用默认规则替换当前列表中的规则、顺序和启用状态。'
              : '这会恢复默认代理组、顺序和启用状态，并保留链路代理组。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            DestructiveActionButton(
              onPressed: ProxyEditAccess.allowed(context)
                  ? () => Navigator.pop(context, true)
                  : null,
              child: const Text('恢复'),
            ),
          ],
        ),
      );

  Future<void> _rule([int? index]) async {
    final rules = managedConfigRules(_content);
    final initial = index == null ? null : rules[index];
    final result = await _ruleDialog(
      context,
      initial?.text,
      configPolicies(_content, enabledGroupsOnly: true),
      canAddMatch: !rules.any((rule) => rule.isMatch),
    );
    if (result == null || !mounted) return;
    final text = result.text;
    if (text == null) {
      if (index == null || rules[index].isMatch) return;
      rules.removeAt(index);
    } else if (index == null) {
      rules.add(ConfigRule(text));
    } else {
      rules[index] = ConfigRule(text, enabled: rules[index].enabled);
    }
    await _change(() => updateConfigRules(_content, rules));
  }

  Future<void> _setRuleEnabled(int index, bool enabled) => _change(() {
        final rules = managedConfigRules(_content);
        rules[index] = ConfigRule(rules[index].text, enabled: enabled);
        return updateConfigRules(_content, rules);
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
                  title: Text('删除 $name？'),
                  actions: [
                    DestructiveActionButton(
                        onPressed: !ProxyEditAccess.allowed(context)
                            ? null
                            : () => Navigator.pop(context, true),
                        child: const Text('删除'))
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
    final dragCardTheme =
        CardTheme.of(context).copyWith(shadowColor: Colors.transparent);
    Widget dragProxy(Widget child, int index, Animation<double> animation) =>
        CardTheme(data: dragCardTheme, child: child);
    return PopScope(
        canPop: !_saving,
        child: Scaffold(
          appBar: AppBar(
              title: Text(switch (mode) {
            ConfigManagementMode.rules => '规则管理',
            ConfigManagementMode.groups => '代理组管理',
          })),
          floatingActionButtonLocation: managementAddButtonLocation(context),
          floatingActionButton: AddActionButton(
              tooltip: mode == ConfigManagementMode.rules ? '新增规则' : '新增代理组',
              onPressed: !editable || _saving
                  ? null
                  : () =>
                      mode == ConfigManagementMode.rules ? _rule() : _group()),
          body: ManagementBody(
              child: Column(children: [
            if (_saving) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error))),
            if (mode == ConfigManagementMode.rules)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(
                  '${rules.length} 条规则 · ${rules.where((rule) => rule.enabled).length} 条启用 · 自上而下匹配',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (mode == ConfigManagementMode.groups)
              Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                    '${groups.length} 个代理组 · ${groups.where(isConfigGroupEnabled).length} 个启用',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  )),
            Expanded(
                child: AbsorbPointer(
                    absorbing: _saving,
                    child: mode == ConfigManagementMode.rules
                        ? ReorderableListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 168),
                            itemCount: rules.length,
                            footer: _restoreFooter(editable: editable),
                            buildDefaultDragHandles: false,
                            proxyDecorator: dragProxy,
                            onReorder: (oldIndex, newIndex) {
                              if (!editable ||
                                  _saving ||
                                  rules[oldIndex].isMatch) {
                                return;
                              }
                              if (newIndex > oldIndex) newIndex--;
                              if (rules.last.isMatch &&
                                  newIndex == rules.length - 1) {
                                newIndex--;
                              }
                              if (newIndex == oldIndex) return;
                              final reordered = [...rules];
                              reordered.insert(
                                  newIndex, reordered.removeAt(oldIndex));
                              _change(
                                  () => updateConfigRules(_content, reordered));
                            },
                            itemBuilder: (context, index) => _RuleRow(
                                  key: ValueKey('$index:${rules[index].text}'),
                                  rule: rules[index],
                                  index: index,
                                  editable: editable && !_saving,
                                  onEdit: () => _rule(index),
                                  onEnabledChanged: (enabled) =>
                                      _setRuleEnabled(index, enabled),
                                ))
                        : ReorderableListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 168),
                            itemCount: groups.length,
                            footer: _restoreFooter(editable: editable),
                            buildDefaultDragHandles: false,
                            proxyDecorator: dragProxy,
                            onReorder: (oldIndex, newIndex) {
                              if (!editable || _saving) return;
                              if (newIndex > oldIndex) newIndex--;
                              if (newIndex == oldIndex) return;
                              final names = [
                                for (final group in groups)
                                  group['name'] as String
                              ];
                              names.insert(newIndex, names.removeAt(oldIndex));
                              _change(
                                  () => reorderConfigGroups(_content, names));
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
                                onEdit: () => _group(group),
                                onEnabledChanged: (enabled) => _change(() =>
                                    setConfigGroupEnabled(
                                        _content, name, enabled)),
                              );
                            }))),
          ])),
        ));
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({
    super.key,
    required this.rule,
    required this.index,
    required this.editable,
    required this.onEdit,
    required this.onEnabledChanged,
  });

  final ConfigRule rule;
  final int index;
  final bool editable;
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
    final colors = Theme.of(context).colorScheme;
    final muted = colors.onSurfaceVariant.withValues(alpha: 0.75);
    final title = switch (rule.text) {
      'AND,((NETWORK,UDP),(DST-PORT,443),(NOT,((GEOSITE,CN)))),REJECT' =>
        '国外 UDP 443 拦截',
      'GEOSITE,category-ads-all,REJECT' => '广告过滤',
      _ when type == 'GEOSITE' && expression == 'category-ai-!cn' => '国外 AI 服务',
      _ when type == 'MATCH' => '匹配其余流量',
      _ => expression.isEmpty ? rule.text : expression,
    };
    final details = [
      type,
      if (policy.isNotEmpty) type == 'SUB-RULE' ? '子规则 $policy' : policy,
      ...parts.skip(policyIndex + 1).map((part) => part.trim()),
    ].join(' · ');
    return ManagementCard(
      compact: true,
      child: ListTile(
        minTileHeight: 64,
        enabled: editable,
        onTap: editable ? onEdit : null,
        title: Tooltip(
          message: rule.text,
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: rule.enabled ? null : TextStyle(color: muted),
          ),
        ),
        subtitle: Text(
          details,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: rule.enabled ? null : TextStyle(color: muted),
        ),
        trailing: _ManagementRowControls(
          index: index,
          enabled: rule.enabled,
          switchTooltip: rule.isMatch ? 'MATCH 兜底规则始终启用' : '规则 ${index + 1} 开关',
          onEnabledChanged: editable && !rule.isMatch ? onEnabledChanged : null,
          draggable: editable && !rule.isMatch,
          dragTooltip: rule.isMatch ? 'MATCH 兜底规则固定在末尾' : '拖动排序',
        ),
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
    required this.onEdit,
    required this.onEnabledChanged,
  });

  final Map<String, dynamic> group;
  final int index;
  final bool editable;
  final bool managed;
  final VoidCallback onEdit;
  final ValueChanged<bool> onEnabledChanged;

  @override
  Widget build(BuildContext context) {
    final name = group['name'] as String;
    final enabled = isConfigGroupEnabled(group);
    final protected = isProtectedConfigGroup(name);
    final style = enabled
        ? null
        : TextStyle(
            color: Theme.of(context)
                .colorScheme
                .onSurfaceVariant
                .withValues(alpha: 0.75),
          );
    return ManagementCard(
      compact: true,
      child: ListTile(
        minTileHeight: 64,
        enabled: editable && !managed,
        onTap: editable && !managed ? onEdit : null,
        title: Tooltip(
          message: name,
          child: Text(name == 'AI 服务' ? '🧠 AI 服务' : name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
        subtitle: Text(
          managed
              ? '由链式节点管理'
              : "${group['type']} · ${(group['proxies'] as List? ?? []).length} 个成员",
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
        trailing: _ManagementRowControls(
          index: index,
          enabled: enabled,
          switchTooltip: protected
              ? '$name 始终启用'
              : managed
                  ? '由链式节点管理'
                  : '$name 开关',
          onEnabledChanged:
              editable && !protected && !managed ? onEnabledChanged : null,
          draggable: editable,
          dragTooltip: '拖动排序',
        ),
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
    required this.draggable,
    required this.dragTooltip,
  });

  final int index;
  final bool enabled;
  final String switchTooltip;
  final ValueChanged<bool>? onEnabledChanged;
  final bool draggable;
  final String dragTooltip;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: switchTooltip,
            child: Switch(value: enabled, onChanged: onEnabledChanged),
          ),
          ReorderableDragStartListener(
            enabled: draggable,
            index: index,
            child: Tooltip(
              message: dragTooltip,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Icon(Icons.drag_handle,
                    size: 20,
                    color: draggable ? null : Theme.of(context).disabledColor),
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

Future<({String? text})?> _ruleDialog(
    BuildContext context, String? initial, List<String> policies,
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
  final expression = TextEditingController(
      text: parts.length > 2 && !advanced ? parts[1] : '');
  final raw = TextEditingController(text: initial ?? '');
  String? error;
  try {
    return await showDialog<({String? text})>(
        context: context,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (context) => StatefulBuilder(
                builder: (context, update) => DialogTypography(
                        child: AlertDialog(
                      title: Text(initial == null ? '新增规则' : '编辑规则',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 18)),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20)),
                      content: SizedBox(
                          width: 420,
                          child: SingleChildScrollView(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text('编辑完整单条规则',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium),
                                    value: advanced,
                                    onChanged: protectedMatch ||
                                            !ProxyEditAccess.allowed(context)
                                        ? null
                                        : (value) =>
                                            update(() => advanced = value)),
                                const SizedBox(height: 10),
                                if (advanced)
                                  TextField(
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                      enabled: ProxyEditAccess.allowed(context),
                                      controller: raw,
                                      minLines: 2,
                                      maxLines: 6,
                                      decoration: managementFieldDecoration(
                                          context, 'Mihomo 规则'))
                                else ...[
                                  DropdownButtonFormField<String>(
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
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
                                      onChanged: protectedMatch ||
                                              !ProxyEditAccess.allowed(context)
                                          ? null
                                          : (value) =>
                                              update(() => type = value!)),
                                  if (type != 'MATCH') ...[
                                    const SizedBox(height: 10),
                                    TextField(
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium,
                                        enabled:
                                            ProxyEditAccess.allowed(context),
                                        controller: expression,
                                        decoration: managementFieldDecoration(
                                            context, '匹配内容')),
                                  ],
                                  const SizedBox(height: 10),
                                  DropdownButtonFormField<String>(
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                      value: target,
                                      isExpanded: true,
                                      decoration: managementFieldDecoration(
                                          context, '目标策略'),
                                      items: [
                                        for (final policy in policies)
                                          DropdownMenuItem(
                                              value: policy,
                                              child: Text(policy,
                                                  overflow:
                                                      TextOverflow.ellipsis))
                                      ],
                                      onChanged:
                                          !ProxyEditAccess.allowed(context)
                                              ? null
                                              : (value) => target = value!),
                                  if ([
                                    'GEOIP',
                                    'IP-CIDR',
                                    'IP-CIDR6',
                                    'RULE-SET'
                                  ].contains(type))
                                    CheckboxListTile(
                                        title: const Text(
                                            '不触发 DNS 解析（no-resolve）'),
                                        value: noResolve,
                                        onChanged:
                                            !ProxyEditAccess.allowed(context)
                                                ? null
                                                : (value) => update(
                                                    () => noResolve = value!)),
                                ],
                                if (error != null)
                                  Text(error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error)),
                              ]))),
                      actions: [
                        if (initial != null) ...[
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('取消'),
                          ),
                          if (!protectedMatch)
                            TextButton(
                              style: TextButton.styleFrom(
                                  foregroundColor:
                                      Theme.of(context).colorScheme.error),
                              onPressed: ProxyEditAccess.allowed(context)
                                  ? () => Navigator.pop(context, (text: null))
                                  : null,
                              child: const Text('删除'),
                            ),
                        ],
                        FilledButton(
                            style: MiuixTheme.saveButtonStyle(context),
                            onPressed: !ProxyEditAccess.allowed(context)
                                ? null
                                : () {
                                    if (!advanced &&
                                        type != 'MATCH' &&
                                        expression.text.trim().isEmpty) {
                                      update(() => error = '请填写匹配内容');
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
                                                [
                                                  'GEOIP',
                                                  'IP-CIDR',
                                                  'IP-CIDR6',
                                                  'RULE-SET'
                                                ].contains(type))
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
                                    Navigator.pop(context, (text: rule));
                                  },
                            child: const Text('保存'))
                      ],
                    )))));
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expression.dispose();
    raw.dispose();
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
  String? error;
  try {
    return await showDialog<({String? content})>(
        context: context,
        builder: (_) => ProxyEditAccess.inherit(
            context,
            (context) => StatefulBuilder(
                builder: (context, update) => DialogTypography(
                        child: AlertDialog(
                      title: Text(initial == null ? '新增代理组' : '编辑代理组',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontSize: 18)),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20)),
                      content: SizedBox(
                          width: 420,
                          child: SingleChildScrollView(
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                TextField(
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                    controller: name,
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
                                DropdownButtonFormField<String>(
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
                                  Text(error!,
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
                          child: const Text('取消'),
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
                            child: const Text('删除'),
                          ),
                        FilledButton(
                            style: MiuixTheme.saveButtonStyle(context),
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
                                    final group = <String, dynamic>{
                                      ...?initial,
                                      'name': name.text.trim(),
                                      'type': type,
                                      'proxies': selected
                                    };
                                    for (final key in [
                                      'filter',
                                      'use',
                                      'include-all',
                                      'include-all-proxies',
                                      'include-all-providers',
                                      'empty-fallback'
                                    ]) {
                                      group.remove(key);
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
                                          filter: filter.text.trim());
                                      Navigator.pop(context, (content: next));
                                    } catch (failure) {
                                      update(() => error = failure.toString());
                                    }
                                  },
                            child: const Text('保存'))
                      ],
                    )))));
  } finally {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    filter.dispose();
    name.dispose();
    ports.dispose();
  }
}
