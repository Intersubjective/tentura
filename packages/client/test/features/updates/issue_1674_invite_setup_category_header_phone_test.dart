// Refs #1674: expanded capability group headers stay readable on phones.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/capability/ui/widget/capability_chip_set.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/phone_surface.dart';

void _expectLabelFullyVisible(WidgetTester tester, String label) {
  final text = find.text(label);
  expect(text, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  expect(paragraph.didExceedMaxLines, isFalse, reason: label);
  expect(
    paragraph.getMaxIntrinsicWidth(double.infinity),
    lessThanOrEqualTo(paragraph.size.width + 0.5),
    reason: '$label clipped horizontally',
  );
}

void main() {
  testWidgets(
    '375×667 RU: logistics group title is not clipped when expanded',
    (
      tester,
    ) async {
      final l10n = L10nRu();
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: CapabilityChipSet(
                selectedSlugs: const {},
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      _expectLabelFullyVisible(tester, l10n.capabilityGroupLogistics);
      expect(
        find.textContaining('Перевозка'),
        findsWidgets,
        reason: 'logistics description line',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
