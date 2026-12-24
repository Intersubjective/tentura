@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the short discussion hints regenerate cleanly from both catalogs',
    () async {
      final result = await Process.run('bash', [
        '../../scripts/check-client-l10n.sh',
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');

      String hint(String locale) {
        final catalog =
            jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
                as Map<String, dynamic>;
        return catalog['beaconRoomMessageHint'] as String;
      }

      expect([hint('ru'), hint('en')], ['Сообщение…', 'Message…']);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
