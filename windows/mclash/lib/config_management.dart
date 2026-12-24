import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';
import 'subscription_filter.dart';
import 'group_ip_filter.dart';
import 'proxy_chain.dart';
import 'config_rule.dart';
import 'rule_provider_management.dart';

const builtinPolicies = [
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'COMPATIBLE'
];

bool isProtectedConfigGroup(String? name) =>
    name == domesticGroup || name == foreignGroup;

const configGroupDefaultsVersionKey = 'mclash-default-groups-version';
const _configGroupDefaultsVersion = 2;
const _groupDisabledKey = 'mclash-disabled';

bool isDisabledDefaultGroup(Map group) =>
    hasOptionalDefaultGroupName(group['name']) &&
    group[_groupDisabledKey] == true;

bool isConfigGroupEnabled(Map group) =>
    isProtectedConfigGroup(group['name'] as String?) ||
    group[_groupDisabledKey] != true;

/// The version is part of the saved profile so deleted defaults stay deleted.
String addMissingDefaultConfigGroups(String content) {
  var groups = configGroups(content);
  final legacyIndex = groups.indexWhere((group) =>
      group['name'] == 'AI 服务' &&
      !isConfigGroupEnabled(group) &&
      usesOptionalDefaultMembers(group));
  if (legacyIndex >= 0 &&
      !configPolicies(content).contains(aiServiceGroup) &&
      !readProxyChainGroups(content).containsKey('AI 服务') &&
      !_configReferencesGroup(content, 'AI 服务', includeDisabledRules: true)) {
    final filters = readSubscriptionFilters(content);
    filters[aiServiceGroup] = filters.remove('AI 服务') ?? '';
    final editor = YamlEditor(content)
      ..update(['proxy-groups', legacyIndex, 'name'], aiServiceGroup);
    content = writeSubscriptionFilters(editor.toString(), filters);
    groups = configGroups(content);
  }
  final config = loadYaml(content) as YamlMap;
  final version = config[configGroupDefaultsVersionKey];
  if (version == 1) {
    content = _migrateDefaultMediaGroups(content);
    groups = configGroups(content);
  }
  final names = groups.map((group) => group['name']).toSet();
  final legacyFilters = {
    for (final group in groups.where(usesOptionalDefaultMembers))
      group['name'] as String,
  };
  if (legacyFilters.isNotEmpty) {
    content = applySubscriptionFilters(
        content, readSubscriptionFilters(content),
        onlyGroups: legacyFilters);
    groups = configGroups(content);
  }
  if (config.containsKey(configGroupDefaultsVersionKey) ||
      !names.containsAll([domesticGroup, foreignGroup])) {
    return content;
  }
  final policies = configPolicies(content).toSet();
  for (final name in optionalDefaultGroupNames) {
    if (!policies.contains(name) &&
        (name != aiServiceGroup || !policies.contains('AI 服务')) &&
        !legacyMediaGroupNames.entries
            .any((entry) => entry.value == name && names.contains(entry.key))) {
      groups.add({
        'name': name,
        'type': 'select',
        'proxies': savedProxyNodeNames(content),
        _groupDisabledKey: true,
      });
    }
  }
  final updated = (YamlEditor(content)
        ..update(['proxy-groups'], groups)
        ..update([configGroupDefaultsVersionKey], _configGroupDefaultsVersion))
      .toString();
  final filters = readSubscriptionFilters(content);
  for (final group in groups.skip(names.length)) {
    filters[group['name'] as String] = '';
  }
  return writeSubscriptionFilters(updated, filters);
}

List<Object?>? runtimeConfigGroups(Object? groups) {
  if (groups is! List ||
      !groups.any(
          (group) => group is Map && group.containsKey(_groupDisabledKey))) {
    return null;
  }
  return [
    for (final group in groups)
      if (group is! Map)
        group
      else if (isConfigGroupEnabled(group))
        _plain(group)..remove(_groupDisabledKey),
  ];
}

