import 'dart:convert';

import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

const groupChainUpstreamKey = 'mclash-chain-upstream';

List<String> _names(Object? value) =>
    value is List ? value.whereType<String>().toList() : <String>[];

Map<String, dynamic> _map(Map value) => Map<String, dynamic>.from(value);

dynamic _plain(Object? value) {
  if (value is List) return value.map(_plain).toList();
  if (value is Map) {
    return {for (final entry in value.entries) entry.key: _plain(entry.value)};
  }
  return value;
}

bool _isChainable(Map node) => ![
      'direct',
      'dns',
      'pass',
      'pass-rule',
      'reject',
      'compatible'
    ].contains(node['type']);

String applyGroupProxyChains(String content) {
  if (!content.contains(groupChainUpstreamKey)) return content;
  final document = loadYaml(content);
  if (document is! Map || document['proxy-groups'] is! List) return content;
  final groups = (document['proxy-groups'] as List).whereType<Map>();
  if (!groups.any((group) => group.containsKey(groupChainUpstreamKey))) {
    return content;
  }
  final runtime = _map(_plain(document) as Map);
  _GroupChains(runtime).apply();
  try {
    final editor = YamlEditor(content);
    for (final section in ['proxies', 'proxy-groups', 'proxy-providers']) {
      if (runtime.containsKey(section)) {
        editor.update([section], runtime[section]);
      }
    }
    return editor.toString();
  } on AliasException {
    final editor = YamlEditor('{}')..update([], runtime);
    final metadata =
        content.split('\n').where((line) => line.startsWith('# Mclash '));
    return [...metadata, editor.toString()].join('\n');
  }
}

class _GroupChains {
  _GroupChains(this.runtime)
      : nodes = _byName(runtime['proxies']),
        groups = _byName(runtime['proxy-groups']),
        providers = _map(runtime['proxy-providers'] as Map? ?? const {}) {
    names = {
      ...nodes.keys,
      ...groups.keys,
      ...providers.keys,
      'GLOBAL',
      'DIRECT',
      'REJECT',
      'REJECT-DROP',
      'PASS',
      'PASS-RULE',
      'COMPATIBLE',
    };
    while (names.any((name) => name.startsWith(_aliasPrefix))) {
      _aliasPrefix = '🔗 $_aliasPrefix';
    }
  }

  final Map<String, dynamic> runtime;
  final Map<String, Map<String, dynamic>> nodes;
  final Map<String, Map<String, dynamic>> groups;
  final Map<String, dynamic> providers;
  late final Set<String> names;
  String _aliasPrefix = '🔗 ';
  final addedNodes = <String, Map<String, dynamic>>{};
  final addedGroups = <String, Map<String, dynamic>>{};
  final addedProviders = <String, Map<String, dynamic>>{};
  final configuredGroups = <String, Map<String, dynamic>>{};

  static Map<String, Map<String, dynamic>> _byName(Object? entries) => {
        if (entries is List)
          for (final entry in entries.whereType<Map>())
            if (entry['name'] case final String name) name: _map(entry),
      };

  String allocate(String label) {
    final base = '$_aliasPrefix$label';
    var name = base;
    var suffix = 2;
    while (!names.add(name)) {
      name = '$base ($suffix)';
      suffix++;
    }
    return name;
  }

  bool includesNodes(Map group) =>
      group['include-all'] == true || group['include-all-proxies'] == true;

  bool includesProviders(Map group) =>
      group['include-all'] == true || group['include-all-providers'] == true;

  List<String> providerNames(Map group) => includesProviders(group)
      ? (providers.keys.toList()..sort())
      : _names(group['use']);

