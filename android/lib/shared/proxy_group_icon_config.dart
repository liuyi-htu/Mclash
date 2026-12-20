import 'package:yaml/yaml.dart';

enum GroupIconPosition { left, right }

typedef GroupIconSettings = ({
  String? source,
  GroupIconPosition? position,
  bool enabled,
});

const _iconKey = 'icon';
const _inactiveIconKey = 'mclash-inactive-icon';
const _positionKey = 'mclash-icon-position';

Iterable<YamlMap> _iconGroups(String content) sync* {
  final root = loadYaml(content);
  final groups = root is Map ? root['proxy-groups'] : null;
  if (groups is YamlList) yield* groups.nodes.whereType<YamlMap>();
}

Map<String, GroupIconSettings> readProxyGroupIconSettings(String content) => {
      for (final group in _iconGroups(content))
        if (group['name'] is String) group['name'] as String: _settings(group),
    };

GroupIconSettings _settings(YamlMap group) {
  final active = groupIconValue(group[_iconKey]);
  final inactive = groupIconValue(group[_inactiveIconKey]);
  return (
    source: active ?? inactive,
    enabled: active != null || inactive == null,
    position: switch (group[_positionKey]) {
      'left' => GroupIconPosition.left,
      'right' => GroupIconPosition.right,
      _ => null,
    },
  );
}

Map<String, String?> readProxyGroupIcons(String content) =>
    readProxyGroupIconSettings(content)
        .map((name, settings) => MapEntry(name, settings.source));

String? groupIconValue(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String writeProxyGroupIcon(String content, String groupName, String? source,
    {GroupIconPosition? position, bool enabled = true}) {
  YamlMap findGroup(String yaml) =>
      _iconGroups(yaml).firstWhere((group) => group['name'] == groupName,
          orElse: () => throw StateError('代理组已删除或改名'));

  final group = findGroup(content);
  final fields = <String, String?>{
    _iconKey: enabled ? source : null,
    _inactiveIconKey: enabled ? null : source,
    _positionKey: source == null ? null : position?.name,
  };
  var result = content;
  for (final field in fields.entries) {
    final current = identical(content, result) ? group : findGroup(result);
    if (current[field.key] != field.value ||
        (field.value == null && current.containsKey(field.key))) {
      result = _writeField(result, current, field.key, field.value);
    }
  }
  final saved = _settings(findGroup(result));
  if (saved.source != source ||
      saved.position != (source == null ? null : position) ||
      (source != null && saved.enabled != enabled)) {
    throw StateError('无法写入代理组图标，请检查配置格式');
  }
  return result;
}

// Change only the selected fields. Re-editing the full YAML document can
// reject unrelated values or aliases, and can expose its contents in errors.
String _writeField(String content, YamlMap group, String field, String? value) {
  final keys = group.nodes.keys.cast<YamlNode>().toList();
  final index = keys.indexWhere((key) => key.value == field);
  final flow = group.style == CollectionStyle.FLOW;
  final quoted = value == null ? null : "'${value.replaceAll("'", "''")}'";
  if (index < 0) {
    final start = keys.first.span.start;
    final newline = content.contains('\r\n') ? '\r\n' : '\n';
    final separator = flow ? ', ' : '$newline${' ' * start.column}';
    return content.replaceRange(
        start.offset, start.offset, '$field: $quoted$separator');
  }

  final key = keys[index];
  final node = group.nodes[key]!;
  final start = key.span.start.offset;
  final separator = _fieldSeparator.matchAsPrefix(content, key.span.end.offset);
  if (separator == null) {
    throw StateError('无法写入代理组图标，请检查配置格式');
  }
  final valueStart = separator.end;
  // Alias nodes report the span of the anchor, not the alias occurrence.
  final alias = _alias.matchAsPrefix(content, valueStart);
  final empty = node.span.length == 0;
  final startOfValue =
      alias?.start ?? (empty ? valueStart : node.span.start.offset);
  var endOfValue = alias?.end ?? (empty ? valueStart : node.span.end.offset);
  if (startOfValue < valueStart || endOfValue > group.span.end.offset) {
    throw StateError('无法写入代理组图标，请检查配置格式');
  }
  while (endOfValue > startOfValue &&
      (content[endOfValue - 1] == '\n' || content[endOfValue - 1] == '\r')) {
    endOfValue--;
  }
  if (quoted != null) {
    final spacing = startOfValue == valueStart ? ' ' : '';
    return content.replaceRange(startOfValue, endOfValue, '$spacing$quoted');
  }

  if (flow) {
    final next = index + 1 < keys.length
        ? keys[index + 1].span.start.offset
        : group.span.end.offset - 1;
    final following = _comma(content, endOfValue, next);
    if (following != null) {
      return content
          .replaceRange(following, following + 1, '')
          .replaceRange(start, endOfValue, '');
    }
    if (index > 0) {
      final previousKey = keys[index - 1];
      final previous = group.nodes[previousKey]!.span;
      final previousValueStart = _fieldSeparator
          .matchAsPrefix(content, previousKey.span.end.offset)
          ?.end;
      final previousAlias = previousValueStart == null
          ? null
          : _alias.matchAsPrefix(content, previousValueStart);
      final previousEnd = previousAlias?.end ??
          (previous.length == 0
              ? previousValueStart ?? previous.end.offset
              : previous.end.offset);
      final separator = _comma(content, previousEnd, start);
      if (separator == null) {
        throw StateError('无法删除代理组图标，请检查配置格式');
      }
      return content
          .replaceRange(start, endOfValue, '')
          .replaceRange(separator, separator + 1, '');
    }
    return content.replaceRange(start, endOfValue, '');
  }

  final lineStart = content.lastIndexOf('\n', start - 1) + 1;
  final nextLine = content.indexOf('\n', endOfValue);
  final ownLine = content.substring(lineStart, start).trim().isEmpty;
  return content.replaceRange(ownLine ? lineStart : start,
      nextLine == -1 ? content.length : nextLine + (ownLine ? 1 : 0), '');
}

final _fieldSeparator = RegExp(r'[ \t]*:');
final _alias = RegExp(r'[ \t]*\*[^\s,\[\]{}]+');

int? _comma(String content, int start, int end) {
  if (start > end) return null;
  final match = RegExp(r'^(?:[ \t\r\n]|#[^\r\n]*)*,')
      .matchAsPrefix(content.substring(start, end));
  return match == null ? null : start + match.end - 1;
}

bool isGroupIconUrl(String input) {
  final uri = Uri.tryParse(input);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

/// A managed chain may rebuild its group from metadata when members change.
String keepProxyGroupIcons(String content, String previous, Set<String> names) {
  if (names.isEmpty) return content;
  final before = readProxyGroupIconSettings(previous);
  final after = readProxyGroupIconSettings(content);
  for (final name in names) {
    if (before[name] case final settings?
        when settings.source != null &&
            after.containsKey(name) &&
            after[name]?.source == null) {
      content = writeProxyGroupIcon(content, name, settings.source,
          position: settings.position, enabled: settings.enabled);
    }
  }
  return content;
}
