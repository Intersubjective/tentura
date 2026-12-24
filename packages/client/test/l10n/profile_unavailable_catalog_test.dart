import 'package:flutter_test/flutter_test.dart';

import '../support/profile_unavailable_catalog.dart';

void main() {
  for (final (language, alphabet) in [
    ('en', RegExp('[A-Za-z]')),
    ('ru', RegExp('[А-Яа-яЁё]')),
  ]) {
    test(
      '$language catalog supplies the unavailable profile title and explanation',
      () {
        final catalog = readProfileUnavailableCatalog(language);
        for (final key in [
          profileUnavailableTitleKey,
          profileUnavailableBodyKey,
        ]) {
          expect(
            catalog[key],
            isA<String>().having(
              (text) => text,
              'localized text',
              matches(alphabet),
            ),
            reason: '$key must have its own entry in app_$language.arb',
          );
        }
      },
    );
  }
}
