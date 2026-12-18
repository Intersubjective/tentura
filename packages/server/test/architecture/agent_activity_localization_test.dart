import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the server leaves removed person copy to the client', () {
    final matches = <String>[];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      final source = file.readAsStringSync();
      if (source.contains('a removed person')) matches.add(file.path);
    }
    expect(
      matches,
      isEmpty,
      reason: 'Send a removal flag instead of English copy',
    );
  });
}
