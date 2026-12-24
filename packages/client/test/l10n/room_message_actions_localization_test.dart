import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/room_message_actions_copy.dart';

const _key = 'roomMessageActionsFor';

void main() {
  for (final language in ['en', 'ru']) {
    test('The $language ARB supplies the generated author-specific label', () {
      final path = 'l10n/app_$language.arb';
      final arb =
          jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      final template = arb[_key];
      expect(template, isA<String>(), reason: '$path must define $_key');
      final copy = template! as String;
      expect(copy, contains('{name}'));
      if (language == 'en') {
        expect(copy, "Actions for {name}'s reply");
      }
      final l10n = lookupL10n(Locale(language));
      for (final name in ['Ann', 'Мария']) {
        expect(
          roomMessageActionsCopy(l10n, name),
          copy.replaceAll('{name}', name),
        );
      }
    });
  }
}
