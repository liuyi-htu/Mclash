import 'dart:convert';

import 'yaml_paths.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';
import 'subscription_filter.dart';
import 'single_page_categories.dart'
    show
        readSubscriptionSourceLinks,
        subscriptionNodeOrigin,
        subscriptionSourcesPrefix;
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
const subscriptionNodeRawNamesPrefix = '# Mclash 订阅节点原名: ';
const _builtInPolicies = <String>{
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'COMPATIBLE',
  'GLOBAL',
};

enum SubscriptionCacheStatus { missing, empty, valid, corrupted, readError }

class SubscriptionCacheRead {
  const SubscriptionCacheRead(this.status, [this.sources = const {}]);
  final SubscriptionCacheStatus status;
  final Map<String, String> sources;
}

class SubscriptionSourceResolution {
  const SubscriptionSourceResolution.resolved(this.links)
      : isAmbiguous = false,
        message = null;
  const SubscriptionSourceResolution.ambiguous(this.message)
      : isAmbiguous = true,
        links = const [];

  final bool isAmbiguous;
  final List<String> links;
  final String? message;
}

class _DisambiguatedAssignment {
  const _DisambiguatedAssignment(
      this.targetName, this.rawName, this.disambiguated);
  final String targetName;
  final String rawName;
  final bool disambiguated;
}

String _airportNodeName(String name, int index, int count) {
  if (count == 1) return name;
  final number = (index + 1)
      .toString()
      .split('')
      .map((digit) => _superscriptDigits[int.parse(digit)])
      .join();
  return '$number^$name';
}

Map<String, String> parseSubscriptionSourcesJsonStrict(String raw) {
  final text = raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
  if (text.trim().isEmpty) {
    throw const FormatException('Empty subscription cache');
  }
  final decoded = jsonDecode(text);
  if (decoded is! Map) {
    throw const FormatException('Subscription cache must be a JSON object');
  }
  final result = <String, String>{};
  for (final entry in decoded.entries) {
    final key = entry.key;
    final value = entry.value;
    if (key is! String || key.trim().isEmpty || value is! String) {
      throw const FormatException('Invalid subscription cache entry');
    }
    result[key] = value;
  }
  return result;
}

Map<String, String> readSubscriptionNodeRawNames(String? content) {
  if (content == null || content.trim().isEmpty) return const {};
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  for (final line in clean.split('\n')) {
    if (!line.startsWith(subscriptionNodeRawNamesPrefix)) continue;
    try {
      return parseSubscriptionSourcesJsonStrict(
          line.substring(subscriptionNodeRawNamesPrefix.length));
    } on FormatException {
      return const {};
    } on TypeError {
      return const {};
    }
  }
  return const {};
}

String writeSubscriptionNodeRawNames(
    String content, Map<String, String> rawNames) {
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  final lines = clean
      .split('\n')
      .where((line) => !line.startsWith(subscriptionNodeRawNamesPrefix))
      .toList();
  if (rawNames.isEmpty) return lines.join('\n');
  var headerEnd = lines.indexWhere(
      (line) => !line.trimLeft().startsWith('#') && line.trim().isNotEmpty);
  if (headerEnd < 0) headerEnd = lines.length;
  lines.insert(
      headerEnd, '$subscriptionNodeRawNamesPrefix${jsonEncode(rawNames)}');
  return lines.join('\n');
}

List<_DisambiguatedAssignment> _allocateUniqueNames(
  List<(String canonical, String rawName)> entries,
  Set<String> blocked,
) {
  final claimed = <String>{};
  final assigned = List<_DisambiguatedAssignment?>.filled(entries.length, null);
  for (var i = 0; i < entries.length; i++) {
    final (canonical, rawName) = entries[i];
    if (!blocked.contains(canonical) && !claimed.contains(canonical)) {
      claimed.add(canonical);
      assigned[i] = _DisambiguatedAssignment(canonical, rawName, false);
    }
  }
  for (var i = 0; i < entries.length; i++) {
    if (assigned[i] != null) continue;
    final (canonical, rawName) = entries[i];
    var suffix = 2;
    var candidate = '$canonical ($suffix)';
    while (blocked.contains(candidate) || claimed.contains(candidate)) {
      suffix++;
      candidate = '$canonical ($suffix)';
    }
    claimed.add(candidate);
    assigned[i] = _DisambiguatedAssignment(candidate, rawName, true);
  }
  return [for (final item in assigned) item!];
}