  void apply() {
    for (final entry in groups.entries) {
      final name = entry.key;
      final group = entry.value;
      final upstream = group[groupChainUpstreamKey];
      if (upstream == null) continue;
      if (upstream is! String ||
          upstream == name ||
          upstream == 'GLOBAL' ||
          (!groups.containsKey(upstream) && !nodes.containsKey(upstream))) {
        throw FormatException('代理组「$name」的前置代理无效，请重新选择');
      }
      final chain = _ScopedChain(this, name, upstream);
      configuredGroups[name] = chain.group(group);
      if (!chain.hasChainedMembers) {
        throw FormatException('代理组「$name」没有可使用链式代理的节点');
      }
    }

    final effectiveGroups = <String, Map<String, dynamic>>{
      for (final entry in groups.entries)
        entry.key: configuredGroups[entry.key] ?? _isolate(entry.value),
      ...addedGroups,
    };
    if (!groups.containsKey('GLOBAL') &&
        (addedNodes.isNotEmpty || addedGroups.isNotEmpty)) {
      effectiveGroups['GLOBAL'] = {
        'name': 'GLOBAL',
        'type': 'select',
        'proxies': [
          'DIRECT',
          'REJECT',
          for (final entry in nodes.entries)
            if (!['pass', 'pass-rule'].contains(entry.value['type'])) entry.key,
          ...groups.keys,
        ],
      };
    }
    final effectiveNodes = {...nodes, ...addedNodes};
    final effectiveProviders = {...providers, ...addedProviders};
    _checkCycles(effectiveGroups, effectiveNodes, effectiveProviders);
    if (addedNodes.isNotEmpty) {
      runtime['proxies'] = effectiveNodes.values.toList();
    }
    if (addedProviders.isNotEmpty) {
      runtime['proxy-providers'] = effectiveProviders;
    }
    runtime['proxy-groups'] = effectiveGroups.values.toList();
  }

  Map<String, dynamic> _isolate(Map<String, dynamic> original) {
    final group = {...original}..remove(groupChainUpstreamKey);
    if (addedProviders.isNotEmpty && includesProviders(group)) {
      group['use'] = providerNames(group);
      if (group.remove('include-all') == true) {
        group['include-all-proxies'] = true;
      }
      group.remove('include-all-providers');
    }
    if (addedNodes.isNotEmpty && includesNodes(group)) {
      group['exclude-filter'] = [
        if (group['exclude-filter'] case final String filter
            when filter.isNotEmpty)
          filter,
        '^${RegExp.escape(_aliasPrefix)}',
      ].join('`');
    }
    return group;
  }

  void _checkCycles(
      Map<String, Map<String, dynamic>> activeGroups,
      Map<String, Map<String, dynamic>> activeNodes,
      Map<String, dynamic> activeProviders) {
    final graph = <String, List<String>>{
      for (final entry in activeNodes.entries)
        if (entry.value['dialer-proxy'] case final String upstream)
          entry.key: [upstream],
      for (final entry in activeProviders.entries)
        if (entry.value is Map)
          '\u0000${entry.key}': [
            if (entry.value['override'] case final Map override)
              if (override['dialer-proxy'] case final String upstream) upstream,
            if (entry.value['dialer-proxy'] case final String upstream)
              upstream,
            if (entry.value['payload'] case final List payload)
              for (final node in payload.whereType<Map>())
                if (node['dialer-proxy'] case final String upstream) upstream,
          ],
      for (final entry in activeGroups.entries)
        entry.key: [
          ..._names(entry.value['proxies']),
          if (entry.value['empty-fallback'] case final String fallback)
            fallback,
          if (includesNodes(entry.value)) ...nodes.keys,
          for (final provider in providerNames(entry.value)) '\u0000$provider',
        ],
    };
    final visited = <String>{};
    final visiting = <String>{};
    void visit(String name) {
      if (visiting.contains(name)) {
        throw const FormatException('前置代理与代理组形成循环，请重新选择');
      }
      if (!visited.add(name)) return;
      visiting.add(name);
      for (final child in graph[name] ?? const <String>[]) {
        visit(child);
      }
      visiting.remove(name);
    }

    for (final group in configuredGroups.keys) {
      visit(group);
    }
  }
}

class _ScopedChain {
  _ScopedChain(this.config, this.owner, this.upstream);

