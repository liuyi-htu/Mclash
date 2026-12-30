import 'dart:convert';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'group_ip_filter.dart';
import 'proxy_chain.dart' show validateProxyChains;

const domesticGroup = '🚀 国内';
const foreignGroup = '🌍 国外';
const defaultSubscriptionFilters = {domesticGroup: '', foreignGroup: ''};
const aiServiceGroup = '🧠 AI 服务';
const youtubeGroup = '🎬 YouTube';
const telegramGroup = '✈️ Telegram';
const googleGroup = '🌐 Google';
const githubGroup = '🐙 GitHub';
const steamGroup = '🎮 Steam';
const tiktokGroup = '🎵 TikTok';
const netflixGroup = '🍿 Netflix';
const spotifyGroup = '🎧 Spotify';
const twitterGroup = '𝕏 Twitter';
const facebookGroup = '📘 Facebook';
const instagramGroup = '📷 Instagram';
const discordGroup = '💬 Discord';
const optionalDefaultGroupNames = [
  aiServiceGroup,
  telegramGroup,
  youtubeGroup,
  googleGroup,
  githubGroup,
  steamGroup,
  tiktokGroup,
  netflixGroup,
  spotifyGroup,
  twitterGroup,
  facebookGroup,
  instagramGroup,
  discordGroup,
];
const legacyMediaGroupNames = {
  'YouTube': youtubeGroup,
  'Telegram': telegramGroup
};

bool hasOptionalDefaultGroupName(Object? name) =>
    optionalDefaultGroupNames.contains(name) ||
    legacyMediaGroupNames.containsKey(name) ||
    name == 'AI 服务';

bool usesOptionalDefaultMembers(Map group) =>
    hasOptionalDefaultGroupName(group['name']) &&
    group['include-all-proxies'] == true &&
    (group['proxies'] as List? ?? []).every((member) => member == foreignGroup);

void _includeOptionalDefaults(List groups, Map<String, String> filters) {
  for (final group
      in groups.whereType<Map>().where(usesOptionalDefaultMembers)) {
    filters.putIfAbsent(group['name'] as String, () => '');
  }
}

const groupFilterPrefix = '# Mclash 代理组正则: ';
const groupIpFilterPrefix = '# Mclash 代理组 IP 筛选: ';
const groupRejectPrefix = '# Mclash 代理组 REJECT: ';
const groupDirectPrefix = '# Mclash 代理组 DIRECT: ';
const customGroupFilterPrefix = '# Mclash 代理组「';
const _prefixes = {
  domesticGroup: '# Mclash 国内正则: ',
  foreignGroup: '# Mclash 国外正则: '
};

int _groupIndex(YamlMap config, String name) {
  final groups = config['proxy-groups'];
  if (groups is YamlList) {
    final index =
        groups.indexWhere((group) => group is YamlMap && group['name'] == name);
    if (index >= 0) return index;
  }
  throw FormatException('配置文件中找不到 $name 代理组');
}

Map<String, String> readSubscriptionFilters(String content) {
  final config = loadYaml(content) as YamlMap;
  final groups = (config['proxy-groups'] as List? ?? []);
  final names = groups.map((group) => group['name']).toSet();
  final generic =
      content.split('\n').where((line) => line.startsWith(groupFilterPrefix));
  if (generic.isNotEmpty) {
    final result = Map<String, String>.from(
        jsonDecode(generic.first.substring(groupFilterPrefix.length)) as Map)
      ..removeWhere((name, _) => !names.contains(name));
    for (final entry in _prefixes.entries) {
      final lines =
          content.split('\n').where((line) => line.startsWith(entry.value));
      if (result.containsKey(entry.key) && lines.isNotEmpty) {
        result[entry.key] =
            jsonDecode(lines.first.substring(entry.value.length)) as String;
      }
    }
    _includeOptionalDefaults(groups, result);
    return result;
  }
  final result = <String, String>{};
  for (final group in groups) {
    final name = group['name'] as String;
    final prefix = _prefixes[name];
    final comments = content
        .split('\n')
        .where((line) => prefix != null && line.startsWith(prefix));
    if (comments.isNotEmpty) {
      result[name] =
          jsonDecode(comments.first.substring(prefix!.length)) as String;
    } else if (group['filter'] is String ||
        defaultSubscriptionFilters.containsKey(name)) {
      result[name] = group['filter'] as String? ?? '';
    }
  }
  _includeOptionalDefaults(groups, result);
  return result;
}

String readSubscriptionFilter(String content, String groupName) {
  _groupIndex(loadYaml(content) as YamlMap, groupName);
  return readSubscriptionFilters(content)[groupName] ?? '';
}

String writeSubscriptionFilters(String content, Map<String, String> filters) {
  final body = content
      .split('\n')
      .where((line) =>
          !line.startsWith(groupFilterPrefix) &&
          !line.startsWith(customGroupFilterPrefix) &&
          !_prefixes.values.any(line.startsWith) &&
          line != '# Mclash 默认机场订阅')
      .join('\n');
  return '$groupFilterPrefix${jsonEncode(filters)}\n$body';
}

Map<String, String> readGroupIpFilters(String content) {
  final lines =
      content.split('\n').where((line) => line.startsWith(groupIpFilterPrefix));
  if (lines.isEmpty) return {};
  return Map<String, String>.from(
      jsonDecode(lines.first.substring(groupIpFilterPrefix.length)) as Map)
    ..removeWhere((_, filter) => !isActiveGroupIpFilter(filter));
}

