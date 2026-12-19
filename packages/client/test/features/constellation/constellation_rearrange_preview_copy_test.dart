import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fixtures/floating_field_test_harness.dart';

/// The «Rearrange everyone» preview tells how many people will move and that
/// the current layout is kept in history.

Map<String, dynamic> _arb(String name) =>
    jsonDecode(File('l10n/$name.arb').readAsStringSync())
        as Map<String, dynamic>;

void main() {
  group(floatingFieldTestGroup, () {
    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'rearrange preview floats on a card and keeps Apply and Cancel (${brightness.name}, ${size.width})',
          (tester) async {
            final actions = <String>[];
            await pumpFloatingFieldControl(
              tester,
              ConstellationRearrangePreviewBar(
                movingCount: 3,
                onApply: () => actions.add('apply'),
                onCancel: () => actions.add('cancel'),
              ),
              size: size,
              brightness: brightness,
            );
            final bar = find.byType(ConstellationRearrangePreviewBar);
            final context = tester.element(bar);
            expect(
              find.text(L10n.of(context)!.constellationRearrangePreview(3)),
              findsOneWidget,
            );
            for (final action in ['cancel', 'apply']) {
              await tester.tap(
                find.byKey(Key('constellation-rearrange-$action')),
              );
              await tester.pumpAndSettle();
            }
            expect(actions, ['cancel', 'apply']);
            expectFloatingCard(
              floatingSurfaces(floatingControlSurfaces(bar)),
              context.tt.card,
              brightness,
            );
          },
        );
      }
    }
  });

  group('rearrange everyone preview copy', () {
    test(
      'English text names the people who will move and the saved layout',
      () {
        expect(
          _arb('app_en')['constellationRearrangePreview'],
          '{n} people will move · your current layout is saved to history',
        );
      },
    );

    test(
      'Russian text names the people who will move and the saved layout',
      () {
        expect(
          _arb('app_ru')['constellationRearrangePreview'],
          'Сдвинется {n} чел. · текущая расстановка сохранится в истории',
        );
      },
    );

    test('the count is a numeric placeholder named n', () {
      final meta =
          _arb('app_en')['@constellationRearrangePreview']
              as Map<String, dynamic>?;

      expect(meta?['placeholders'], contains('n'));
    });
  });
}
