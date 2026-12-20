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
