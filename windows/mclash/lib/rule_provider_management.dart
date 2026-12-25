import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'config_rule.dart';

const ruleProviderDisabledKey = 'mclash-disabled';
const defaultHttpProviderProxyGroup = '🌍 国外';

String defaultRuleProviderPath(String name, String format) {
  final ext = switch (format) {
    'text' => 'txt',
    'mrs' => 'mrs',
    _ => 'yaml',
  };
  return './ruleset/$name.$ext';
}

class RuleProviderReferences {
  const RuleProviderReferences({
    required this.rules,
    required this.subRules,
    required this.dns,
  });

  final int rules;
  final int subRules;
  final int dns;

  int get total => rules + subRules + dns;
}

bool isConfigRuleProviderEnabled(Map<dynamic, dynamic> provider) =>
    provider[ruleProviderDisabledKey] != true;

Map<String, Map<String, dynamic>> configRuleProviders(String content) {
  final config = loadYaml(content);
  final providers = config is Map ? config['rule-providers'] : null;
  if (providers == null) return {};
  if (providers is! Map) throw const FormatException('规则集配置必须是映射');
  dynamic plain(dynamic value) {
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': plain(entry.value)
      };
    }
    if (value is List) return value.map(plain).toList();
    return value;
  }

  final result = <String, Map<String, dynamic>>{};
  for (final entry in providers.entries) {
    if (entry.key is! String || entry.value is! Map) {
      throw const FormatException('规则集名称或内容无效');
    }
    result[entry.key as String] =
        Map<String, dynamic>.from(plain(entry.value) as Map);
  }
  return result;
}

Map<String, dynamic>? runtimeConfigRuleProviders(
  Object? providers, {
  Set<String> requiredNames = const {},
  bool pruneUnreferenced = false,
  String? defaultHttpProxy,
}) {
  if (providers is! Map) return null;
  final hasDisabledFlag = providers.values.any(
      (value) => value is Map && value.containsKey(ruleProviderDisabledKey));
  final needsDefaultProxy = defaultHttpProxy != null &&
      defaultHttpProxy.isNotEmpty &&
      providers.values.any((value) =>
          value is Map &&
          '${value['type'] ?? ''}'.toLowerCase() == 'http' &&
          '${value['proxy'] ?? ''}'.trim().isEmpty);
  if (!pruneUnreferenced && !hasDisabledFlag && !needsDefaultProxy) {
    return null;
  }
  dynamic plain(dynamic value) {
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': plain(entry.value)
      };
    }
    if (value is List) return value.map(plain).toList();
    return value;
  }

  final result = <String, dynamic>{};
  for (final entry in providers.entries) {
    final key = '${entry.key}';
    final value = entry.value;
    if (value is! Map) {
      result[key] = plain(value);
    } else if (pruneUnreferenced
        ? requiredNames.contains(key)
        : (isConfigRuleProviderEnabled(value) || requiredNames.contains(key))) {
      final copy = (plain(value) as Map<String, dynamic>)
        ..remove(ruleProviderDisabledKey);
      if (defaultHttpProxy != null &&
          defaultHttpProxy.isNotEmpty &&
          '${copy['type'] ?? ''}'.toLowerCase() == 'http' &&
          '${copy['proxy'] ?? ''}'.trim().isEmpty) {
        copy['proxy'] = defaultHttpProxy;
      }
      result[key] = copy;
    }
  }
  return result;
}

Map<String, dynamic>? runtimeConfigProxyProviders(
  Object? providers, {
  String? defaultHttpProxy,
}) {
  if (providers is! Map ||
      defaultHttpProxy == null ||
      defaultHttpProxy.isEmpty) {
    return null;
  }
  final needsUpdate = providers.values.any((value) =>
      value is Map &&
      '${value['type'] ?? ''}'.toLowerCase() == 'http' &&
      '${value['proxy'] ?? ''}'.trim().isEmpty);
  if (!needsUpdate) return null;
  dynamic plain(dynamic value) {
    if (value is Map) {
      return {
        for (final entry in value.entries) '${entry.key}': plain(entry.value)
      };
    }
    if (value is List) return value.map(plain).toList();
    return value;
  }

  final result = <String, dynamic>{};
  for (final entry in providers.entries) {
    final key = '${entry.key}';
    final value = entry.value;
    if (value is Map) {
      final copy = plain(value) as Map<String, dynamic>;
      if ('${copy['type'] ?? ''}'.toLowerCase() == 'http' &&
          '${copy['proxy'] ?? ''}'.trim().isEmpty) {
        copy['proxy'] = defaultHttpProxy;
      }
      result[key] = copy;
    } else {
      result[key] = plain(value);
    }
  }
  return result;
}