  final _GroupChains config;
  final String owner;
  final String upstream;
  final nodeAliases = <String, String>{};
  final groupAliases = <String, String>{};
  final providerAliases = <String, String>{};
  String? allNodesProvider;
  late final _dynamicNodes =
      config.nodes.keys.where((name) => name != upstream).toList()..sort();
  bool get hasChainedMembers =>
      nodeAliases.isNotEmpty ||
      providerAliases.isNotEmpty ||
      (allNodesProvider != null &&
          _dynamicNodes.any((name) => _isChainable(config.nodes[name]!)));

  Map<String, dynamic> group(Map<String, dynamic> original) {
    final result = {...original}
      ..remove(groupChainUpstreamKey)
      ..remove('include-all')
      ..remove('include-all-proxies')
      ..remove('include-all-providers');
    final explicit = _names(original['proxies']);
    final providers = [
      if (config.includesNodes(original) && _dynamicNodes.isNotEmpty)
        allNodesProvider ??= _makeAllNodesProvider(),
      for (final name in config.providerNames(original)) provider(name),
    ];
    result['proxies'] = [
      for (final name in explicit)
        if (name != upstream) member(name),
    ];
    if (providers.isNotEmpty) {
      result['use'] = providers;
    } else {
      result.remove('use');
    }
    if (original['default-selected'] case final String selected) {
      if (nodeAliases.containsKey(selected) ||
          groupAliases.containsKey(selected)) {
        result['default-selected'] = member(selected);
      }
    }
    final fallback = original['empty-fallback'];
    result['empty-fallback'] =
        fallback is String && fallback.isNotEmpty && fallback != upstream
            ? member(fallback)
            : 'REJECT';
    return result;
  }

  String member(String name) {
    if (config.nodes[name] case final Map<String, dynamic> node) {
      if (!_isChainable(node)) {
        return name;
      }
      return nodeAliases.putIfAbsent(name, () {
        final alias = config.allocate('$name · $owner');
        config.addedNodes[alias] = {
          ...node,
          'name': alias,
          'dialer-proxy': upstream,
        };
        return alias;
      });
    }
    if (config.groups[name] case final Map<String, dynamic> child) {
      if (name == owner) {
        throw const FormatException('前置代理与代理组形成循环，请重新选择');
      }
      if (groupAliases[name] case final String existing) return existing;
      final alias = config.allocate('$name · $owner');
      groupAliases[name] = alias;
      config.addedGroups[alias] = {
        ...group(child),
        'name': alias,
        'hidden': true,
      };
      return alias;
    }
    return name;
  }

  String provider(String name) => providerAliases.putIfAbsent(name, () {
        final original = config.providers[name];
        if (original is! Map) throw FormatException('找不到代理集合「$name」');
        final alias = config.allocate('$name · $owner');
        final override = _map(original['override'] as Map? ?? const {})
          ..['dialer-proxy'] = upstream;
        // Expression overrides run after the fixed fields.
        if (override['override-expr'] case final List expressions) {
          override['override-expr'] = [
            ...expressions,
            '."dialer-proxy" = ${jsonEncode(upstream)}',
          ];
        }
        config.addedProviders[alias] = {
          ...(_map(original)..remove('dialer-proxy')),
          'override': override,
          if (original['type'] == 'http')
            'path':
                'proxies/mclash-chain-${_pathId(alias, original['url'])}.yaml',
        };
        return alias;
      });

  String _makeAllNodesProvider() {
    final alias = config.allocate('$owner · 节点');
    config.addedProviders[alias] = {
      'type': 'inline',
      'payload': [
        for (final name in _dynamicNodes)
          {
            ...config.nodes[name]!,
            if (_isChainable(config.nodes[name]!)) 'dialer-proxy': upstream,
          },
      ],
    };
    return alias;
  }
}

String _pathId(String name, Object? url) {
  var hash = 0x811c9dc5;
  for (final unit in '$name\u0000$url'.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16);
}