// A versioned migration keeps deliberately edited names and deleted groups intact.
String _migrateDefaultMediaGroups(String content) {
  final groups = configGroups(content);
  final policies = configPolicies(content).toSet();
  final filters = readSubscriptionFilters(content);
  final managed = readProxyChainGroups(content);
  final renames = <String, String>{};
  final editor = YamlEditor(content);
  for (final (index, group) in groups.indexed) {
    final oldName = group['name'] as String;
    final name = legacyMediaGroupNames[oldName];
    if (name == null ||
        policies.contains(name) ||
        managed.containsKey(oldName) ||
        !(usesOptionalDefaultMembers(group) ||
            (filters.containsKey(oldName) &&
                group['type'] == 'select' &&
                group.keys.every({'name', 'type', 'proxies', _groupDisabledKey}
                    .contains))) ||
        _configReferencesGroup(content, oldName, includeDisabledRules: true)) {
      continue;
    }
    editor.update(['proxy-groups', index, 'name'], name);
    renames[oldName] = name;
  }
  editor.update([configGroupDefaultsVersionKey], _configGroupDefaultsVersion);
  var result = editor.toString();
  if (renames.isEmpty) return result;

  Map<String, T> moveOptions<T>(Map<String, T> values) => {
        for (final entry in values.entries)
          (renames[entry.key] ?? entry.key): entry.value,
      };

  result = writeSubscriptionFilters(result, moveOptions(filters));
  final ipFilters = readGroupIpFilters(content);
  if (ipFilters.isNotEmpty) {
    result = writeGroupIpFilters(result, moveOptions(ipFilters));
  }
  final direct = readGroupDirectOptions(content);
  if (direct.isNotEmpty) {
    result = writeGroupDirectOptions(result, moveOptions(direct));
  }
  final reject = readGroupRejectOptions(content);
  if (reject.isNotEmpty) {
    result = writeGroupRejectOptions(result, moveOptions(reject));
  }
  return result;
}

const _configActionSections = {
  'addNode': 'proxies',
  'host': 'proxies',
  'prependProxy': 'proxies',
  'groups': 'proxy-groups',
  'rules': 'rules',
};

/// Follow the YAML section order; missing sections use the default order.
List<String> configActionOrder(String content) {
  final config = loadYaml(content);
  final sections = <String>{
    if (config is YamlMap)
      for (final key in config.keys)
        if (_configActionSections.containsValue(key)) key as String,
    ..._configActionSections.values,
  };
  return [
    for (final section in sections)
      for (final entry in _configActionSections.entries)
        if (entry.value == section) ...[
          entry.key,
          if (entry.key == 'rules') 'dns',
        ],
  ];
}

List<String> configPolicies(String content, {bool enabledGroupsOnly = false}) {
  final config = loadYaml(content) as YamlMap;
  return [
    ...builtinPolicies,
    for (final group in config['proxy-groups'] as List? ?? [])
      if (!enabledGroupsOnly || isConfigGroupEnabled(group))
        group['name'] as String,
    for (final node in config['proxies'] as List? ?? []) node['name'] as String
  ];
}

List<ConfigRule> configRuleEntries(String content) => [
      for (final rule in (loadYaml(content) as YamlMap)['rules'] as List? ?? [])
        ConfigRule.fromYaml(rule)
    ];

/// The first MATCH is the active fallback in older profiles with duplicates.
/// Present it last and normalize the stored order only when rules are saved.
List<ConfigRule> managedConfigRules(String content) {
  final rules = configRuleEntries(content);
  final matchIndex = rules.indexWhere((rule) => rule.isMatch);
  if (matchIndex < 0) return rules;
  final fallback = rules[matchIndex];
  return [...rules.where((rule) => !rule.isMatch), fallback];
}

List<String> configRules(String content) =>
    [for (final rule in configRuleEntries(content)) rule.text];

List<String> effectiveConfigRules(String content) => [
      for (final rule in configRuleEntries(content))
        if (rule.enabled) rule.text
    ];

dynamic _plain(dynamic value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key as String: _plain(entry.value)
    };
  }
  if (value is List) return [for (final item in value) _plain(item)];
  return value;
}

