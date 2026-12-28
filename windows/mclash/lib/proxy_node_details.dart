import 'package:yaml/yaml.dart';

/// Runtime YAML supplies connection fields not exposed by older controllers.
Map<String, Map<String, dynamic>> runtimeProxyDetails(String content,
    {bool chainOnly = false}) {
  try {
    final config = loadYaml(content);
    if (config is! Map) return {};
    return {
      for (final node in config['proxies'] as List? ?? [])
        if (node is Map &&
            node['name'] is String &&
            (!chainOnly ||
                node['dialer-proxy'] is String ||
                node['now'] is String))
          node['name'] as String:
              chainOnly ? _chainFields(node) : Map<String, dynamic>.from(node),
    };
  } catch (_) {
    return {};
  }
}

Map<String, dynamic> _chainFields(Map node) => {
      for (final key in const ['dialer-proxy', 'now'])
        if (node[key] is String) key: node[key],
    };

/// Keep only chain links. Controller histories and nested YAML are not needed.
void mergeControllerChains(
    Map<String, Map<String, dynamic>> links, Map proxies) {
  for (final entry in proxies.entries) {
    final value = entry.value;
    if (value is! Map) continue;
    final name = entry.key.toString();
    if (!links.containsKey(name) &&
        value['now'] is! String &&
        value['dialer-proxy'] is! String) {
      continue;
    }
    final fields = _chainFields(value);
    final fallback = links[name];
    if (fallback != null) {
      for (final field in fallback.entries) {
        if (!value.containsKey(field.key)) fields[field.key] = field.value;
      }
    }
    if (fields.isEmpty) {
      links.remove(name);
    } else {
      links[name] = fields;
    }
  }
}

class ProxyNodeDetails {
  ProxyNodeDetails(String selected, Map<String, Map<String, dynamic>> proxies,
      {Map<String, String> selections = const {}}) {
    final visiting = <String>{};
    String resolve(String name, {bool record = false}) {
      final seen = <String>{};
      while (true) {
        if (!seen.add(name)) {
          incomplete = true;
          return name;
        }
        if (record) selectionPath.add(name);
        final proxy = proxies[name];
        final now = selections[name] ?? proxy?['now'];
        if (now is! String || now.isEmpty) return name;
        name = now;
      }
    }

    name = resolve(selected, record: true);
    info = proxies[name] ?? {};
    void connect(String target) {
      final node = resolve(target);
      if (!visiting.add(node)) {
        incomplete = true;
        return;
      }
      final upstream = proxies[node]?['dialer-proxy'];
      if (upstream is String && upstream.isNotEmpty) connect(upstream);
      if (!chain.contains(node)) chain.add(node);
      visiting.remove(node);
    }

    if (name.isNotEmpty) connect(name);
  }

  late final String name;
  late final Map<String, dynamic> info;
  final selectionPath = <String>[];
  final chain = <String>[];
  bool incomplete = false;
}
