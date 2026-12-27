import 'yaml_paths.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';
import 'subscription_filter.dart';
import 'config_management.dart'
    show
        rulePolicy,
        replaceRulePolicy,
        configRuleEntries,
        isDisabledDefaultGroup,
        validateConfigGroupChains;
import 'config_rule.dart';
import 'subscription_host.dart';
import 'node_link.dart';
import 'proxy_chain.dart';
import 'group_proxy_chain.dart' show groupChainUpstreamKey;

Object? _plainSubscriptionValue(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries)
        entry.key: _plainSubscriptionValue(entry.value)
    };
  }
  if (value is List) return value.map(_plainSubscriptionValue).toList();
  return value;
}

const _superscriptDigits = '⁰¹²³⁴⁵⁶⁷⁸⁹';

String _airportNodeName(String name, int index, int count) {
  if (count == 1) return name;
  final number = (index + 1)
      .toString()
      .split('')
      .map((digit) => _superscriptDigits[int.parse(digit)])
      .join();
  return '$number^$name';
}

(int, String)? _previousAirportNode(String name, int count) {
  if (count == 1) return (0, name);
  final caret = name.indexOf('^');
  if (caret > 0) {
    final digits =
        name.substring(0, caret).split('').map(_superscriptDigits.indexOf);
    if (digits.every((digit) => digit >= 0)) {
      final number = int.tryParse(digits.join());
      if (number != null && number >= 1 && number <= count) {
        return (number - 1, name.substring(caret + 1));
      }
    }
  }
  final dash = name.indexOf('-');
  final number = dash > 0 ? int.tryParse(name.substring(0, dash)) : null;
  return number != null && number >= 1 && number <= count
      ? (number - 1, name.substring(dash + 1))
      : null;
}

String _migrateAirportReferences(String content, List downloaded,
    List<String> previousLinks, List<String> links) {
  if (previousLinks.isEmpty || links.isEmpty) return content;
  final previous = loadYaml(content) as YamlMap;
  final manual = readManualNodeNames(content).toSet();
  final nodes = previous['proxies'] as List? ?? [];
  final incoming = {for (final node in downloaded) node['name']};
  final indexes = {for (var i = 0; i < links.length; i++) links[i]: i};
  final renames = <String, String>{};
  for (final node in nodes) {
    final name = node['name'] as String;
    if (manual.contains(name)) continue;
    final origin = _previousAirportNode(name, previousLinks.length);
    if (origin == null) continue;
    final index = indexes[previousLinks[origin.$1]];
    if (index == null) continue;
    final target = _airportNodeName(origin.$2, index, links.length);
    if (target != name &&
        incoming.contains(target) &&
        !manual.contains(target)) {
      renames[name] = target;
    }
  }
  if (renames.isEmpty) return content;

  final editor = YamlEditor(content);
  void updateReferences(String section, List items) {
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      for (final field in [
        'dialer-proxy',
        if (section == 'proxies') 'name' else groupChainUpstreamKey,
      ]) {
        final value = renames[item[field]];
        if (value != null) editor.update([section, i, field], value);
      }
      final members = item['proxies'];
      if (section == 'proxy-groups' &&
          members is List &&
          members.any(renames.containsKey)) {
        editor.update([section, i, 'proxies'],
            [for (final member in members) renames[member] ?? member]);
      }
    }
  }

  void updateRules(List<Object> path, Object? rules) {
    if (rules is! List) return;
    for (var i = 0; i < rules.length; i++) {
      final entry = rules[i];
      final rule = entry is String ? entry : disabledRuleText(entry);
      if (rule == null) continue;
      final policy = rulePolicy(rule);
      final updated = renames[policy];
      if (policy != null && updated != null) {
        editor.update(
            [...path, i],
            ConfigRule(replaceRulePolicy(rule, policy, updated),
                    enabled: entry is String)
                .toYaml());
      }
    }
  }

  updateReferences('proxies', nodes);
  updateReferences('proxy-groups', previous['proxy-groups'] as List? ?? []);
  updateRules(['rules'], previous['rules']);
  final subRules = previous['sub-rules'];
  if (subRules is Map) {
    for (final entry in subRules.entries) {
      updateRules(['sub-rules', entry.key as String], entry.value);
    }
  }
  return renameProxyChainNodes(editor.toString(), renames);
}

/// Extracts only nodes, drops source-group dialers, and remaps batch node references.
String mergeSubscriptionSources(List<String> sources) {
  if (sources.isEmpty) throw const FormatException('请输入订阅链接');
  final batches = <List<Map<String, dynamic>>>[];
  for (var i = 0; i < sources.length; i++) {
    final source = loadYaml(sources[i]);
    final proxies = source is Map ? source['proxies'] : null;
    if (proxies is! List || proxies.isEmpty) {
      throw FormatException('第 ${i + 1} 个订阅没有可内置的 proxies 节点');
    }
    final batch = <Map<String, dynamic>>[];
    for (final node in proxies) {
      if (node is! Map ||
          node['name'] is! String ||
          (node['name'] as String).trim().isEmpty ||
          node['type'] is! String) {
        throw FormatException('第 ${i + 1} 个订阅节点缺少名称或类型');
      }
      batch
          .add(Map<String, dynamic>.from(_plainSubscriptionValue(node) as Map));
    }
    if (batch.map((node) => node['name']).toSet().length != batch.length) {
      throw FormatException('第 ${i + 1} 个订阅节点名称重复');
    }
    final nodeNames = batch.map((node) => node['name']).toSet();
    final groups = source is Map ? source['proxy-groups'] : null;
    final groupNames = groups is List
        ? groups.whereType<Map>().map((group) => group['name']).toSet()
        : <Object?>{};
    for (final node in batch) {
      final upstream = node['dialer-proxy'];
      if (groupNames.contains(upstream) && !nodeNames.contains(upstream)) {
        node.remove('dialer-proxy');
      }
    }
    batches.add(batch);
  }
  final merged = <Map<String, dynamic>>[];
  for (var i = 0; i < batches.length; i++) {
    final renamed = {
      for (final node in batches[i])
        node['name'] as String:
            _airportNodeName(node['name'] as String, i, sources.length)
    };
    for (final node in batches[i]) {
      node['name'] = renamed[node['name']];
      final upstream = node['dialer-proxy'];
      if (renamed.containsKey(upstream)) {
        node['dialer-proxy'] = renamed[upstream];
      }
    }
    merged.addAll(batches[i]);
  }
  return (YamlEditor('')..update([], {'proxies': merged})).toString();
}