List<Map<String, dynamic>> configGroups(String content) => [
      for (final group
          in (loadYaml(content) as YamlMap)['proxy-groups'] as List? ?? [])
        _plain(group) as Map<String, dynamic>
    ];

/// Reorder existing groups without changing their settings or references.
String reorderConfigGroups(String content, List<String> names) {
  final groups = configGroups(content);
  final byName = {for (final group in groups) group['name'] as String: group};
  if (names.length != groups.length ||
      names.toSet().length != names.length ||
      names.any((name) => !byName.containsKey(name))) {
    throw const FormatException('代理组排序必须包含所有现有代理组且不能重复');
  }
  return (YamlEditor(content)
        ..update(['proxy-groups'], [for (final name in names) byName[name]!]))
      .toString();
}

int rulePolicyIndex(List<String> parts) {
  var index = parts.length - 1;
  while (index > 0 && ['no-resolve', 'src'].contains(parts[index].trim())) {
    index--;
  }
  return index;
}

String? rulePolicy(String rule) {
  final parts = rule.split(',');
  if (parts.first.trim() == 'SUB-RULE' || parts.length < 2) return null;
  return parts[rulePolicyIndex(parts)].trim();
}

String replaceRulePolicy(String rule, String oldName, String newName) {
  final parts = rule.split(',');
  if (parts.first.trim() == 'SUB-RULE') return rule;
  final index = rulePolicyIndex(parts);
  if (index > 0 && parts[index].trim() == oldName) parts[index] = newName;
  return parts.join(',');
}

String updateConfigRules(String content, List<ConfigRule> rules) {
  final fallbacks = rules.where((rule) => rule.isMatch).toList();
  if (fallbacks.length > 1) {
    throw const FormatException('只能添加一条 MATCH 兜底规则');
  }
  if (fallbacks.isEmpty &&
      configRuleEntries(content).any((rule) => rule.isMatch)) {
    throw const FormatException('MATCH 兜底规则不可删除');
  }
  final policies = configPolicies(content, enabledGroupsOnly: true).toSet();
  for (final rule in rules) {
    final parts = rule.text.split(',');
    if (parts.length < 2 || parts.any((part) => part.trim().isEmpty)) {
      throw const FormatException('规则格式无效');
    }
    final policyIndex = rule.isMatch ? 1 : rulePolicyIndex(parts);
    // SUB-RULE targets a sub-rule section rather than a proxy policy.
    if (rule.enabled &&
        parts.first.trim() != 'SUB-RULE' &&
        !policies.contains(parts[policyIndex].trim())) {
      throw const FormatException('规则目标不存在，请选择有效的节点或代理组');
    }
  }
  final editor = YamlEditor(content)
    ..update([
      'rules'
    ], [
      for (final rule in rules)
        if (!rule.isMatch) rule.toYaml(),
      for (final rule in fallbacks) rule.toYaml(),
    ]);
  return editor.toString();
}

String restoreDefaultConfigRules(String content, String template) {
  final defaults = configRuleEntries(template);
  if (!defaults.any((rule) => rule.isMatch)) {
    throw const FormatException('默认规则缺少 MATCH 兜底规则');
  }
  final policies = configPolicies(content).toSet();
  final missing = {
    for (final rule in defaults)
      if (rule.enabled)
        if (rulePolicy(rule.text) case final String policy)
          if (!policies.contains(policy)) policy,
  };
  if (missing.isNotEmpty) {
    throw FormatException('当前配置缺少默认规则使用的策略：${missing.join('、')}');
  }
  var result = updateConfigRules(content, defaults);
  final defaultProviders = configRuleProviders(template);
  if (defaultProviders.isEmpty) return result;
  final currentProviders = configRuleProviders(result);
  final parsed = loadYaml(result);
  final needed = referencedRuleProvidersInConfigMap(
    parsed,
    includeDisabledRules: false,
  );
  final merged = Map<String, Map<String, dynamic>>.from(currentProviders);
  var changed = false;
  for (final entry in defaultProviders.entries) {
    final name = entry.key;
    final existing = merged[name];
    if (existing == null) {
      final copy = Map<String, dynamic>.from(entry.value);
      if (needed.contains(name)) {
        copy.remove(ruleProviderDisabledKey);
      } else if (!isConfigRuleProviderEnabled(copy)) {
        copy[ruleProviderDisabledKey] = true;
      }
      merged[name] = copy;
      changed = true;
    } else if (needed.contains(name) &&
        !isConfigRuleProviderEnabled(existing)) {
      merged[name] = Map<String, dynamic>.from(existing)
        ..remove(ruleProviderDisabledKey);
      changed = true;
    } else if (!needed.contains(name) &&
        !isConfigRuleProviderEnabled(entry.value) &&
        isConfigRuleProviderEnabled(existing) &&
        !isRuleProviderReferencedInConfig(result, name,
            includeDisabledRules: false)) {
      merged[name] = Map<String, dynamic>.from(existing)
        ..[ruleProviderDisabledKey] = true;
      changed = true;
    }
  }
  if (!changed) return result;
  return (YamlEditor(result)..update(['rule-providers'], merged)).toString();
}

