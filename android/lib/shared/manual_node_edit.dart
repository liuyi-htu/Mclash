import 'dart:convert';

import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'config_rule.dart';
import 'manual_node_fields.dart';
import 'node_link.dart';
import 'proxy_chain.dart';
import 'group_proxy_chain.dart';
import 'subscription_host.dart';
import 'subscription_filter.dart';

Iterable<String> get manualNodeProtocols => manualNodeOptionTypes.keys;

String manualNodeProtocolLabel(String type) =>
    switch (type.trim().toLowerCase()) {
      'vmess' => 'VMess',
      'vless' => 'VLESS',
      'ss' => 'Shadowsocks',
      'socks5' => 'SOCKS5',
      'http' => 'HTTP',
      'trojan' => 'Trojan',
      'hysteria2' => 'Hysteria2',
      'tuic' => 'TUIC',
      'wireguard' => 'WireGuard',
      'anytls' => 'AnyTLS',
      'masque' => 'MASQUE',
      'ssr' => 'ShadowsocksR',
      'snell' => 'Snell',
      'hysteria' => 'Hysteria',
      'shadowquic' => 'ShadowQUIC',
      'gost-relay' => 'GOST Relay',
      'direct' => 'Direct',
      'dns' => 'DNS',
      'reject' => 'Reject',
      'rematch' => 'Rematch',
      'ssh' => 'SSH',
      'mieru' => 'Mieru',
      'sudoku' => 'Sudoku',
      'trusttunnel' => 'TrustTunnel',
      'openvpn' => 'OpenVPN',
      'tailscale' => 'Tailscale',
      'zerotier' => 'ZeroTier',
      'easytier' => 'EasyTier',
      _ => type,
    };

List<String> manualNodeNetworks(String type) => switch (type) {
      'vmess' => ['tcp', 'http', 'ws', 'h2', 'grpc', 'kcp', 'mekya'],
      'vless' => ['tcp', 'http', 'ws', 'h2', 'grpc', 'xhttp'],
      'trojan' => ['tcp', 'ws', 'grpc'],
      _ => [],
    };

Map<String, dynamic> readManualNode(String content, String name) {
  if (!readManualNodeNames(content).contains(name)) {
    throw const FormatException('手动节点已变化，请重新打开页面');
  }
  return readSavedProxyNode(content, name);
}

Map<String, dynamic> readSavedProxyNode(String content, String name) {
  final proxies = (loadYaml(content) as YamlMap)['proxies'] as List? ?? [];
  for (final node in proxies.whereType<Map>()) {
    if (node['name'] == name) return _plainNode(node);
  }
  throw const FormatException('节点已变化，请重新打开页面');
}

Map<String, Map<String, dynamic>> savedProxyNodeDetails(String content) {
  final parsed = loadYaml(content);
  if (parsed is! YamlMap) return const {};
  final proxies = parsed['proxies'];
  if (proxies is! List) return const {};
  return {
    for (final node in proxies.whereType<Map>())
      if (node['name'] is String) node['name'] as String: _plainNode(node),
  };
}

Map<String, Map<String, dynamic>> savedManualNodeDetails(String content) {
  final names = savedManualNodeNames(content).toSet();
  if (names.isEmpty) return const {};
  final parsed = loadYaml(content);
  if (parsed is! YamlMap) return const {};
  final proxies = parsed['proxies'];
  if (proxies is! List) return const {};
  return {
    for (final node in proxies.whereType<Map>())
      if (names.contains(node['name']))
        node['name'] as String: _plainNode(node),
  };
}

Map<String, int> decodeSavedNodeDelays(String json) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map || decoded['version'] != 1) return const {};
    final saved = decoded['results'];
    if (saved is! Map) return const {};
    final results = <String, int>{};
    for (final entry in saved.entries) {
      final key = entry.key.toString().trim();
      final value = entry.value;
      final ms = value is int
          ? value
          : value is num
              ? value.round()
              : int.tryParse(value.toString());
      if (key.isEmpty || ms == null || ms < 0) continue;
      results[key] = ms;
    }
    return results;
  } catch (_) {
    return const {};
  }
}

