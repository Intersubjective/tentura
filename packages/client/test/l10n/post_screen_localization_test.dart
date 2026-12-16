import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  const messages = {
    'en': ('Post', 'Post details', 'Your post'),
    'ru': ('Пост', 'О посте', 'Ваш пост'),
  };
  for (final MapEntry(key: language, value: (title, details, owner))
      in messages.entries) {
    test(
      '$language: Post title, details action and author label are localized',
      () {
        final catalog =
            jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                as Map<String, dynamic>;
        const keys = [
          'postScreenTitle',
          'postMenuDetails',
          'postYourPostLabel',
        ];
        expect(
          {for (final key in keys) key: catalog[key]},
          {
            'postScreenTitle': title,
            'postMenuDetails': details,
            'postYourPostLabel': owner,
          },
        );

        final copy = lookupL10n(Locale(language));
        expect(copy.postScreenTitle, title);
        expect(copy.postMenuDetails, details);
        expect(copy.postYourPostLabel, owner);
      },
    );
  }
}
