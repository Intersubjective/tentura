// Prospective token getters need dynamic dispatch on the baseline.
// ignore_for_file: avoid_dynamic_calls

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/design_system/tentura_tokens.dart';

import 'support/token_values.dart';

void main() {
  const layouts = [
    (375.0, 16, 56, 104),
    (700.0, 24, 64, 120),
    (1200.0, 32, 64, 120),
  ];

  for (final (width, gutter, appBar, heroAvatar) in layouts) {
    testWidgets(
      'the light theme exposes page and control sizes at ${width.toInt()} px',
      (
        tester,
      ) async {
        final probe = UniqueKey();
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            home: MediaQuery(
              data: MediaQueryData(size: Size(width, 667)),
              child: TenturaResponsiveScope(child: SizedBox(key: probe)),
            ),
          ),
        );

        final context = tester.element(find.byKey(probe));
        final tokens = context.tt;
        expect(Theme.of(context).extension<TenturaTokens>(), same(tokens));
        expect(
          {
            'screenHPadding': tokens.screenHPadding,
            'appBarHeight': tokens.appBarHeight,
            'avatarBigSize': readToken(() => (tokens as dynamic).avatarBigSize),
            'buttonHeight': tokens.buttonHeight,
          },
          {
            'screenHPadding': gutter,
            'appBarHeight': appBar,
            'avatarBigSize': heroAvatar,
            'buttonHeight': 40,
          },
        );
      },
    );
  }
}
