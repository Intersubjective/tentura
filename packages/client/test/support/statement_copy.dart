// Finds statement copy on screen through the localization catalogs, so the
// tests pin what a person reads and not how a message key is called.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _icons = RegExp(
  r'[\u{E000}-\u{F8FF}\u{F0000}-\u{10FFFF}]',
  unicode: true,
);
final _edges = RegExp(
  r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$',
  unicode: true,
);
final _placeholder = RegExp(r'\{\w+\}');
final _letters = RegExp(r'\p{L}', unicode: true);

/// [text] without [data] (names, quotes), icons and edge punctuation.
String copyOf(String text, [Iterable<String> data = const []]) {
  var copy = text.replaceAll(_icons, ' ');
  final longestFirst = data.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final part in longestFirst) {
    copy = copy.replaceAll(part, ' ');
  }
  return copy.replaceAll(RegExp(r'\s+'), ' ').replaceAll(_edges, '');
}

class StatementCopy {
  StatementCopy(this.locale)
    : _messages = _read(locale.languageCode),
      _english = _read('en');

  final Locale locale;
  final Map<String, String> _messages;
  final Map<String, String> _english;

  static Map<String, String> _read(String language) => {
    for (final MapEntry(:key, :value)
        in (jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                as Map<String, dynamic>)
            .entries)
      if (!key.startsWith('@') && value is String) key: value,
  };

  Set<String> _where(bool Function(String key, String english) test) => {
    for (final MapEntry(:key, :value) in _english.entries)
      if (test(key, value))
        if (_messages[key] case final message?)
          copyOf(message.replaceAll(_placeholder, ' ')),
  }..remove('');

  /// The label that marks text a person wrote about themselves.
  Set<String> get selfDescription {
    final labels = _where(
      (_, english) =>
          copyOf(english.replaceAll(_placeholder, ' ')).toLowerCase() ==
          'self-description',
    );
    expect(
      labels,
      isNotEmpty,
      reason: 'The ${locale.languageCode} catalog has no Self-description',
    );
    return labels;
  }

  Set<String> get retry =>
      _where((_, english) => english == 'Retry' || english == 'Try again');

  /// Whether [text], apart from [data], is a message of this locale.
  bool knows(String text, [Iterable<String> data = const []]) {
    final copy = copyOf(text, data);
    // An avatar without a photo draws initials.
    if (copy.length <= 2) return true;
    return _messages.values.any((message) {
      final parts = message.split(_placeholder);
      if (_letters.allMatches(parts.join()).length < 3) return false;
      return copyOf(parts.join(' ')) == copy ||
          (parts.length > 1 &&
              RegExp(
                '^${parts.map(RegExp.escape).join('.+')}\$',
                dotAll: true,
              ).hasMatch(text));
    });
  }
}

String _textOf(Widget widget) => widget is RichText
    ? widget.text.toPlainText(includePlaceholders: false)
    : (widget as EditableText).controller.text;

/// All text on screen, in tree order, without icons.
List<String> textsOnScreen(WidgetTester tester) => [
  for (final widget in tester.widgetList(
    find.byWidgetPredicate((w) => w is RichText || w is EditableText),
  ))
    if (_textOf(widget) case final text
        when _letters.hasMatch(text.replaceAll(_icons, '')))
      text,
];

/// [texts] without one occurrence of each of [others].
List<String> textsBeyond(List<String> texts, List<String> others) {
  final rest = [...texts];
  others.forEach(rest.remove);
  return rest;
}

/// Text on screen that reads as one of [copies] apart from [data].
Finder findCopy(Set<String> copies, [Iterable<String> data = const []]) =>
    find.byWidgetPredicate(
      (widget) =>
          widget is RichText &&
          copies.contains(copyOf(widget.text.toPlainText(), data)),
      description: 'copy $copies',
    );

Finder findWords(String words) =>
    find.textContaining(words, findRichText: true);
