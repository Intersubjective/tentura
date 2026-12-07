import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/typography_expectations.dart';

void main() {
  testWidgets(
    'Roboto Flex typography bundles loadable font assets',
    (tester) async {
      final families = await readBundledFonts();
      final fonts = families['Roboto Flex'];
      expect(
        fonts,
        isNotEmpty,
        reason: 'Roboto Flex must be in the Flutter font manifest',
      );
      for (final path in fonts!) {
        expect(
          (await rootBundle.load(path)).lengthInBytes,
          greaterThan(0),
          reason: path,
        );
      }
    },
  );
}
