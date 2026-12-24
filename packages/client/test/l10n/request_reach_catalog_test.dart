import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (language, copy) in [
    (
      'en',
      {
        'requestStepNotSet': 'Not set yet',
        'requestReachNotSent': 'Not sent to anyone yet',
        'requestReachLiveInField': 'Live in the Field',
        'requestPinnedFacts': 'Pinned · {count}',
        'requestHelpersNoneYet': 'None yet — accept an offer to add one',
      },
    ),
    (
      'ru',
      {
        'requestStepNotSet': 'Не задан',
        'requestReachNotSent': 'Ещё никому не отправлен',
        'requestReachLiveInField': 'Виден в Поле',
        'requestPinnedFacts': 'Закреплено · {count}',
        'requestHelpersNoneYet': 'Пока нет — примите отклик',
      },
    ),
  ]) {
    test(
      'the $language catalog supplies the status rows and pluralized Reach copy',
      () {
        final catalog = _readCatalog(language);
        expect({for (final key in copy.keys) key: catalog[key]}, copy);
        final forwarded = catalog['requestReachForwardedTo'];
        expect(forwarded, isA<String>());
        expect(forwarded, contains(RegExp(r'\{count,\s*plural,')));
        expect(
          forwarded,
          contains(
            RegExp(
              language == 'ru'
                  ? r'few\s*\{(?:[^{}]|\{count\})*людям'
                  : r'other\s*\{(?:[^{}]|\{count\})*people',
            ),
          ),
        );
      },
    );
  }
  for (final language in ['en', 'ru']) {
    test(
      'the $language catalog retires the standalone Reach hint and pencil instruction',
      () {
        final catalog = _readCatalog(language);
        const obsolete = {
          'beaconLiveSentToNobodyHint',
          'beaconHudStepEmptyEditable',
        };
        expect(
          catalog.keys.where(
            (key) => obsolete.contains(key.replaceFirst(RegExp('^@'), '')),
          ),
          isEmpty,
        );
      },
    );
  }
}

Map<String, dynamic> _readCatalog(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;
