import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _kindKeys = {
  'suggestedTieKnowEachOther',
  'suggestedTieFromVouchesTo',
  'suggestedTieToVouchesFrom',
};

const _copy = {
  'suggestedTieAction': 'Suggest a tie',
  'suggestedTieSheetTitle': null,
  'suggestedTieKnowEachOther': 'Know each other',
  'suggestedTieFromVouchesTo': null,
  'suggestedTieToVouchesFrom': null,
  'suggestedTieCreateError': null,
};

void main() {
  final englishArb = _readArb('en');
  for (final (language, name) in [('en', 'English'), ('ru', 'Russian')]) {
    test(
      'suggested tie controls and error have public $name copy',
      () {
        final arb = language == 'en' ? englishArb : _readArb(language);
        for (final MapEntry(:key, value: english) in _copy.entries) {
          expect(
            arb[key],
            isA<String>()
                .having((value) => value.trim(), 'visible copy', isNotEmpty)
                .having(
                  (value) => value,
                  'public terminology',
                  isNot(
                    matches(RegExp('phantom|фантом', caseSensitive: false)),
                  ),
                ),
            reason: 'l10n/app_$language.arb must provide $key',
          );
          if (language == 'en' && english != null) expect(arb[key], english);
          if (language == 'ru' && _kindKeys.contains(key)) {
            expect(arb[key], isNot(englishArb[key]), reason: 'Translate $key');
          }
        }
      },
    );
  }
}

Map<String, dynamic> _readArb(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;