void _validateManualNode(Map<String, dynamic> node, Set<String> usedNames) {
  final name = node['name'];
  final type = node['type'];
  final server = node['server'];
  final port = node['port'];
  if (name is! String ||
      name.trim().isEmpty ||
      name.contains(RegExp(r'[\r\n]'))) {
    throw const FormatException('请输入节点名称');
  }
  if (usedNames.contains(name)) {
    throw const FormatException('节点名称与现有节点、代理组或内置策略重复');
  }
  if (type is! String || type.isEmpty) {
    throw const FormatException('请选择节点协议');
  }
  final options = mihomoNodeFields[manualNodeOptionTypes[type]];
  final hasPeers = type == 'wireguard' &&
      node['peers'] is List &&
      (node['peers'] as List).isNotEmpty;
  final portRange = node[type == 'mieru' ? 'port-range' : 'ports'];
  final hasPortRange = ['hysteria', 'hysteria2', 'mieru'].contains(type) &&
      portRange is String &&
      portRange.isNotEmpty;
  if (options?.containsKey('server') == true &&
      !hasPeers &&
      (server is! String ||
          server.isEmpty ||
          server.contains(RegExp(r'[\s/\\?#]')))) {
    throw const FormatException('请输入有效的服务器地址');
  }
  if (options?.containsKey('port') == true &&
      (!hasPeers && !hasPortRange || port != null) &&
      (port is! int || port < 1 || port > 65535)) {
    throw const FormatException('节点端口必须在 1–65535 之间');
  }
  final required = switch (type) {
    'vmess' || 'vless' => ['uuid'],
    'tuic' => node.containsKey('token') ? ['token'] : ['uuid', 'password'],
    'ss' || 'ssr' => ['cipher', 'password'],
    'wireguard' => ['private-key', if (!hasPeers) 'public-key'],
    'masque' => ['private-key', 'public-key'],
    'snell' => ['psk'],
    'trojan' || 'hysteria2' || 'anytls' => ['password'],
    _ => <String>[],
  };
  for (final key in required) {
    if (node[key] is! String || (node[key] as String).isEmpty) {
      throw FormatException('请输入 $key');
    }
  }
}

// yaml_edit must receive ordinary Dart collections when replacing an entire node.
Map<String, dynamic> _plainNode(Map node) =>
    jsonDecode(jsonEncode(node)) as Map<String, dynamic>;

Object? _canonical(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final key in keys) key: _canonical(value[key])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