void _validateGraph(String content) {
  final config = loadYaml(content) as YamlMap;
  final graph = <String, List<String>>{
    for (final group in configGroups(content))
      group['name'] as String:
          List<String>.from(group['proxies'] as List? ?? []),
    for (final node in config['proxies'] as List? ?? [])
      if (node['dialer-proxy'] is String)
        node['name'] as String: [node['dialer-proxy'] as String],
  };
  final active = <String>{}, complete = <String>{};
  void visit(String name) {
    if (active.contains(name)) throw const FormatException('代理组或链路形成循环');
    if (!complete.add(name)) return;
    active.add(name);
    for (final child in graph[name] ?? <String>[]) {
      visit(child);
    }
    active.remove(name);
  }

  for (final name in graph.keys) {
    visit(name);
  }
}

String updateConfigGroup(String content, Map<String, dynamic> group,
    {String? oldName,
    String? filter,
    String? ipFilter,
    bool? includeDirect,
    bool? includeReject}) {
  final name = (group['name'] as String).trim();
  if (isProtectedConfigGroup(oldName) && name != oldName) {
    throw const FormatException('国内和国外代理组的名称不可修改');
  }
  if (name.isEmpty || name.contains(',') || name.contains('\n')) {
    throw const FormatException('代理组名称不能为空，也不能包含逗号或换行');
  }
  if (readProxyChainGroups(content).containsKey(oldName)) {
    throw const FormatException('链路代理组由链式节点管理');
  }
  final policies = configPolicies(content).where((value) => value != oldName);
  if (policies.contains(name) || name == 'GLOBAL') {
    throw const FormatException('名称与已有节点或代理组冲突');
  }
  final groups = configGroups(content);
  final index = groups.indexWhere((item) => item['name'] == oldName);
  final members = index >= 0
      ? List<String>.from(groups[index]['proxies'] as List? ?? [])
      : savedProxyNodeNames(content);
  if (members.isEmpty) members.add('DIRECT');
  if (group['proxies'] is List) {
    final requested = List<String>.from(group['proxies'] as List);
    if (requested.length != members.length ||
        requested
            .asMap()
            .entries
            .any((entry) => entry.value != members[entry.key])) {
      throw const FormatException('代理组成员只能通过节点匹配正则修改');
    }
  }
  if (members.contains(name) ||
      members.contains(oldName) ||
      members.any((member) => !configPolicies(content).contains(member))) {
    throw const FormatException('代理组成员无效');
  }
  if (includeDirect != null) {
    members.removeWhere((member) => member == 'DIRECT');
    if (includeDirect) members.insert(0, 'DIRECT');
  }
  if (includeReject != null) {
    members.removeWhere((member) => member == 'REJECT');
    if (includeReject) {
      members.insert(members.contains('DIRECT') ? 1 : 0, 'REJECT');
    }
  }
  if ((includeDirect != null || includeReject != null) &&
      members.isEmpty &&
      filter == null &&
      ipFilter == null) {
    throw const FormatException('代理组没有节点，请调整正则表达式或添加内置策略');
  }
  final updated = {...group, 'name': name, 'proxies': members};
  if (index < 0) {
    groups.add(updated);
  } else {
    groups[index] = updated;
  }
  final editor = YamlEditor(content);
  if (oldName != null && oldName != name) {
    for (final item in groups) {
      if (item['proxies'] is List) {
        item['proxies'] = [
          for (final member in item['proxies'])
            member == oldName ? name : member
        ];
      }
    }
    editor.update([
      'rules'
    ], [
      for (final rule in configRuleEntries(content))
        ConfigRule(replaceRulePolicy(rule.text, oldName, name),
                enabled: rule.enabled)
            .toYaml()
    ]);
    final subRules = (loadYaml(content) as YamlMap)['sub-rules'] as Map? ?? {};
    for (final entry in subRules.entries) {
      editor.update([
        'sub-rules',
        entry.key
      ], [
        for (final rule in entry.value as List)
          replaceRulePolicy(rule as String, oldName, name)
      ]);
    }
    final nodes = (loadYaml(content) as YamlMap)['proxies'] as List? ?? [];
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i]['dialer-proxy'] == oldName) {
        editor.update(['proxies', i, 'dialer-proxy'], name);
      }
    }
  }
  editor.update(['proxy-groups'], groups);
  final filters = readSubscriptionFilters(content);
  if (oldName != null && oldName != name && filters.containsKey(oldName)) {
    filters[name] = filters.remove(oldName)!;
  }
  if (index < 0) filters[name] = '';
  var result = writeSubscriptionFilters(editor.toString(), filters);
  final directOptions = readGroupDirectOptions(content);
  if (oldName != null &&
      oldName != name &&
      directOptions.containsKey(oldName)) {
    directOptions[name] = directOptions.remove(oldName)!;
  }
  if (includeDirect != null) directOptions[name] = includeDirect;
  if (directOptions.isNotEmpty) {
    result = writeGroupDirectOptions(result, directOptions);
  }
  final rejectOptions = readGroupRejectOptions(content);
  if (oldName != null &&
      oldName != name &&
      rejectOptions.containsKey(oldName)) {
    rejectOptions[name] = rejectOptions.remove(oldName)!;
  }
  if (includeReject != null) rejectOptions[name] = includeReject;
  if (rejectOptions.isNotEmpty) {
    result = writeGroupRejectOptions(result, rejectOptions);
  }
  final ipFilters = readGroupIpFilters(content);
  final previousIpFilter = oldName == null ? null : ipFilters.remove(oldName);
  final nextIpFilter = ipFilter ?? previousIpFilter;
  if (nextIpFilter != null && isActiveGroupIpFilter(nextIpFilter)) {
    ipFilters[name] = nextIpFilter;
  }
  if (ipFilters.isNotEmpty || content.contains(groupIpFilterPrefix)) {
    result = writeGroupIpFilters(result, ipFilters);
  }
  if (filter != null || ipFilter != null) {
    result =
        editSubscriptionFilter(result, name, filter ?? filters[name] ?? '');
  }
  _validateGraph(result);
  return result;
}

