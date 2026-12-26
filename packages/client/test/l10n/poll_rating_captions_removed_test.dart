import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The range poll has numbered segments, so its scale captions are gone from
// the message catalogues too.
void main() {
  for (final locale in ['en', 'ru']) {
    test('$locale has no captions for the ends of the poll rating scale', () {
      final messages =
          jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
              as Map<String, dynamic>;

      expect(messages.keys, isNot(contains('beaconRoomPollAgainst')));
      expect(messages.keys, isNot(contains('beaconRoomPollStronglyFor')));
    });
  }
}
