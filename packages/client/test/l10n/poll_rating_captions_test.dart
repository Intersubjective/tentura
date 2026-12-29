import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (locale, against, stronglyFor) in [
    ('en', 'against', 'strongly for'),
    ('ru', 'против', 'очень за'),
  ]) {
    test(
      '$locale localizes both captions for the ends of the poll rating scale',
      () {
        final messages =
            jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
                as Map<String, dynamic>;

        expect(messages['beaconRoomPollAgainst'], against);
        expect(messages['beaconRoomPollStronglyFor'], stronglyFor);
      },
    );
  }
}
