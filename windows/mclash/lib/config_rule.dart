const _disabledKey = 'mclash-disabled';

bool isMatchRule(String text) =>
    text.split(',').first.trim().toUpperCase() == 'MATCH';

String? disabledRuleText(Object? value) {
  if (value is Map && value.length == 1 && value[_disabledKey] is String) {
    return value[_disabledKey] as String;
  }
  return null;
}

class ConfigRule {
  const ConfigRule(this.text, {bool enabled = true}) : _enabled = enabled;

  factory ConfigRule.fromYaml(Object? value) {
    final disabled = disabledRuleText(value);
    if (disabled != null) return ConfigRule(disabled, enabled: false);
    if (value is String) return ConfigRule(value);
    throw const FormatException('规则格式无效');
  }

  final String text;
  final bool _enabled;
  bool get isMatch => isMatchRule(text);
  bool get enabled => _enabled || isMatch;

  Object toYaml() => enabled ? text : {_disabledKey: text};
}

/// Returns null when the rule list can be passed through unchanged.
List<Object?>? runtimeRules(Object? value) {
  if (value is! List || !value.any((rule) => disabledRuleText(rule) != null)) {
    return null;
  }
  final rules = <Object?>[];
  for (final entry in value) {
    final disabled = disabledRuleText(entry);
    if (disabled == null) {
      rules.add(entry);
    } else if (isMatchRule(disabled)) {
      rules.add(disabled);
    }
  }
  return rules;
}