RegExp _reference(String name) =>
    RegExp('(^|[,(])\\s*RULE-SET\\s*,\\s*${RegExp.escape(name)}\\s*(?=[,)])');

RegExp _dnsReference(String name) =>
    RegExp('(^|,)\\s*rule-set\\s*:\\s*${RegExp.escape(name)}\\s*(?=,|\$)',
        caseSensitive: false);

List<String> referencedRuleProvidersInRule(String rule) {
  final pattern =
      RegExp(r'(?:^|[,(])\s*RULE-SET\s*,\s*([^,)\r\n]+?)\s*(?=[,)])');
  return <String>{
    for (final match in pattern.allMatches(rule))
      if (match.group(1)!.trim().isNotEmpty) match.group(1)!.trim(),
  }.toList();
}

List<String> referencedRuleProvidersInDnsKey(String key) {
  final pattern = RegExp(
    r'(?:^|,)\s*rule-set\s*:\s*([^,\r\n]+?)\s*(?=,|$)',
    caseSensitive: false,
  );
  return <String>{
    for (final match in pattern.allMatches(key))
      if (match.group(1)!.trim().isNotEmpty) match.group(1)!.trim(),
  }.toList();
}

Set<String> referencedRuleProvidersInConfigMap(
  dynamic config, {
  bool includeDisabledRules = false,
}) {
  if (config is! Map) return const {};
  final names = <String>{};
  for (final rule in _rules(config, includeDisabled: includeDisabledRules)) {
    names.addAll(referencedRuleProvidersInRule(rule));
  }
  final dns = config['dns'];
  final policy = dns is Map ? dns['nameserver-policy'] : null;
  if (policy is Map) {
    for (final key in policy.keys) {
      if (key is String) names.addAll(referencedRuleProvidersInDnsKey(key));
    }
  }
  return names;
}

dynamic _plainYaml(dynamic value) {
  if (value is Map) {
    return {
      for (final entry in value.entries) '${entry.key}': _plainYaml(entry.value)
    };
  }
  if (value is List) return value.map(_plainYaml).toList();
  return value;
}

Iterable<String> _rules(dynamic config, {bool includeDisabled = true}) sync* {
  for (final rule in config['rules'] as List? ?? []) {
    if (rule is String) {
      yield rule;
    } else if (includeDisabled) {
      final text = disabledRuleText(rule);
      if (text != null) yield text;
    }
  }
  for (final rules in (config['sub-rules'] as Map? ?? {}).values) {
    for (final rule in rules as List? ?? []) {
      if (rule is String) yield rule;
    }
  }
}

bool _dnsReferencesProvider(dynamic config, String name) {
  final dns = config is Map ? config['dns'] : null;
  final policy = dns is Map ? dns['nameserver-policy'] : null;
  if (policy is! Map) return false;
  final pattern = _dnsReference(name);
  return policy.keys.any((key) => key is String && pattern.hasMatch(key));
}

bool _isProviderReferenced(dynamic config, String name,
    {required bool includeDisabledRules}) {
  return _rules(config, includeDisabled: includeDisabledRules)
          .any((rule) => _reference(name).hasMatch(rule)) ||
      _dnsReferencesProvider(config, name);
}

bool isRuleProviderReferencedInConfig(String content, String name,
    {bool includeDisabledRules = true}) {
  final config = loadYaml(content);
  if (config is! Map) return false;
  return _isProviderReferenced(config, name,
      includeDisabledRules: includeDisabledRules);
}

RuleProviderReferences countRuleProviderReferences(String content, String name,
    {bool includeDisabledRules = true}) {
  final config = loadYaml(content);
  if (config is! Map) {
    return const RuleProviderReferences(rules: 0, subRules: 0, dns: 0);
  }
  final ref = _reference(name);
  var rulesCount = 0;
  for (final rule in config['rules'] as List? ?? []) {
    final text = rule is String
        ? rule
        : includeDisabledRules
            ? disabledRuleText(rule)
            : null;
    if (text != null && ref.hasMatch(text)) rulesCount++;
  }
  var subRulesCount = 0;
  for (final rules in (config['sub-rules'] as Map? ?? {}).values) {
    for (final rule in rules as List? ?? []) {
      if (rule is String && ref.hasMatch(rule)) subRulesCount++;
    }
  }
  var dnsCount = 0;
  final dns = config['dns'];
  final policy = dns is Map ? dns['nameserver-policy'] : null;
  if (policy is Map) {
    final dnsPattern = _dnsReference(name);
    for (final key in policy.keys) {
      if (key is String && dnsPattern.hasMatch(key)) dnsCount++;
    }
  }
  return RuleProviderReferences(
      rules: rulesCount, subRules: subRulesCount, dns: dnsCount);
}