String saveManualNode(String content, Map<String, dynamic> node,
    {Map<String, dynamic>? original, bool allowConfigured = false}) {
  final config = loadYaml(content) as YamlMap;
  final nodes = config['proxies'] as List? ?? [];
  final groups = config['proxy-groups'] as List? ?? [];
  final oldName = original?['name'] as String?;
  final nextNode = _plainNode(node);
  _validateManualNode(nextNode, {
    'DIRECT',
    'REJECT',
    'REJECT-DROP',
    'PASS',
    'COMPATIBLE',
    'GLOBAL',
    for (final item in nodes)
      if (item['name'] != oldName) item['name'] as String,
    for (final group in groups) group['name'] as String,
  });

  final host = readSubscriptionHost(content);
  setSubscriptionTransportHost(
    nextNode,
    host,
    previous:
        original != null && usesSubscriptionHost(original) ? original : null,
  );
  if (oldName == null) return addManualNodes(content, [nextNode]);

  final saved = allowConfigured
      ? readSavedProxyNode(content, oldName)
      : readManualNode(content, oldName);
  if (jsonEncode(_canonical(saved)) != jsonEncode(_canonical(original))) {
    throw const FormatException('节点已变化，请重新打开编辑');
  }
  final index = nodes.indexWhere((item) => item['name'] == oldName);
  final name = nextNode['name'] as String;
  final editor = YamlEditor(content)..update(['proxies', index], nextNode);
  if (name == oldName) {
    final result = saved['server'] == nextNode['server']
        ? editor.toString()
        : refreshIpFilteredGroups(editor.toString());
    validateProxyChains(result);
    return result;
  }

  String renamed(String value) => value == oldName ? name : value;
  for (var i = 0; i < nodes.length; i++) {
    final current = i == index ? nextNode : nodes[i];
    if (current['dialer-proxy'] == oldName) {
      editor.update(['proxies', i, 'dialer-proxy'], name);
    }
  }
  for (var i = 0; i < groups.length; i++) {
    final group = groups[i];
    final members = group['proxies'];
    if (members is List && members.contains(oldName)) {
      editor.update(['proxy-groups', i, 'proxies'],
          [for (final member in members) renamed(member as String)]);
    }
    if (group['dialer-proxy'] == oldName) {
      editor.update(['proxy-groups', i, 'dialer-proxy'], name);
    }
    if (group[groupChainUpstreamKey] == oldName) {
      editor.update(['proxy-groups', i, groupChainUpstreamKey], name);
    }
  }
  String renameRule(String rule) {
    final parts = rule.split(',');
    if (parts.length < 2 || parts.first.trim() == 'SUB-RULE') return rule;
    var target = parts.length - 1;
    while (target > 0 && ['no-resolve', 'src'].contains(parts[target].trim())) {
      target--;
    }
    if (target == 0 || parts[target].trim() != oldName) return rule;
    if (name.contains(',')) {
      throw const FormatException('规则引用的节点名称不能包含逗号');
    }
    parts[target] = name;
    return parts.join(',');
  }

  void renameRules(List<Object> path, Object? rules) {
    if (rules is! List) return;
    for (var i = 0; i < rules.length; i++) {
      final entry = rules[i];
      final text = entry is String ? entry : disabledRuleText(entry);
      if (text == null) continue;
      final updated = renameRule(text);
      if (text != updated) {
        editor.update([...path, i],
            ConfigRule(updated, enabled: entry is String).toYaml());
      }
    }
  }

  renameRules(['rules'], config['rules']);
  final subRules = config['sub-rules'];
  if (subRules is Map) {
    for (final entry in subRules.entries) {
      renameRules(['sub-rules', entry.key as String], entry.value);
    }
  }
  final renamedConfig = renameProxyChainNode(
    writeManualNodeNames(
        editor.toString(), readManualNodeNames(content).map(renamed).toList()),
    oldName,
    name,
  );
  final result = refreshIpFilteredGroups(renamedConfig);
  validateProxyChains(result);
  return result;
}