bool _hasModernSuperscriptMultiPrefix(String name) {
  final caret = name.indexOf('^');
  if (caret <= 0) return false;
  final digits = name
      .substring(0, caret)
      .split('')
      .map(_superscriptDigits.indexOf)
      .toList();
  if (digits.isEmpty || digits.any((d) => d < 0)) return false;
  final number = int.tryParse(digits.join());
  return number != null && number >= 2;
}

SubscriptionSourceResolution resolveSubscriptionSources(
  String? content,
  SubscriptionCacheRead cache,
  List<String> profileLinks, {
  Map<String, String> infos = const {},
  Map<String, String> websites = const {},
}) {
  if (content == null || content.trim().isEmpty) {
    return const SubscriptionSourceResolution.resolved([]);
  }
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  dynamic parsed;
  try {
    parsed = loadYaml(clean);
  } catch (_) {
    return const SubscriptionSourceResolution.ambiguous(
      '配置文件格式无效，无法确认节点来源；原配置已保留',
    );
  }
  if (parsed is! YamlMap) {
    return const SubscriptionSourceResolution.ambiguous(
      '配置文件格式无效，无法确认节点来源；原配置已保留',
    );
  }
  var manual = const <String>{};
  try {
    manual = readManualNodeNames(clean).toSet();
  } catch (_) {
    manual = const <String>{};
  }
  final nonManual = <String>[
    for (final raw in parsed['proxies'] as List? ?? const [])
      if (raw is Map && raw['name'] is String && !manual.contains(raw['name']))
        raw['name'] as String,
  ];
  if (nonManual.isEmpty) {
    return const SubscriptionSourceResolution.resolved([]);
  }
  bool matchesCount(int count) {
    if (count <= 0) return false;
    if (count == 1) return true;
    return nonManual
        .every((name) => subscriptionNodeOrigin(name, count) != null);
  }

  final embedded = readSubscriptionSourceLinks(clean);
  if (embedded != null && matchesCount(embedded.length)) {
    return SubscriptionSourceResolution.resolved(embedded);
  }
  if (cache.status == SubscriptionCacheStatus.valid &&
      matchesCount(cache.sources.length)) {
    return SubscriptionSourceResolution.resolved(cache.sources.keys.toList());
  }
  if (cache.status == SubscriptionCacheStatus.corrupted ||
      cache.status == SubscriptionCacheStatus.readError) {
    return const SubscriptionSourceResolution.ambiguous(
      '订阅缓存已损坏或无法读取，无法确认节点来源；请先更新全部订阅以重建缓存，原配置已保留',
    );
  }
  if (profileLinks.length == 1) {
    if (nonManual.any(_hasModernSuperscriptMultiPrefix)) {
      return const SubscriptionSourceResolution.ambiguous(
        '无法确认现有节点的订阅来源，请先更新全部订阅后再操作；原配置已保留',
      );
    }
    return SubscriptionSourceResolution.resolved(profileLinks);
  }
  if (profileLinks.length >= 2) {
    final matchedIndices = <int>[];
    for (final name in nonManual) {
      final origin = subscriptionNodeOrigin(name, profileLinks.length);
      if (origin != null) matchedIndices.add(origin.$1);
    }
    if (matchedIndices.length == nonManual.length &&
        matchedIndices.toSet().length == profileLinks.length) {
      return SubscriptionSourceResolution.resolved(profileLinks);
    }
    final probeCount = profileLinks.length > 99 ? profileLinks.length : 99;
    final anyPrefixed = nonManual
        .any((name) => subscriptionNodeOrigin(name, probeCount) != null);
    if (!anyPrefixed) {
      final known = <String>{
        for (final k in infos.keys)
          if (profileLinks.contains(k)) k,
        for (final k in websites.keys)
          if (profileLinks.contains(k)) k,
      };
      if (known.length == 1) {
        return SubscriptionSourceResolution.resolved([known.single]);
      }
    }
  }
  return const SubscriptionSourceResolution.ambiguous(
    '无法确认现有节点的订阅来源，请先更新全部订阅后再操作；原配置已保留',
  );
}