String setConfigRuleProviderEnabled(String content, String name, bool enabled) {
  final providers = configRuleProviders(content);
  final provider = providers[name];
  if (provider == null) {
    throw const FormatException('规则集不存在');
  }
  if (isConfigRuleProviderEnabled(provider) == enabled) return content;
  if (!enabled) {
    final config = loadYaml(content);
    if (_isProviderReferenced(config, name, includeDisabledRules: false)) {
      throw const FormatException('该规则集仍被已启用的规则或 DNS 策略引用，请先关闭或修改相关引用');
    }
    provider[ruleProviderDisabledKey] = true;
  } else {
    provider.remove(ruleProviderDisabledKey);
  }
  return (YamlEditor(content)..update(['rule-providers'], providers))
      .toString();
}

String enableRuleProvidersForRule(String content, String ruleText) {
  final names = referencedRuleProvidersInRule(ruleText);
  if (names.isEmpty) return content;
  final providers = configRuleProviders(content);
  var changed = false;
  for (final name in names) {
    final provider = providers[name];
    if (provider != null && !isConfigRuleProviderEnabled(provider)) {
      provider.remove(ruleProviderDisabledKey);
      changed = true;
    }
  }
  if (!changed) return content;
  return (YamlEditor(content)..update(['rule-providers'], providers))
      .toString();
}

String disableUnusedRuleProvidersForRule(String content, String ruleText) {
  final names = referencedRuleProvidersInRule(ruleText);
  if (names.isEmpty) return content;
  final providers = configRuleProviders(content);
  final config = loadYaml(content);
  if (config is! Map) return content;
  var changed = false;
  for (final name in names) {
    final provider = providers[name];
    if (provider != null &&
        isConfigRuleProviderEnabled(provider) &&
        !_isProviderReferenced(config, name, includeDisabledRules: false)) {
      provider[ruleProviderDisabledKey] = true;
      changed = true;
    }
  }
  if (!changed) return content;
  return (YamlEditor(content)..update(['rule-providers'], providers))
      .toString();
}

String deleteOrphanedRuleProvidersForRule(String content, String ruleText) {
  final names = referencedRuleProvidersInRule(ruleText);
  if (names.isEmpty) return content;
  final providers = configRuleProviders(content);
  final config = loadYaml(content);
  if (config is! Map) return content;
  var changed = false;
  for (final name in names) {
    if (providers.containsKey(name) &&
        !_isProviderReferenced(config, name, includeDisabledRules: true)) {
      providers.remove(name);
      changed = true;
    }
  }
  if (!changed) return content;
  final editor = YamlEditor(content);
  if (providers.isEmpty) {
    editor.remove(['rule-providers']);
  } else {
    editor.update(['rule-providers'], providers);
  }
  return editor.toString();
}

