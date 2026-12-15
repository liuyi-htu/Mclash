import 'dart:convert';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

const _hostPrefix = '# Mclash HTTP/WS Host: ';

String readSubscriptionHost(String content) {
  for (final line in content.split('\n')) {
    if (line.startsWith(_hostPrefix)) {
      return jsonDecode(line.substring(_hostPrefix.length)) as String;
    }
  }
  return '';
}

bool usesSubscriptionHost(Map node) =>
    node['type'] == 'vmess' && ['http', 'ws'].contains(node['network']);

String? transportHost(Map node) {
  final options = node["${node['network']}-opts"];
  if (options is! Map || options['headers'] is! Map) return null;
  for (final entry in (options['headers'] as Map).entries) {
    if (entry.key.toString().toLowerCase() == 'host') {
      final value = entry.value;
      return value is List ? value.join(',') : value?.toString();
    }
  }
  return null;
}

void setSubscriptionTransportHost(Map node, String host, {Map? previous}) {
  if (!usesSubscriptionHost(node)) return;
  final key = "${node['network']}-opts";
  final options = Map.of(node[key] as Map? ?? {});
  final headers = Map.of(options['headers'] as Map? ?? {});
  headers.removeWhere((key, _) => key.toString().toLowerCase() == 'host');
  if (host.isNotEmpty) {
    _validateHost(host);
    headers['Host'] = node['network'] == 'http' ? [host] : host;
  } else if (previous != null && previous['network'] == node['network']) {
    final oldOptions = previous[key];
    final oldHeaders = oldOptions is Map ? oldOptions['headers'] : null;
    if (oldHeaders is Map) {
      headers.addEntries(oldHeaders.entries
          .where((entry) => entry.key.toString().toLowerCase() == 'host'));
    }
  }
  if (headers.isEmpty) {
    options.remove('headers');
  } else {
    options['headers'] = headers;
  }
  if (options.isNotEmpty || node.containsKey(key)) node[key] = options;
}

void _validateHost(String host) {
  if (RegExp(r'[\s/\\?#]').hasMatch(host)) {
    throw const FormatException('请输入 Host 域名或 IP，可带端口，不要填写 URL');
  }
}

/// Updates only VMess HTTP/WS transport headers, preserving server, TLS and routing.
String editSubscriptionHost(String content, String value) {
  final host = value.trim();
  _validateHost(host);
  final config = loadYaml(content) as YamlMap;
  final nodes = config['proxies'];
  if (nodes is! YamlList || nodes.isEmpty) {
    throw const FormatException('配置没有内置节点，请先更新机场订阅');
  }
  final editor = YamlEditor(content);
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    if (node is! YamlMap || !usesSubscriptionHost(node)) continue;
    final updated = Map.of(node);
    setSubscriptionTransportHost(updated, host);
    final key = "${node['network']}-opts";
    if (updated.containsKey(key)) {
      editor.update(['proxies', i, key], updated[key]);
    }
  }
  final body = editor
      .toString()
      .split('\n')
      .where((line) => !line.startsWith(_hostPrefix))
      .join('\n');
  return host.isEmpty ? body : '$_hostPrefix${jsonEncode(host)}\n$body';
}
