import 'package:flutter/material.dart';

import '../core/models.dart';
import 'interface_strings_en.dart';
import 'subscription_filter.dart'
    show aiServiceGroup, domesticGroup, foreignGroup;

class InterfaceLanguageScope extends InheritedWidget {
  const InterfaceLanguageScope({required super.child, super.key});

  @override
  bool updateShouldNotify(InterfaceLanguageScope oldWidget) => false;
}

extension InterfaceStrings on BuildContext {
  bool get usesEnglish =>
      Localizations.maybeLocaleOf(this)?.languageCode == 'en' &&
      dependOnInheritedWidgetOfExactType<InterfaceLanguageScope>() != null;

  String tr(String text) => usesEnglish ? _translateEnglish(text) : text;

  String? trOptional(String? text) => text == null ? null : tr(text);

  String proxyGroupLabel(String name) => switch (name) {
        domesticGroup || foreignGroup || aiServiceGroup || 'AI 服务' => tr(name),
        _ => name,
      };

  String configProfileLabel(ConfigProfile profile) =>
      profile.isSubscription && profile.name == defaultSubscriptionProfileName
          ? tr(profile.name)
          : profile.name;

  String subscriptionProviderLabel(
      ConfigProfile profile, String link, int index) {
    final name = profile.subscriptionNameFor(link, index);
    if (profile.subscriptionNames[link]?.trim().isNotEmpty == true) {
      return name;
    }
    return (profile.url ?? '').contains('\n')
        ? tr(name)
        : configProfileLabel(profile);
  }
}

final _han = RegExp(r'[\u3400-\u9FFF]');
final _placeholder = RegExp(r'\{(\d+)\}');
final _translationField = RegExp(r'\{(\d+)(:text)?\}');
final _exceptionPrefix = RegExp(
    r'^(?:Exception|StateError|FormatException|HttpException|Bad state):\s*');

List<_EnglishTemplate> _buildTemplates() {
  final entries = englishInterfaceTemplates.entries.toList()
    ..sort((a, b) => b.key
        .replaceAll(_placeholder, '')
        .length
        .compareTo(a.key.replaceAll(_placeholder, '').length));
  return entries.map((entry) {
    final key = entry.key;
    final pattern = StringBuffer('^');
    final fields = <int, int>{};
    var next = 0;
    for (final placeholder in _placeholder.allMatches(key)) {
      pattern.write(RegExp.escape(key.substring(next, placeholder.start)));
      fields[int.parse(placeholder.group(1)!)] = fields.length + 1;
      pattern.write(r'([\s\S]*?)');
      next = placeholder.end;
    }
    pattern
      ..write(RegExp.escape(key.substring(next)))
      ..write(r'$');
    return _EnglishTemplate(RegExp(pattern.toString()), fields, entry.value);
  }).toList(growable: false);
}

final _templates = _buildTemplates();

class _EnglishTemplate {
  const _EnglishTemplate(this.pattern, this.fields, this.translation);
  final RegExp pattern;
  final Map<int, int> fields;
  final String translation;
}

String _translateEnglish(String text, [int depth = 0]) {
  if (!_han.hasMatch(text) || depth > 4) return text;
  if (englishInterfaceStrings[text] case final exact?) return exact;

  final exception = _exceptionPrefix.firstMatch(text);
  if (exception != null) {
    final message = text.substring(exception.end);
    final translated = _translateEnglish(message, depth + 1);
    return translated == message ? text : translated;
  }

  for (final template in _templates) {
    final match = template.pattern.firstMatch(text);
    if (match == null || match.end != text.length) continue;
    return template.translation.replaceAllMapped(_translationField, (field) {
      final group = template.fields[int.parse(field.group(1)!)]!;
      final value = match.group(group)!;
      return field.group(2) == null
          ? value
          : _translateEnglish(value, depth + 1);
    });
  }

  return text;
}

class UiText extends StatelessWidget {
  const UiText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.softWrap,
    this.overflow,
    this.maxLines,
    this.strutStyle,
    this.textDirection,
    this.locale,
    this.textScaler,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
    this.semanticsIdentifier,
  });

  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final bool? softWrap;
  final TextOverflow? overflow;
  final int? maxLines;
  final StrutStyle? strutStyle;
  final TextDirection? textDirection;
  final Locale? locale;
  final TextScaler? textScaler;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;
  final String? semanticsIdentifier;

  @override
  Widget build(BuildContext context) => Text(
        context.tr(data),
        style: style,
        textAlign: textAlign,
        softWrap: softWrap,
        overflow: overflow,
        maxLines: maxLines,
        strutStyle: strutStyle,
        textDirection: textDirection,
        locale: locale,
        textScaler: textScaler,
        semanticsLabel: semanticsLabel,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
        semanticsIdentifier: semanticsIdentifier,
      );
}