String updateConfigRuleProvider(
    String content, String name, Map<String, dynamic> provider,
    {String? oldName}) {
  name = name.trim();
  if (name.isEmpty || RegExp(r'[,()\r\n]').hasMatch(name)) {
    throw const FormatException('名称不能为空，且不能包含逗号、括号或换行');
  }
  final providers = configRuleProviders(content);
  if (oldName != null && !providers.containsKey(oldName)) {
    throw const FormatException('原规则集不存在');
  }
  if (name != oldName && providers.containsKey(name)) {
    throw const FormatException('规则集名称已存在');
  }
  final type = provider['type'];
  final behavior = provider['behavior'];
  final format = provider['format'] ?? 'yaml';
  if (!['http', 'file', 'inline'].contains(type) ||
      !['domain', 'ipcidr', 'classical'].contains(behavior) ||
      !['yaml', 'text', 'mrs'].contains(format)) {
    throw const FormatException('请选择有效的来源、行为和格式');
  }
  if (format == 'mrs' && (behavior == 'classical' || type == 'inline')) {
    throw const FormatException('MRS 仅支持远程或文件来源的 domain / ipcidr 规则集');
  }
  if (type == 'http') {
    final url = Uri.tryParse('${provider['url'] ?? ''}');
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty) {
      throw const FormatException('请输入有效的 HTTP / HTTPS 下载链接');
    }
    final interval = provider['interval'];
    if (interval != null && (interval is! int || interval < 0)) {
      throw const FormatException('更新间隔必须是非负整数');
    }
  }
  final path = '${provider['path'] ?? ''}'.trim();
  if (type == 'file' && path.isEmpty) throw const FormatException('请输入本地文件路径');
  final effectivePath = oldName == null && type == 'http' && path.isEmpty
      ? defaultRuleProviderPath(name, format as String)
      : path;
  if (effectivePath.isNotEmpty &&
      providers.entries.any((entry) =>
          entry.key != oldName && entry.value['path'] == effectivePath)) {
    throw const FormatException('规则集文件路径已被使用');
  }
  if (type == 'inline') {
    final payload = provider['payload'];
    if (payload is! List ||
        payload.isEmpty ||
        payload.any((value) => value is! String || value.trim().isEmpty)) {
      throw const FormatException('请填写内嵌规则，每行一条');
    }
  }
  final saved = Map<String, dynamic>.from(provider);
  if (oldName == null && type == 'http' && path.isEmpty) {
    saved['path'] = effectivePath;
  }
  if (oldName != null &&
      !saved.containsKey(ruleProviderDisabledKey) &&
      providers[oldName]!.containsKey(ruleProviderDisabledKey)) {
    saved[ruleProviderDisabledKey] =
        providers[oldName]![ruleProviderDisabledKey];
  }
  final next = <String, dynamic>{};
  for (final entry in providers.entries) {
    next[entry.key == oldName ? name : entry.key] =
        entry.key == oldName ? saved : entry.value;
  }
  if (oldName == null) next[name] = saved;
  final editor = YamlEditor(content)..update(['rule-providers'], next);
  if (oldName != null && oldName != name) {
    final config = loadYaml(content) as Map;
    String rename(String rule) => rule.replaceAllMapped(
        _reference(oldName), (match) => '${match[1]}RULE-SET,$name');
    if (config['rules'] is List) {
      editor.update(
          ['rules'],
          (config['rules'] as List).map((entry) {
            final rule = ConfigRule.fromYaml(entry);
            return ConfigRule(rename(rule.text), enabled: rule.enabled)
                .toYaml();
          }).toList());
    }
    final subRules = config['sub-rules'];
    if (subRules is Map) {
      for (final entry in subRules.entries) {
        editor.update(['sub-rules', entry.key],
            [for (final rule in entry.value as List) rename(rule as String)]);
      }
    }
    final dns = config['dns'];
    final policy = dns is Map ? dns['nameserver-policy'] : null;
    if (policy is Map) {
      final dnsPattern = _dnsReference(oldName);
      var dnsChanged = false;
      final renamedPolicy = <String, dynamic>{};
      for (final entry in policy.entries) {
        final key = entry.key;
        final value = _plainYaml(entry.value);
        if (key is String && dnsPattern.hasMatch(key)) {
          final nextKey = key.replaceAllMapped(
              dnsPattern, (match) => '${match[1]}rule-set:$name');
          renamedPolicy[nextKey] = value;
          dnsChanged = true;
        } else {
          renamedPolicy['$key'] = value;
        }
      }
      if (dnsChanged) {
        editor.update(['dns', 'nameserver-policy'], renamedPolicy);
      }
    }
  }
  return editor.toString();
}

String deleteConfigRuleProvider(String content, String name) {
  final config = loadYaml(content) as Map;
  if (_isProviderReferenced(config, name, includeDisabledRules: true)) {
    throw const FormatException('该规则集仍被规则或 DNS 策略引用，请先修改或删除对应引用');
  }
  final providers = configRuleProviders(content)..remove(name);
  return (YamlEditor(content)..update(['rule-providers'], providers))
      .toString();
}

String applyRuleEditWithProvider(
  String content, {
  required List<ConfigRule> nextRules,
  required String Function(String content, List<ConfigRule> rules) saveRules,
  String? oldRuleText,
  String? newRuleText,
  bool ruleEnabled = true,
  String? providerName,
  String? providerOldName,
  Map<String, dynamic>? provider,
}) {
  if (newRuleText == null) {
    var next = saveRules(content, nextRules);
    if (oldRuleText != null) {
      next = deleteOrphanedRuleProvidersForRule(next, oldRuleText);
      next = disableUnusedRuleProvidersForRule(next, oldRuleText);
    }
    return next;
  }
  var next = content;
  final isRename = provider != null &&
      providerName != null &&
      providerOldName != null &&
      providerOldName != providerName;
  if (isRename) {
    next = saveRules(next, nextRules);
    next = updateConfigRuleProvider(next, providerName, provider,
        oldName: providerOldName);
  } else {
    if (provider != null && providerName != null) {
      next = updateConfigRuleProvider(next, providerName, provider,
          oldName: providerOldName);
    }
    next = saveRules(next, nextRules);
    if (oldRuleText != null && oldRuleText != newRuleText) {
      next = deleteOrphanedRuleProvidersForRule(next, oldRuleText);
      next = disableUnusedRuleProvidersForRule(next, oldRuleText);
    }
  }
  final effectiveRuleText = isRename
      ? newRuleText.replaceAllMapped(_reference(providerOldName),
          (match) => '${match[1]}RULE-SET,$providerName')
      : newRuleText;
  if (ruleEnabled) {
    next = enableRuleProvidersForRule(next, effectiveRuleText);
  } else {
    next = disableUnusedRuleProvidersForRule(next, effectiveRuleText);
  }
  return next;
}
