import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';

/// Overrides Field colours independently of the scheme and density tokens.
ThemeData withFieldColourOverrides(ThemeData theme, Map<Symbol, Color> roles) {
  final field = theme.extension<TenturaFieldColors>();
  if (field == null) {
    fail('A Field colour override requires TenturaTheme');
  }
  final overridden = Function.apply(field.copyWith, const [], roles);
  if (overridden is! TenturaFieldColors) {
    fail('copyWith must return Field colours');
  }
  return theme.copyWith(
    extensions: [
      for (final extension in theme.extensions.values)
        if (identical(extension, field)) overridden else extension,
    ],
  );
}