bool _configReferencesGroup(String content, String name,
    {required bool includeDisabledRules}) {
  final config = loadYaml(content) as YamlMap;
  final subRules = config['sub-rules'] as Map? ?? {};
  final dns = config['dns'];
  bool dnsUsesGroup(Object? value) {
    if (value is List) return value.any(dnsUsesGroup);
    if (value is Map) return value.values.any(dnsUsesGroup);
    if (value is! String || !value.contains('#')) return false;
    return value.split('#').last.split('&').first == name;
  }

  return configGroups(content).any((group) =>
          group['name'] != name &&
          ((group['proxies'] as List? ?? []).contains(name) ||
              group['dialer-proxy'] == name)) ||
      (config['proxies'] as List? ?? [])
          .any((node) => node['dialer-proxy'] == name) ||
      (config['proxy-providers'] as Map? ?? {})
          .values
          .any((provider) => provider is Map && provider['proxy'] == name) ||
      (config['rule-providers'] as Map? ?? {})
          .values
          .any((provider) => provider is Map && provider['proxy'] == name) ||
      (config['listeners'] as List? ?? [])
          .any((listener) => listener is Map && listener['proxy'] == name) ||
      dnsUsesGroup(dns) ||
      [
        if (includeDisabledRules)
          ...configRules(content)
        else
          ...effectiveConfigRules(content),
        for (final rules in subRules.values) ...List<String>.from(rules as List)
      ].any((rule) => rulePolicy(rule) == name);
}

