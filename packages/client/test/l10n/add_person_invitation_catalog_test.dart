@TestOn('vm')
@Tags(['add-person-lifecycle'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  test(
    'Invite delivery feedback uses paired Russian and English catalog messages',
    () {
      final ru = _messages('ru');
      final en = _messages('en');

      final required = [
        (
          'link copied',
          r'^\s*✓?\s*ссылка скопирована[.!]?\s*$',
          r'^\s*✓?\s*link copied[.!]?\s*$',
        ),
        (
          'link sent',
          r'^\s*✓?\s*ссылка отправлена[.!]?\s*$',
          r'^\s*✓?\s*link sent[.!]?\s*$',
        ),
        (
          'clipboard denial',
          '(?:не удалось|невозможно|не получилось|запрещ|недоступ|вручную).*(?:копир|буфер)|(?:копир|буфер).*(?:запрещ|недоступ|вручную)',
          '(?:couldn.t|can.t|unable to|failed to|cannot).*copy|clipboard.*(?:denied|blocked|unavailable)|copy.*manually',
        ),
      ];
      final missing = [
        for (final (label, russian, english) in required)
          if (!ru.entries.any((entry) {
            final translation = en[entry.key];
            return translation != null &&
                _has(entry.value, russian) &&
                _has(translation, english);
          }))
            label,
      ];
      expect(missing, isEmpty, reason: 'Each message needs a shared ARB key.');
    },
  );

  test(
    'The add-person catalogs generate and provide paired messages in both languages',
    () async {
      final ru = _messages('ru');
      final en = _messages('en');
      expect(en.keys, unorderedEquals(ru.keys));
      final placeholder = RegExp(r'\{[a-zA-Z_]\w*\}');

      // Use messages to find their catalog keys so the feature can reuse
      // existing translations and choose its own names for new keys.
      final required = <(String, Pattern, Pattern)>[
        (
          'add action',
          'Добавить на карту',
          RegExp('^add', caseSensitive: false),
        ),
        (
          'saved heading',
          'ИМЯ теперь на вашей карте',
          RegExp('now on your map', caseSensitive: false),
        ),
        (
          'invite question',
          RegExp(r'пригласить[^?]*\?', caseSensitive: false),
          RegExp(r'invit[^?]*\?', caseSensitive: false),
        ),
        (
          'existing account explanation',
          RegExp('аккаунт.*ссылк|ссылк.*аккаунт', caseSensitive: false),
          RegExp('account.*link|link.*account', caseSensitive: false),
        ),
        (
          'share action',
          'Отправить приглашение…',
          RegExp('send|share|invite', caseSensitive: false),
        ),
        (
          'copy action',
          'Скопировать ссылку',
          RegExp('copy.*link', caseSensitive: false),
        ),
        (
          'skip action',
          'Не сейчас',
          RegExp('not now|later|skip', caseSensitive: false),
        ),
        ('finish action', 'Готово', RegExp('done', caseSensitive: false)),
        (
          'repeat share action',
          'Отправить ещё раз…',
          RegExp('again', caseSensitive: false),
        ),
        (
          'retry action',
          'Повторить',
          RegExp('retry|try again', caseSensitive: false),
        ),
        (
          'invite error',
          'ИМЯ уже на карте. Пригласить можно позже из её карточки.',
          RegExp('already.*map', caseSensitive: false),
        ),
      ];

      final missing = <String>[];
      for (final (label, russian, english) in required) {
        final paired = ru.entries.any((entry) {
          final russianText = entry.value.replaceAll(placeholder, 'ИМЯ');
          if (!_matches(russian, russianText)) return false;
          final englishText = en[entry.key]!;
          return _matches(english, englishText) &&
              placeholder
                  .allMatches(englishText)
                  .map((part) => part[0])
                  .toSet()
                  .containsAll(
                    placeholder.allMatches(entry.value).map((part) => part[0]),
                  );
        });
        if (!paired) missing.add(label);
      }
      missing.addAll(_missingSaveWarnings(ru, en, placeholder));
      await _checkFreshGeneration();
      expect(
        missing,
        isEmpty,
        reason: 'Each message needs a paired ARB entry.',
      );

      // Check both generated delegates as well as the catalog pair.
      for (final (locale, name) in [
        (const Locale('ru'), 'Аня'),
        (const Locale('en'), 'Anna'),
      ]) {
        final l10n = lookupL10n(locale);
        final template = (locale.languageCode == 'ru'
            ? ru
            : en)['personCreateInviteText']!;
        expect(
          l10n.personCreateInviteText(name),
          template.replaceAll(placeholder, name),
        );
      }
    },
  );
}

List<String> _missingSaveWarnings(
  Map<String, String> ru,
  Map<String, String> en,
  RegExp placeholder,
) {
  final fields = [
    ('tags', 'метк|меток|тег', r'\btags?\b'),
    ('note', 'заметк|заметок', r'\bnotes?\b'),
    ('photo', 'фото|снимок', r'\bphotos?\b'),
  ];
  final saveWarnings = <(String, String)>[
    for (final entry in ru.entries)
      if (_isSaveWarning(entry.value, 'ru') &&
          _isSaveWarning(en[entry.key]!, 'en'))
        (entry.value, en[entry.key]!),
  ];

  // A single warning template can name several failed fields using localized
  // field labels. A template that already names a field only covers that field.
  final hasSharedTemplate = saveWarnings.any((pair) {
    final (russian, english) = pair;
    final slots = placeholder
        .allMatches(russian)
        .map((part) => part[0])
        .toSet();
    final englishSlots = placeholder
        .allMatches(english)
        .map((part) => part[0])
        .toSet();
    return slots.length == 1 &&
        englishSlots.length == 1 &&
        englishSlots.containsAll(slots) &&
        fields.every(
          (field) => !_has(russian, field.$2) && !_has(english, field.$3),
        );
  });

  final caption = RegExp(r'^\p{L}+(?: \p{L}+)?$', unicode: true);
  final missing = <String>[];
  for (final (label, russianField, englishField) in fields) {
    final hasWarning = saveWarnings.any(
      (pair) => _has(pair.$1, russianField) && _has(pair.$2, englishField),
    );
    final hasPairedLabel =
        hasSharedTemplate &&
        ru.entries.any(
          (entry) =>
              _has(entry.value, russianField) &&
              _has(en[entry.key]!, englishField) &&
              caption.hasMatch(entry.value) &&
              caption.hasMatch(en[entry.key]!),
        );
    if (!hasWarning && !hasPairedLabel) {
      missing.add('$label partial-save warning');
    }
  }
  return missing;
}

bool _isSaveWarning(String text, String locale) => locale == 'ru'
    ? _has(text, 'сохран|загруз') && _has(text, 'не[ -]|ошиб|сбой')
    : _has(text, 'sav|upload') &&
          _has(
            text,
            r'\b(?:not|unsaved|failed|failure|unable|couldn.t|didn.t|wasn.t|weren.t)\b',
          );

bool _has(String text, String pattern) =>
    RegExp(pattern, caseSensitive: false).hasMatch(text);

bool _matches(Pattern pattern, String text) =>
    pattern is String ? text == pattern : pattern.allMatches(text).isNotEmpty;

Map<String, String> _messages(String locale) {
  final entries =
      jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
          as Map<String, Object?>;
  return {
    for (final entry in entries.entries)
      if (!entry.key.startsWith('@') && entry.value is String)
        entry.key: entry.value! as String,
  };
}

Future<void> _checkFreshGeneration() async {
  final scratch = await Directory.systemTemp.createTemp(
    'tentura-add-person-l10n-',
  );
  addTearDown(() => scratch.delete(recursive: true));
  final path = scratch.path;
  await Directory('$path/l10n').create();
  await File('l10n.yaml').copy('$path/l10n.yaml');
  for (final locale in ['en', 'ru']) {
    final catalog = 'l10n/app_$locale.arb';
    await File(catalog).copy('$path/$catalog');
  }
  await File('$path/pubspec.yaml').writeAsString('''
name: tentura_catalog_validation
environment:
  sdk: ^3.12.0
dependencies:
  flutter:
    sdk: flutter
  flutter_localizations:
    sdk: flutter
flutter:
  generate: true
''');
  await _run('flutter', ['pub', 'get', '--offline'], path);
  await _run('flutter', ['gen-l10n'], path);
  await _run('dart', ['analyze'], path);
}

Future<void> _run(
  String executable,
  List<String> arguments,
  String path,
) async {
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: path,
  );
  final logs = Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  final exitCode = await process.exitCode.timeout(
    const Duration(seconds: 25),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      fail('$executable ${arguments.join(' ')} timed out');
    },
  );
  expect(exitCode, 0, reason: (await logs).join('\n'));
}
