import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'config_management.dart' show isConfigGroupEnabled;
import 'node_link.dart';
import 'proxy_chain.dart' show savedProxyNodeNames;
import 'subscription_links.dart';

const _superscripts = '⁰¹²³⁴⁵⁶⁷⁸⁹';
const subscriptionSourcesPrefix = '# Mclash 订阅来源: ';

List<String>? readSubscriptionSourceLinks(String? content) {
  if (content == null || content.trim().isEmpty) return null;
  final clean = content.startsWith('\uFEFF') ? content.substring(1) : content;
  for (final line in clean.split('\n')) {
    if (!line.startsWith(subscriptionSourcesPrefix)) continue;
    try {
      final decoded =
          jsonDecode(line.substring(subscriptionSourcesPrefix.length));
      if (decoded is! List || decoded.isEmpty) return null;
      final links = <String>[];
      for (final item in decoded) {
        if (item is! String || item.trim().isEmpty) return null;
        links.add(item.trim());
      }
      return links;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
  return null;
}

/// The old numeric prefix is still present in profiles saved before the
/// superscript format was introduced.
(int, String)? subscriptionNodeOrigin(String name, int count) {
  if (count <= 0) return null;
  if (count == 1) return (0, name);
  final caret = name.indexOf('^');
  final dash = name.indexOf('-');
  final digits = caret > 0
      ? name.substring(0, caret).split('').map(_superscripts.indexOf).toList()
      : const <int>[];
  final modern = digits.isNotEmpty && digits.every((digit) => digit >= 0);
  final separator = modern ? caret : dash;
  if (separator <= 0) return null;
  final index = int.tryParse(modern ? digits.join() : name.substring(0, dash));
  if (index == null || index < 1 || index > count) return null;
  return (index - 1, name.substring(separator + 1));
}

List<String> singlePageSubscriptionLinks(String? url) {
  if (url == null || url.trim().isEmpty) return const [];
  try {
    return subscriptionLinks(url);
  } on FormatException {
    return const [];
  }
}

List<String>? singlePageEffectiveSources(
  String content, {
  List<String>? sourceLinks,
}) {
  var manual = const <String>{};
  try {
    manual = readManualNodeNames(content).toSet();
  } on FormatException {
    manual = const <String>{};
  } on TypeError {
    manual = const <String>{};
  }
  final nonManual = savedProxyNodeNames(content)
      .where((name) => !manual.contains(name))
      .toList();
  bool matches(List<String> candidate) {
    if (candidate.isEmpty) return false;
    if (nonManual.isEmpty || candidate.length == 1) return true;
    return nonManual.every(
        (name) => subscriptionNodeOrigin(name, candidate.length) != null);
  }

  final embedded = readSubscriptionSourceLinks(content);
  if (embedded != null && matches(embedded)) return embedded;
  if (sourceLinks != null && matches(sourceLinks)) return sourceLinks;
  return null;
}

int singlePageSourceCount(
  String content,
  int airportCount, {
  List<String>? sourceLinks,
}) {
  final sources = singlePageEffectiveSources(content, sourceLinks: sourceLinks);
  if (sources != null && sources.isNotEmpty) return sources.length;
  if (airportCount <= 1) return airportCount;
  var manual = const <String>{};
  try {
    manual = readManualNodeNames(content).toSet();
  } on FormatException {
    manual = const <String>{};
  } on TypeError {
    manual = const <String>{};
  }
  final nonManual = savedProxyNodeNames(content)
      .where((name) => !manual.contains(name))
      .toList();
  if (nonManual.isNotEmpty &&
      nonManual.every(
          (name) => subscriptionNodeOrigin(name, airportCount) == null)) {
    return 1;
  }
  return airportCount;
}

String singlePageNodeDisplayName(String name, {required int sourceCount}) =>
    subscriptionNodeOrigin(name, sourceCount)?.$2 ?? name;

List<List<String>> singlePageNodeCategories(
  String content,
  int airportCount, {
  List<String>? profileLinks,
  List<String>? sourceLinks,
}) {
  var manual = const <String>{};
  try {
    manual = readManualNodeNames(content).toSet();
  } on FormatException {
    // The profile YAML can still be valid if this optional comment is damaged.
  } on TypeError {
    // Older imported profiles may contain an unrelated comment with this prefix.
  }
  final categories = List.generate(airportCount + 1, (_) => <String>[]);
  final names = savedProxyNodeNames(content);
  if (airportCount == 0) {
    categories.first.addAll(names);
    return categories;
  }
  final effectiveSources =
      singlePageEffectiveSources(content, sourceLinks: sourceLinks);
  if (effectiveSources != null &&
      effectiveSources.isNotEmpty &&
      profileLinks != null &&
      profileLinks.length == airportCount) {
    final uiIndexByUrl = {
      for (var i = 0; i < profileLinks.length; i++) profileLinks[i]: i,
    };
    for (final name in names) {
      if (manual.contains(name)) {
        categories.first.add(name);
      } else if (subscriptionNodeOrigin(name, effectiveSources.length)
          case (final sourceIndex, _)) {
        final uiIndex = uiIndexByUrl[effectiveSources[sourceIndex]];
        if (uiIndex != null) {
          categories[uiIndex + 1].add(name);
        }
      }
    }
    return categories;
  }
  final unmatched = <String>[];
  var matchedPrefixed = false;
  for (final name in names) {
    if (manual.contains(name)) {
      categories.first.add(name);
    } else if (subscriptionNodeOrigin(name, airportCount)
        case (final index, _)) {
      matchedPrefixed = true;
      categories[index + 1].add(name);
    } else {
      unmatched.add(name);
    }
  }
  if (!matchedPrefixed && unmatched.isNotEmpty && airportCount >= 2) {
    categories[1].addAll(unmatched);
  }
  return categories;
}

Map<String, Set<String>> singlePageGroupMembers(String content) {
  try {
    final doc = loadYaml(content);
    if (doc is! Map) return const {};
    final groups = doc['proxy-groups'];
    if (groups is! List) return const {};
    final result = <String, Set<String>>{};
    for (final group in groups) {
      if (group is! Map) continue;
      if (!isConfigGroupEnabled(group)) continue;
      final name = group['name'];
      if (name is! String || name.trim().isEmpty) continue;
      final proxies = group['proxies'];
      result[name] = {
        if (proxies is List)
          for (final member in proxies)
            if (member is String) member,
      };
    }
    return result;
  } catch (_) {
    return const {};
  }
}

Map<String, String> singlePageGroupTypes(String content) {
  try {
    final doc = loadYaml(content);
    if (doc is! Map) return const {};
    final groups = doc['proxy-groups'];
    if (groups is! List) return const {};
    final result = <String, String>{};
    for (final group in groups) {
      if (group is! Map) continue;
      if (!isConfigGroupEnabled(group)) continue;
      final name = group['name'];
      if (name is! String || name.trim().isEmpty) continue;
      final type = group['type']?.toString().trim().toLowerCase() ?? '';
      if (type.isNotEmpty) result[name] = type;
    }
    return result;
  } catch (_) {
    return const {};
  }
}