String setConfigGroupEnabled(String content, String name, bool enabled) {
  if (isProtectedConfigGroup(name)) {
    throw const FormatException('国内和国外代理组始终启用');
  }
  if (readProxyChainGroups(content).containsKey(name)) {
    throw const FormatException('链路代理组由链式节点管理');
  }
  final groups = configGroups(content);
  final group = groups.firstWhere((group) => group['name'] == name);
  if (isConfigGroupEnabled(group) == enabled) return content;
  if (!enabled &&
      _configReferencesGroup(content, name, includeDisabledRules: false)) {
    throw const FormatException('此组仍被规则、DNS、其他代理组或链路引用，请先修改引用');
  }
  if (enabled) {
    group.remove(_groupDisabledKey);
  } else {
    group[_groupDisabledKey] = true;
  }
  return (YamlEditor(content)..update(['proxy-groups'], groups)).toString();
}

String restoreDefaultConfigGroups(String content, String template) {
  final managed = readProxyChainGroups(content).keys.toSet();
  final current = configGroups(content);
  final nodes = savedProxyNodeNames(content).toSet();
  final defaults = configGroups(template)
      .where((group) =>
          !nodes.contains(group['name']) || !isDisabledDefaultGroup(group))
      .toList();
  final defaultNames = defaults.map((group) => group['name'] as String).toSet();
  if (!defaultNames.containsAll([domesticGroup, foreignGroup])) {
    throw const FormatException('默认配置缺少国内或国外代理组');
  }
  final conflicts = defaultNames
      .where((name) => nodes.contains(name) || managed.contains(name));
  if (conflicts.isNotEmpty) {
    throw FormatException('默认代理组名称与现有节点或链路冲突：${conflicts.join('、')}');
  }
  if (nodes.isEmpty) {
    for (final group in defaults) {
      if ((group['proxies'] as List? ?? []).isEmpty) {
        group['proxies'] = ['DIRECT'];
      }
    }
  }

  final nextGroups = [
    ...defaults,
    ...current.where((group) => managed.contains(group['name'])),
  ];
  final byName = {for (final group in nextGroups) group['name']: group};
  var result = (YamlEditor(content)
        ..update(['proxy-groups'], nextGroups)
        ..update([configGroupDefaultsVersionKey], _configGroupDefaultsVersion))
      .toString();

  for (final group in current) {
    final name = group['name'] as String;
    final next = byName[name];
    if (next == null &&
        _configReferencesGroup(result, name, includeDisabledRules: true)) {
      throw FormatException('无法恢复默认代理组：$name 仍被当前配置引用');
    }
    if (next != null &&
        isConfigGroupEnabled(group) &&
        !isConfigGroupEnabled(next) &&
        _configReferencesGroup(result, name, includeDisabledRules: false)) {
      throw FormatException('无法恢复默认代理组：$name 仍被当前配置引用');
    }
  }

  final filters = readSubscriptionFilters(template)
    ..addAll(readSubscriptionFilters(content)
      ..removeWhere((name, _) => !managed.contains(name)))
    ..removeWhere((name, _) => !byName.containsKey(name));
  final ipFilters = readGroupIpFilters(template)
    ..addAll(readGroupIpFilters(content)
      ..removeWhere((name, _) => !managed.contains(name)));
  final direct = readGroupDirectOptions(template)
    ..addAll(readGroupDirectOptions(content)
      ..removeWhere((name, _) => !managed.contains(name)));
  final reject = readGroupRejectOptions(template)
    ..addAll(readGroupRejectOptions(content)
      ..removeWhere((name, _) => !managed.contains(name)));
  result = writeGroupIpFilters(result, ipFilters);
  if (result.contains(groupDirectPrefix) || direct.isNotEmpty) {
    result = writeGroupDirectOptions(result, direct);
  }
  if (result.contains(groupRejectPrefix) || reject.isNotEmpty) {
    result = writeGroupRejectOptions(result, reject);
  }
  result = nodes.isEmpty
      ? writeSubscriptionFilters(result, filters)
      : applySubscriptionFilters(result, filters, onlyGroups: defaultNames);
  _validateGraph(result);
  return result;
}