/// Refreshes nodes while retaining user routing and proxy groups.
String buildSubscriptionConfig(String template, String subscription,
    {String? previousConfig,
    List<String> previousLinks = const [],
    List<String> links = const [],
    bool retainExistingNodes = false}) {
  final source = loadYaml(mergeSubscriptionSources([subscription]));
  final downloaded = source is YamlMap ? source['proxies'] : null;
  if (downloaded is! YamlList || downloaded.isEmpty) {
    throw const FormatException(
      '订阅没有可内置的 proxies 节点，请使用包含节点的 Mihomo 订阅',
    );
  }
  if (previousConfig != null) {
    if (retainExistingNodes) {
      final existingNodes =
          (loadYaml(previousConfig) as YamlMap)['proxies'] as List? ?? const [];
      previousConfig = writeManualNodeNames(previousConfig, [
        for (final node in existingNodes) node['name'] as String,
      ]);
    }
    previousConfig = _migrateAirportReferences(
        previousConfig, downloaded, previousLinks, links);
  }
  final nodes = mergeManualNodes(downloaded, previousConfig);
  final names = <String>[];
  for (final node in nodes) {
    if (node is! YamlMap ||
        node['name'] is! String ||
        (node['name'] as String).trim().isEmpty ||
        node['type'] is! String) {
      throw const FormatException('订阅节点缺少名称或类型');
    }
    names.add(node['name'] as String);
  }
  if (names.toSet().length != names.length) {
    throw const FormatException('订阅节点名称重复');
  }
  if (previousConfig != null) {
    final previous = loadYaml(previousConfig) as YamlMap;
    final missing = {
      for (final node in previous['proxies'] as List? ?? [])
        node['name'] as String
    }..removeAll(names);
    final subRules = previous['sub-rules'] as Map? ?? {};
    for (final rule in [
      for (final rule in configRuleEntries(previousConfig))
        if (rule.enabled) rule.text,
      for (final rules in subRules.values) ...List<String>.from(rules as List)
    ]) {
      final target = rulePolicy(rule);
      if (missing.contains(target)) {
        throw FormatException('节点 $target 已从订阅移除，但仍被规则引用，请先修改规则；原配置已保留');
      }
    }
  }
  final configContent = previousConfig ?? template;
  final config = loadYaml(configContent) as YamlMap;
  final originalGroups = config['proxy-groups'] as List? ?? const [];
  final groups = previousConfig != null
      ? originalGroups
      : originalGroups
          .where((group) =>
              !names.contains(group['name']) || !isDisabledDefaultGroup(group))
          .toList();
  final reserved = <String>{
    'DIRECT',
    'REJECT',
    'REJECT-DROP',
    'PASS',
    'COMPATIBLE',
    'GLOBAL',
    for (final group in groups) group['name'] as String,
  };
  if (names.any(reserved.contains)) {
    throw const FormatException('订阅节点名称与默认策略冲突');
  }
  final editor = YamlEditor(configContent);
  final hasLocalProviders =
      previousConfig != null && config['proxy-providers'] is Map;
  if (!hasLocalProviders && config.containsKey('proxy-providers')) {
    editor.remove(['proxy-providers']);
  }
  if (groups.length != originalGroups.length) {
    editor.update(['proxy-groups'], _plainSubscriptionValue(groups));
  }
  editor.update(['proxies'], nodes);
  final filters = readSubscriptionFilters(configContent)
    ..removeWhere((name, _) => !groups.any((group) => group['name'] == name));
  for (var i = 0; i < groups.length; i++) {
    final group = groups[i] as YamlMap;
    final usesProviders = hasLocalProviders &&
        ((group['use'] as List?)?.isNotEmpty == true ||
            group['include-all'] == true ||
            group['include-all-providers'] == true);
    if (usesProviders) {
      filters.remove(group['name']);
    } else if (group.containsKey('use')) {
      editor.remove(['proxy-groups', i, 'use']);
    }
    final selected = (group['proxies'] as List? ?? [])
        .where((name) => names.contains(name) || reserved.contains(name))
        .toList();
    if (!usesProviders || group.containsKey('proxies')) {
      editor.update(
          ['proxy-groups', i, 'proxies'],
          selected.isEmpty &&
                  !usesProviders &&
                  !filters.containsKey(group['name'])
              ? ['DIRECT']
              : selected);
    }
  }
  final filtered = applySubscriptionFilters(editor.toString(), filters);
  final host = readSubscriptionHost(previousConfig ?? template);
  final result = restoreManualNodes(
      applySavedProxyChains(
          writeManualNodeNames(
              filtered, readManualNodeNames(previousConfig ?? '')),
          previousConfig ?? ''),
      previousConfig);
  final updated = normalizeYamlPaths(host.isEmpty
      ? writeSubscriptionHostComment(result, host)
      : editSubscriptionHost(result, host));
  validateConfigGroupChains(updated);
  return updated;
}