String _migrateAirportReferences(
  String content,
  Map<(int, String), String> incomingByOrigin,
  List<String> previousLinks,
  List<String> links,
) {
  if (previousLinks.isEmpty || links.isEmpty) return content;
  final previous = loadYaml(content) as YamlMap;
  final manual = readManualNodeNames(content).toSet();
  final savedRawNames = readSubscriptionNodeRawNames(content);
  final nodes = previous['proxies'] as List? ?? [];
  final indexes = {for (var i = 0; i < links.length; i++) links[i]: i};
  // A reused display name must not transfer a rule to another source.
  final incomingNames = incomingByOrigin.values.toSet();
  final reused = <String>{};
  final renames = <String, String>{};
  for (final node in nodes) {
    final name = node['name'] as String;
    if (manual.contains(name)) continue;
    final origin = subscriptionNodeOrigin(name, previousLinks.length);
    if (origin == null) continue;
    final index = indexes[previousLinks[origin.$1]];
    final rawName = savedRawNames[name] ?? origin.$2;
    final target = index == null ? null : incomingByOrigin[(index, rawName)];
    if (target == null && incomingNames.contains(name)) {
      reused.add(name);
    } else if (target != null && target != name && !manual.contains(target)) {
      renames[name] = target;
    }
  }
  if (renames.isEmpty && reused.isEmpty) return content;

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
      if (reused.contains(policy)) {
        throw FormatException('规则引用的原节点 $policy 已移除，同名节点来源已变化，请先修改规则；原配置已保留');
      }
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

// Keep existing local nodes independent of later source ordering and cache state.
String markLocalNodes(String content) {
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  final names = savedProxyNodeNames(clean);
  return names.isEmpty ? content : writeManualNodeNames(clean, names);
}

String writeSubscriptionSourceLinks(String content, List<String> links) {
  if (links.isEmpty) return content;
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  final lines = clean
      .split('\n')
      .where((line) => !line.startsWith(subscriptionSourcesPrefix))
      .toList();
  var headerEnd = lines.indexWhere(
      (line) => !line.trimLeft().startsWith('#') && line.trim().isNotEmpty);
  if (headerEnd < 0) headerEnd = lines.length;
  lines.insert(headerEnd, '$subscriptionSourcesPrefix${jsonEncode(links)}');
  return lines.join('\n');
}

/// Renames airport-prefixed nodes and all references in-place when airport
/// cards are reordered without requiring a network subscription refresh.
String reorderAirportConfig(
  String content,
  List<String> previousLinks,
  List<String> nextLinks,
) {
  if (previousLinks.isEmpty || previousLinks.length != nextLinks.length) {
    return content;
  }
  if (previousLinks.join('\n') == nextLinks.join('\n')) {
    final existing = readSubscriptionSourceLinks(content);
    if (existing != null && existing.join('\n') == nextLinks.join('\n')) {
      return content;
    }
    return writeSubscriptionSourceLinks(content, nextLinks);
  }
  final parsed = loadYaml(content);
  if (parsed is! YamlMap) {
    throw const FormatException('配置内容无效，无法调整机场顺序；原配置已保留');
  }
  final nodes = parsed['proxies'] as List? ?? const [];
  if (nodes.isEmpty) return writeSubscriptionSourceLinks(content, nextLinks);
  final manual = readManualNodeNames(content).toSet();
  final savedRawNames = readSubscriptionNodeRawNames(content);
  final groups = parsed['proxy-groups'] as List? ?? const [];
  final groupNames = <String>{
    for (final group in groups)
      if (group is Map && group['name'] is String) group['name'] as String,
  };
  final blocked = <String>{...manual, ..._builtInPolicies, ...groupNames};
  final indexes = {for (var i = 0; i < nextLinks.length; i++) nextLinks[i]: i};

  final subEntries = <({
    String oldName,
    String rawName,
    int newBucket,
    int originalPos,
    String canonical,
  })>[];
  final buckets = <String, int>{};
  for (var pos = 0; pos < nodes.length; pos++) {
    final raw = nodes[pos];
    if (raw is! Map) continue;
    final name = raw['name'];
    if (name is! String || manual.contains(name)) continue;
    final origin = subscriptionNodeOrigin(name, previousLinks.length);
    if (origin == null) {
      throw const FormatException('无法确认节点归属，请先更新全部订阅后再调整机场顺序；原配置已保留');
    }
    final newIndex = indexes[previousLinks[origin.$1]];
    if (newIndex == null) {
      throw const FormatException('无法确认节点归属，请先更新全部订阅后再调整机场顺序；原配置已保留');
    }
    final rawName = savedRawNames[name] ?? origin.$2;
    final canonical = _airportNodeName(rawName, newIndex, nextLinks.length);
    buckets[name] = newIndex;
    subEntries.add((
      oldName: name,
      rawName: rawName,
      newBucket: newIndex,
      originalPos: pos,
      canonical: canonical,
    ));
  }
  if (subEntries.isEmpty) {
    return writeSubscriptionSourceLinks(content, nextLinks);
  }

  final orderedSubs = [...subEntries]..sort((a, b) {
      final byBucket = a.newBucket.compareTo(b.newBucket);
      return byBucket != 0 ? byBucket : a.originalPos.compareTo(b.originalPos);
    });
  final assignments = _allocateUniqueNames(
    [for (final entry in orderedSubs) (entry.canonical, entry.rawName)],
    blocked,
  );
  final renames = <String, String>{};
  final nextRawNames = <String, String>{};
  final finalNamesCheck = <String>{};
  for (final raw in nodes) {
    if (raw is! Map) continue;
    final name = raw['name'];
    if (name is String && manual.contains(name)) {
      if (!finalNamesCheck.add(name)) {
        throw const FormatException('手动节点名称重复，无法调整机场顺序；原配置已保留');
      }
    }
  }
  for (var i = 0; i < orderedSubs.length; i++) {
    final entry = orderedSubs[i];
    final assignment = assignments[i];
    if (blocked.contains(assignment.targetName) ||
        !finalNamesCheck.add(assignment.targetName)) {
      throw const FormatException('节点重命名冲突，无法安全调整机场顺序；原配置已保留');
    }
    if (assignment.targetName != entry.oldName) {
      renames[entry.oldName] = assignment.targetName;
    }
    if (assignment.disambiguated) {
      nextRawNames[assignment.targetName] = assignment.rawName;
    }
  }

  final editor = YamlEditor(content);
  final manualNodes = <Map<String, dynamic>>[];
  final airportBuckets =
      List.generate(nextLinks.length, (_) => <Map<String, dynamic>>[]);
  for (final raw in nodes) {
    if (raw is! Map) continue;
    final plain =
        Map<String, dynamic>.from(_plainSubscriptionValue(raw) as Map);
    final name = plain['name'] as String?;
    if (name == null) continue;
    final upstream = plain['dialer-proxy'];
    if (upstream is String && renames.containsKey(upstream)) {
      plain['dialer-proxy'] = renames[upstream];
    }
    if (manual.contains(name)) {
      manualNodes.add(plain);
    } else {
      plain['name'] = renames[name] ?? name;
      airportBuckets[buckets[name]!].add(plain);
    }
  }
  editor.update(
    ['proxies'],
    [...manualNodes, for (final bucket in airportBuckets) ...bucket],
  );

  for (var i = 0; i < groups.length; i++) {
    final item = groups[i];
    if (item is! Map) continue;
    for (final field in ['dialer-proxy', groupChainUpstreamKey]) {
      final value = renames[item[field]];
      if (value != null) editor.update(['proxy-groups', i, field], value);
    }
    final members = item['proxies'];
    if (members is List &&
        members.any((m) => renames.containsKey(m) || buckets.containsKey(m))) {
      final updated = [for (final member in members) renames[member] ?? member];
      final slots = <int>[];
      final bucketed = <(int bucket, int order, Object? value)>[];
      for (var k = 0; k < members.length; k++) {
        final rawMember = members[k];
        final bucket = rawMember is String ? buckets[rawMember] : null;
        if (bucket != null) {
          slots.add(k);
          bucketed.add((bucket, k, updated[k]));
        }
      }
      if (slots.length > 1) {
        bucketed.sort((a, b) {
          final byBucket = a.$1.compareTo(b.$1);
          return byBucket != 0 ? byBucket : a.$2.compareTo(b.$2);
        });
        for (var k = 0; k < slots.length; k++) {
          updated[slots[k]] = bucketed[k].$3;
        }
      }
      editor.update(['proxy-groups', i, 'proxies'], updated);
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
              .toYaml(),
        );
      }
    }
  }

  updateRules(['rules'], parsed['rules']);
  final subRules = parsed['sub-rules'];
  if (subRules is Map) {
    for (final entry in subRules.entries) {
      updateRules(['sub-rules', entry.key as String], entry.value);
    }
  }
  final result = writeSubscriptionNodeRawNames(
    writeSubscriptionSourceLinks(
      renameProxyChainNodes(editor.toString(), renames),
      nextLinks,
    ),
    nextRawNames,
  );
  validateProxyChains(result);
  validateConfigGroupChains(result);
  return result;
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
  // An empty cache can also belong to an already refreshed subscription.
  if (previousConfig != null &&
      retainExistingNodes &&
      readSubscriptionSourceLinks(previousConfig) == null) {
    final existingNodes =
        (loadYaml(previousConfig) as YamlMap)['proxies'] as List? ?? const [];
    previousConfig = writeManualNodeNames(previousConfig, [
      for (final node in existingNodes) node['name'] as String,
    ]);
  }
  final manualSet = previousConfig == null
      ? const <String>{}
      : readManualNodeNames(previousConfig).toSet();
  final baseDoc = loadYaml(previousConfig ?? template) as YamlMap;
  final baseGroups = baseDoc['proxy-groups'] as List? ?? const [];
  final downloadedRawNames = <String>[
    for (final node in downloaded)
      if (node is Map && node['name'] is String) node['name'] as String,
  ];
  final earlyReserved = <String>{
    ..._builtInPolicies,
    for (final group in baseGroups)
      if (group is Map &&
          group['name'] is String &&
          (previousConfig != null ||
              !downloadedRawNames.contains(group['name']) ||
              !isDisabledDefaultGroup(group)))
        group['name'] as String,
  };
  if (downloadedRawNames.any(earlyReserved.contains)) {
    throw const FormatException('订阅节点名称与默认策略冲突');
  }

  final sourceCount = links.isEmpty ? 1 : links.length;
  final downloadedMaps = <Map<String, dynamic>>[];
  final origins = <(int, String)>[];
  for (final raw in downloaded) {
    if (raw is! Map ||
        raw['name'] is! String ||
        (raw['name'] as String).trim().isEmpty ||
        raw['type'] is! String) {
      throw const FormatException('订阅节点缺少名称或类型');
    }
    final plain =
        Map<String, dynamic>.from(_plainSubscriptionValue(raw) as Map);
    final name = plain['name'] as String;
    downloadedMaps.add(plain);
    origins.add(sourceCount <= 1
        ? (0, name)
        : (subscriptionNodeOrigin(name, sourceCount) ?? (0, name)));
  }
  final assignments = _allocateUniqueNames(
    [
      for (var i = 0; i < downloadedMaps.length; i++)
        (downloadedMaps[i]['name'] as String, origins[i].$2),
    ],
    {...manualSet, ...earlyReserved},
  );
  final downloadedBatchRenames = <String, String>{};
  final incomingByOrigin = <(int, String), String>{};
  final nextRawNames = <String, String>{};
  for (var i = 0; i < downloadedMaps.length; i++) {
    final originalName = downloadedMaps[i]['name'] as String;
    final assignment = assignments[i];
    if (assignment.targetName != originalName) {
      downloadedBatchRenames[originalName] = assignment.targetName;
    }
    incomingByOrigin[(origins[i].$1, origins[i].$2)] = assignment.targetName;
    if (assignment.disambiguated) {
      nextRawNames[assignment.targetName] = assignment.rawName;
    }
  }
  for (var i = 0; i < downloadedMaps.length; i++) {
    downloadedMaps[i]['name'] = assignments[i].targetName;
    final upstream = downloadedMaps[i]['dialer-proxy'];
    if (upstream is String && downloadedBatchRenames.containsKey(upstream)) {
      downloadedMaps[i]['dialer-proxy'] = downloadedBatchRenames[upstream];
    }
  }

  if (previousConfig != null) {
    previousConfig = _migrateAirportReferences(
        previousConfig, incomingByOrigin, previousLinks, links);
  }
  final manualNodes = previousConfig == null
      ? const <dynamic>[]
      : [
          for (final node
              in ((loadYaml(previousConfig) as YamlMap)['proxies'] as List? ??
                  const []))
            if (node is Map && manualSet.contains(node['name']))
              _plainSubscriptionValue(node),
        ];
  final nodes = <dynamic>[...manualNodes, ...downloadedMaps];
  final names = <String>[];
  for (final node in nodes) {
    if (node is! Map ||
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
      for (final rules in subRules.values)
        for (final entry in (rules as List))
          if (entry is String) entry,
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
    ..._builtInPolicies,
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
  final withSources =
      links.isEmpty ? updated : writeSubscriptionSourceLinks(updated, links);
  final withRawNames = writeSubscriptionNodeRawNames(withSources, nextRawNames);
  validateConfigGroupChains(withRawNames);
  return withRawNames;
}