/// Emit only links whose parameters survive importing with the existing reader.
String? manualNodeShareLink(Map<String, dynamic> node) {
  try {
    final type = node['type'] as String;
    final network = node['network'] ?? 'tcp';
    final options = (node['$network-opts'] as Map?) ?? {};
    final rawHost = options['host'] ?? transportHost(node);
    final host = rawHost is List ? rawHost.join(',') : rawHost;
    final rawPath = options['path'];
    final path = rawPath is List ? rawPath.join(',') : rawPath;
    final query = <String, String>{};
    void put(String key, Object? value) {
      if (value != null) query[key] = value.toString();
    }

    String text(String key) => node[key]?.toString() ?? '';
    final reality = node['reality-opts'] as Map?;
    if (type == 'vmess') {
      final data = {
        'v': '2',
        'ps': text('name'),
        'add': text('server'),
        'port': text('port'),
        'id': text('uuid'),
        'aid': text('alterId'),
        'scy': text('cipher'),
        'net': network == 'http' ? 'tcp' : network,
        'type': network == 'http' ? 'http' : 'none',
        'host': host ?? '',
        'path': options['grpc-service-name'] ?? path ?? '',
        'tls': node['tls'] == true ? 'tls' : '',
        'sni': text('servername'),
        'fp': text('client-fingerprint'),
        'alpn': (node['alpn'] as List?)?.join(',') ?? '',
      };
      final link = 'vmess://${base64.encode(utf8.encode(jsonEncode(data)))}';
      return _matchesLink(node, link) ? link : null;
    }

    if (!manualNodeProtocols.contains(type)) return null;
    final scheme = type == 'http' && node['tls'] == true ? 'https' : type;
    final encode = Uri.encodeComponent;
    final auth = switch (type) {
      'vless' => encode(text('uuid')),
      'ss' =>
        base64Url.encode(utf8.encode("${text('cipher')}:${text('password')}")),
      'tuic' => "${encode(text('uuid'))}:${encode(text('password'))}",
      'http' || 'socks5' => [
          if (node.containsKey('username') || node.containsKey('password'))
            encode(text('username')),
          if (node.containsKey('password')) encode(text('password')),
        ].join(':'),
      _ => encode(text('password')),
    };

    if (type == 'vless' || type == 'trojan') {
      put(
          'security',
          reality != null
              ? 'reality'
              : (type == 'trojan' || node['tls'] == true ? 'tls' : 'none'));
      put('type', network);
      put('host', host);
      put('path', path);
      put('serviceName', options['grpc-service-name']);
      put('mode', options['mode']);
      put('ed', options['max-early-data']);
      put('eh', options['early-data-header-name']);
      put('flow', node['flow']);
      put('packetEncoding', node['packet-encoding']);
      put('pbk', reality?['public-key']);
      put('sid', reality?['short-id']);
    }
    if (['vless', 'trojan', 'hysteria2', 'tuic', 'anytls'].contains(type)) {
      put('sni', node['sni'] ?? node['servername']);
      put('insecure', node['skip-cert-verify']);
      put('alpn', (node['alpn'] as List?)?.join(','));
      put('fp', node['client-fingerprint']);
    }
    if (type == 'hysteria2') {
      for (final key in ['up', 'down', 'ports', 'obfs', 'obfs-password']) {
        put(key, node[key]);
      }
    }
    if (type == 'tuic') {
      for (final key in [
        'congestion-controller',
        'udp-relay-mode',
        'disable-sni',
        'reduce-rtt'
      ]) {
        put(key, node[key]);
      }
    }
    if (type == 'ss' && node['plugin'] != null) {
      final plugin = node['plugin'];
      final settings = node['plugin-opts'] as Map? ?? {};
      put(
          'plugin',
          [
            plugin,
            for (final entry in settings.entries) '${entry.key}=${entry.value}',
          ].join(';'));
    }
    final link = Uri(
      scheme: scheme,
      userInfo: auth,
      host: text('server'),
      port: node['port'] as int,
      queryParameters: query.isEmpty ? null : query,
      fragment: text('name'),
    ).toString();
    return _matchesLink(node, link) ? link : null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  } on TypeError {
    return null;
  }
}

bool _matchesLink(Map<String, dynamic> original, String link) {
  final parsed = parseNodeLink(link);
  Map<String, dynamic> normalize(Map<String, dynamic> node) {
    final result = Map<String, dynamic>.of(node);
    if (result['network'] == 'tcp') result.remove('network');
    if (['http', 'vmess', 'vless'].contains(result['type']) &&
        result['tls'] == false) {
      result.remove('tls');
    }
    if (result['type'] == 'vmess') {
      if (result['alterId'] == 0) result.remove('alterId');
      if (result['cipher'] == 'auto') result.remove('cipher');
    }
    final network = result['network'];
    if (network is String) {
      final key = '$network-opts';
      final options = Map.of(result[key] as Map? ?? {});
      final rawHeaders = options['headers'];
      if (rawHeaders is Map && rawHeaders.isEmpty) options.remove('headers');
      if (network == 'ws' || network == 'h2' || network == 'xhttp') {
        if (options['path'] == '/') options.remove('path');
      }
      if (network == 'http') {
        if (options['method'] == 'GET') options.remove('method');
        final paths = options['path'];
        if (paths is List && paths.length == 1 && paths.single == '/') {
          options.remove('path');
        }
      }
      if (network == 'grpc' && options['grpc-service-name'] == '') {
        options.remove('grpc-service-name');
      }
      if (network == 'xhttp' && options['mode'] == 'auto') {
        options.remove('mode');
      }
      if (options.isEmpty) {
        result.remove(key);
      } else {
        result[key] = options;
      }
    }
    return result;
  }

  return jsonEncode(_canonical(normalize(original))) ==
      jsonEncode(_canonical(normalize(parsed)));
}
