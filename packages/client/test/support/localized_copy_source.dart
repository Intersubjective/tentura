import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The UI/clipboard assertions alone cannot detect an identical literal.
/// Catch direct duplicate Dart strings outside the generated locale files.
void expectNoDirectCopyLiteral(String copy) {
  final files = Directory('lib').listSync(recursive: true).whereType<File>();
  final needle = RegExp.escape(copy);
  final literal = RegExp('(?:[\'"])$needle');
  final duplicates = [
    for (final file in files)
      if (file.path.endsWith('.dart') &&
          !file.path.startsWith('lib/ui/l10n/') &&
          literal.hasMatch(file.readAsStringSync().replaceAll(r"\'", "'")))
        file.path,
  ];
  expect(duplicates, isEmpty, reason: 'Read this copy from l10n: $copy');
}