String deleteConfigGroup(String content, String name) {
  if (isProtectedConfigGroup(name)) {
    throw const FormatException('国内和国外代理组不可删除');
  }
  if (readProxyChainGroups(content).containsKey(name)) {
    throw const FormatException('链路代理组由链式节点管理');
  }
  if (_configReferencesGroup(content, name, includeDisabledRules: true)) {
    throw const FormatException('此组仍被规则、其他代理组或链路引用，请先修改引用');
  }
  final groups = configGroups(content);
  final editor = YamlEditor(content)
    ..update(['proxy-groups'],
        groups.where((group) => group['name'] != name).toList());
  final result = writeSubscriptionFilters(
      writeGroupIpFilters(
          editor.toString(), readGroupIpFilters(content)..remove(name)),
      readSubscriptionFilters(content)..remove(name));
  final withReject = content.contains(groupRejectPrefix)
      ? writeGroupRejectOptions(
          result, readGroupRejectOptions(content)..remove(name))
      : result;
  return content.contains(groupDirectPrefix)
      ? writeGroupDirectOptions(
          withReject, readGroupDirectOptions(content)..remove(name))
      : withReject;
}

/// Match visible profile metadata to the same actions used by the config menu.
String orderRuntimeMetadata(String content, {String? profileContent}) {
  final source = profileContent ?? content;
  final actions = configActionOrder(source);
  final sets = readProxyChainSets(source);
  final lines =
      runtimeProxyChainComments(content, profileContent: source).split('\n');
  String? action(String line) {
    if (line.startsWith('# Mclash 手动节点: ')) return 'addNode';
    if (line.startsWith('# Mclash HTTP/WS Host: ')) return 'host';
    if (line.startsWith(frontChainPrefix)) return 'prependProxy';
    if (line.startsWith(backChainPrefix)) return 'prependProxy';
    if (line.startsWith(numberedChainPrefix)) {
      final id = line.substring(numberedChainPrefix.length).split(':').first;
      return sets[id]?.containsKey('back') == true
          ? 'prependProxy'
          : 'prependProxy';
    }
    if (line.startsWith('# Mclash 节点链路: ')) return 'prependProxy';
    if (line.startsWith('# Mclash 链路代理组: ')) return 'groups';
    if (line.startsWith(groupIpFilterPrefix) ||
        line.startsWith(groupFilterPrefix)) {
      return 'groups';
    }
    return null;
  }

  final metadata = [
    for (var index = 0; index < lines.length; index++)
      if (lines[index].startsWith('# Mclash '))
        (index, lines[index].trimRight())
  ];
  num rank(String line) {
    if (line.startsWith(groupFilterPrefix)) {
      return actions.indexOf('groups') + 0.1;
    }
    if (line.startsWith(backChainPrefix)) {
      return actions.indexOf("prependProxy") + 0.5;
    }
    final value = action(line);
    return value == null ? actions.length : actions.indexOf(value);
  }

  int chainId(String line) {
    final prefix = proxyChainCommentPrefix(line);
    if (prefix == null) return 0;
    final id = line.substring(prefix.length).split(':').first;
    return int.tryParse(id) ?? 0;
  }

  metadata.sort((a, b) {
    final byAction = rank(a.$2).compareTo(rank(b.$2));
    if (byAction != 0) return byAction;
    final byId = chainId(a.$2).compareTo(chainId(b.$2));
    return byId != 0 ? byId : a.$1.compareTo(b.$1);
  });
  final body = lines.where((line) => !line.startsWith('# Mclash ')).join('\n');
  return '${metadata.map((entry) => '${entry.$2}\n').join()}$body';
}
