import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Name of the design-system token that sizes the compact leading media slot
/// of Requests list cards (a 56 px square: cropped photo or centred glyph).
const compactMediaSlotTokenName = 'compactMediaSlotSize';

/// Reads the compact Requests media slot size from `context.tt`.
///
/// Looked up by name so every other check in a test file still runs while the
/// token is missing; a missing token fails the calling test with a reason
/// instead of breaking compilation of the whole file.
double compactMediaSlotOf(BuildContext context) {
  final Object tokens = context.tt;
  try {
    final value = (tokens as dynamic).compactMediaSlotSize;
    if (value is double) return value;
    fail('$compactMediaSlotTokenName is not a double token: $value');
  // The token may not exist yet: that is the failure this reports.
  // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    fail(
      'TenturaTokens has no $compactMediaSlotTokenName token: the compact '
      'Requests media slot must come from context.tt, not a literal',
    );
  }
}
