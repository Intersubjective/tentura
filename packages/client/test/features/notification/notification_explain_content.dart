import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';

/// Our own bottom sheet (compact) or dialog (wider).
Finder get explainSheet => find.byWidgetPredicate(
  (widget) => widget is BottomSheet || widget is Dialog,
  description: 'the notification explain sheet or dialog',
);

Finder sheetAction(String label) =>
    find.descendant(of: explainSheet, matching: find.text(label));

/// The texts under [scope], without the two action labels.
List<String> _textsIn(WidgetTester tester, Finder scope, L10n l10n) => tester
    .widgetList<Text>(
      find.descendant(of: scope, matching: find.byType(Text)),
    )
    .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
    .map((text) => text.trim())
    .where(
      (text) =>
          text.isNotEmpty &&
          text != l10n.notificationPromptAllow &&
          text != l10n.notificationPromptDismiss,
    )
    .toList();

/// What a person reads in the explanation: the three push examples, each as
/// its own item, one promise line and the rest (title, explanation).
/// Asserts the meaning of the copy, not its exact wording.
({Set<String> examples, String promise, List<String> other})
expectExplainContent(WidgetTester tester, Finder scope, Locale locale) {
  final ru = locale.languageCode == 'ru';
  final texts = _textsIn(tester, scope, lookupL10n(locale));
  RegExp re(String source) => RegExp(source, caseSensitive: false);

  // The promise is found by what it says (only what concerns the person,
  // can be turned off, in Settings); other texts may name Settings too.
  final promiseParts = [
    re(ru ? 'настройк' : 'settings'),
    re(ru ? 'только|лишь' : r'\bonly\b'),
    re(ru ? 'отключ|выключ|выбрать|измен' : r'\boff\b|disable|choose|change'),
  ];
  final promises = texts
      .where((text) => promiseParts.every((part) => part.hasMatch(text)))
      .toList();
  expect(
    promises,
    hasLength(1),
    reason:
        'one promise line: only what concerns you, can be turned off in '
        'Settings; got $texts',
  );
  final promise = promises.single;

  final topics = <String, bool Function(String)>{
    'someone sends you a request': (text) =>
        re(ru ? 'отправят запрос' : 'sends you a request').hasMatch(text) &&
        !re(ru ? 'разреш|устройств' : 'permission|device').hasMatch(text),
    'someone replies in a request discussion': re(
      ru ? 'ответ' : 'repl|answer',
    ).hasMatch,
    'someone accepts your offer': re(
      ru ? 'прин[яи]|прим[уе]т' : 'accept',
    ).hasMatch,
  };
  final examples = <String>{};
  for (final MapEntry(key: name, value: about) in topics.entries) {
    final items = texts.where(
      (text) =>
          text != promise &&
          about(text) &&
          topics.values.where((other) => other(text)).length == 1,
    );
    expect(
      items,
      isNotEmpty,
      reason: 'a separate example "$name", got $texts',
    );
    examples.addAll(items);
  }
  return (
    examples: examples,
    promise: promise,
    other: texts
        .where((text) => text != promise && !examples.contains(text))
        .toList(),
  );
}