String writeGroupIpFilters(String content, Map<String, String> filters) {
  final body = content
      .split('\n')
      .where((line) => !line.startsWith(groupIpFilterPrefix))
      .join('\n');
  if (filters.isEmpty) return body;
  return '$groupIpFilterPrefix${jsonEncode(filters)}\n$body';
}

Map<String, bool> readGroupDirectOptions(String content) {
  final names = ((loadYaml(content) as YamlMap)['proxy-groups'] as List? ?? [])
      .map((group) => group['name'])
      .toSet();
  final lines =
      content.split('\n').where((line) => line.startsWith(groupDirectPrefix));
  if (lines.isEmpty) return {};
  return Map<String, bool>.from(
      jsonDecode(lines.first.substring(groupDirectPrefix.length)) as Map)
    ..removeWhere((name, _) => !names.contains(name));
}

String writeGroupDirectOptions(String content, Map<String, bool> options) {
  final body = content
      .split('\n')
      .where((line) => !line.startsWith(groupDirectPrefix))
      .join('\n');
  return '$groupDirectPrefix${jsonEncode(options)}\n$body';
}

Map<String, bool> readGroupRejectOptions(String content) {
  final names = ((loadYaml(content) as YamlMap)['proxy-groups'] as List? ?? [])
      .map((group) => group['name'])
      .toSet();
  final lines =
      content.split('\n').where((line) => line.startsWith(groupRejectPrefix));
  if (lines.isEmpty) return {};
  return Map<String, bool>.from(
      jsonDecode(lines.first.substring(groupRejectPrefix.length)) as Map)
    ..removeWhere((name, _) => !names.contains(name));
}

String writeGroupRejectOptions(String content, Map<String, bool> options) {
  final body = content
      .split('\n')
      .where((line) => !line.startsWith(groupRejectPrefix))
      .join('\n');
  return '$groupRejectPrefix${jsonEncode(options)}\n$body';
}

List<String> groupBuiltinPolicies(
    String content, Map<dynamic, dynamic>? group) {
  if (group == null) return [];
  final name = group['name'];
  final members = group['proxies'] as List? ?? [];
  return [
    if (readGroupDirectOptions(content)[name] ?? members.contains('DIRECT'))
      'DIRECT',
    if (readGroupRejectOptions(content)[name] ?? members.contains('REJECT'))
      'REJECT',
  ];
}

RegExp _compile(String filter) {
  var insensitive = false;
  if (filter.startsWith('(?i)')) {
    insensitive = true;
    filter = filter.substring(4);
  }
  return RegExp(filter, caseSensitive: !insensitive);
}

/// Expressions are kept in comments; Mihomo receives explicit proxy lists.
String applySubscriptionFilters(String content, Map<String, String> filters,
    {Set<String>? onlyGroups}) {
  final config = loadYaml(content) as YamlMap;
  final nodes = config['proxies'] as List? ?? const [];
  final groupNames = (config['proxy-groups'] as List? ?? const [])
      .map((group) => group['name'])
      .toSet();
  final ipFilters = readGroupIpFilters(content);
  final editor = YamlEditor(content);
  final directOptions = readGroupDirectOptions(content);
  for (final groupName in filters.keys) {
    if (onlyGroups != null && !onlyGroups.contains(groupName)) continue;
    final index = _groupIndex(config, groupName);
    final group = config['proxy-groups'][index] as YamlMap;
    final filter = filters[groupName]!.trim();
    final pattern = _compile(filter);
    final ipFilter = ipFilters[groupName];
    final selected = <String>[
      ...groupBuiltinPolicies(content, group),
      if (filter.isNotEmpty)
        for (final candidate in [domesticGroup, foreignGroup])
          if (candidate != groupName &&
              groupNames.contains(candidate) &&
              pattern.hasMatch(candidate))
            candidate,
      for (final node in nodes)
        if (pattern.hasMatch(node['name'] as String) &&
            matchesGroupIpFilter(node['server'], ipFilter, port: node['port']))
          node['name'] as String,
    ];
    for (final key in [
      'filter',
      'use',
      'include-all-proxies',
      'include-all',
      'include-all-providers',
      'empty-fallback'
    ]) {
      if (group.containsKey(key)) editor.remove(['proxy-groups', index, key]);
    }
    if (selected.isEmpty &&
        ((ipFilter?.isNotEmpty ?? false) ||
            directOptions[groupName] == false ||
            readGroupRejectOptions(content)[groupName] == false)) {
      throw FormatException('$groupName 未匹配到节点，请调整 IP 筛选或正则表达式，或添加内置策略');
    }
    editor.update(['proxy-groups', index, 'proxies'],
        selected.isEmpty ? ['DIRECT'] : selected);
  }
  final updated = editor.toString();
  validateProxyChains(updated);
  return writeSubscriptionFilters(
      content.contains(groupIpFilterPrefix)
          ? writeGroupIpFilters(updated, ipFilters)
          : updated,
      filters);
}

String refreshIpFilteredGroups(String content) {
  final ipGroups = readGroupIpFilters(content).keys.toSet();
  if (ipGroups.isEmpty) return content;
  return applySubscriptionFilters(content, readSubscriptionFilters(content),
      onlyGroups: ipGroups);
}

String editSubscriptionFilter(String content, String groupName, String filter) {
  return applySubscriptionFilters(content, {
    ...readSubscriptionFilters(content),
    groupName: filter.trim(),
  }, onlyGroups: {
    groupName
  });
}
