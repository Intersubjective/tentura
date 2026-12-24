import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../features/constellation/fixtures/floating_field_test_harness.dart';

void registerFloatingShadowProbe(
  List<BoxShadow> Function(Brightness) floating,
) {
  for (final brightness in Brightness.values) {
    test('floating shadow paints the ${brightness.name} recipe', () {
      expect([floating(brightness)], paintsFloatingShadow(brightness));
    });
  }
}
