@TestOn('vm')
@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  const expectedByLanguage = {
    'en': {
      'profilePrivateTagsTitle': 'Your private tags',
      'profilePrivateTagsHint': 'Only you see these',
      'profileCanHelpWith': 'Can help with',
      'profileTagSuggestionHint': 'Select tags to add',
    },
    'ru': {
      'profilePrivateTagsTitle': 'Ваши личные метки',
      'profilePrivateTagsHint': 'Видите только вы',
      'profileCanHelpWith': 'Может помочь с',
      'profileTagSuggestionHint': 'Выберите метки, чтобы добавить',
    },
  };
  for (final MapEntry(key: language, value: expected)
      in expectedByLanguage.entries) {
    test(
      '$language catalogs and generated localizations expose profile tag card copy',
      () {
        final catalog =
            jsonDecode(
                  File('l10n/app_$language.arb').readAsStringSync(),
                )
                as Map<String, dynamic>;

        // Probe the generated API at runtime so an absent getter yields an
        // assertion failure, not a compile error that blocks every test.
        final dynamic l10n = lookupL10n(Locale(language));
        final getters = <String, Object? Function()>{
          // The generated member may not exist yet.
          // ignore: avoid_dynamic_calls
          'profilePrivateTagsTitle': () => l10n.profilePrivateTagsTitle,
          // The generated member may not exist yet.
          // ignore: avoid_dynamic_calls
          'profilePrivateTagsHint': () => l10n.profilePrivateTagsHint,
          // The generated member may not exist yet.
          // ignore: avoid_dynamic_calls
          'profileCanHelpWith': () => l10n.profileCanHelpWith,
          // The generated member may not exist yet.
          // ignore: avoid_dynamic_calls
          'profileTagSuggestionHint': () => l10n.profileTagSuggestionHint,
        };
        expect(
          {
            for (final key in expected.keys)
              key: (arb: catalog[key], generated: _readGetter(getters[key]!)),
          },
          {
            for (final MapEntry(:key, :value) in expected.entries)
              key: (arb: value, generated: value),
          },
        );
      },
    );
  }

  test('client code no longer uses the retired name-bearing tags heading', () {
    final generated = RegExp(
      r'/_g/|\.(?:g|gql|gr|config|freezed|schema)\.dart$'
      r'|^lib/ui/l10n/l10n(?:_\w+)?\.dart$',
    );
    final retired = RegExp(r'\bprofileYourTagsFor\b');
    final references = <String>[];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || generated.hasMatch(file.path)) {
        continue;
      }
      final lines = file.readAsLinesSync();
      for (var index = 0; index < lines.length; index++) {
        if (retired.hasMatch(lines[index])) {
          references.add('${file.path}:${index + 1}');
        }
      }
    }
    expect(references..sort(), isEmpty);
  });
}

Object? _readGetter(Object? Function() read) {
  try {
    return read();
    // An absent generated getter is the specific condition under test.
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    return null;
  }
}
