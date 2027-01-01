import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('meritrank_init loads trust edges only, never polls', () {
    final sql = File(
      'lib/data/database/migration/m0458.dart',
    ).readAsStringSync();
    final body = sql.substring(sql.indexOf('CREATE OR REPLACE FUNCTION'));
    expect(body, contains('FROM user_trust_edge'));
    expect(body, isNot(contains('polling')));
  });
}
