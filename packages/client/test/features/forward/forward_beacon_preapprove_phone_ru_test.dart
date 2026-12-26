import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/phone_surface.dart';
import '../beacon_view/people_preapproval_test_support.dart';
import 'support/forward_preapproval_test_support.dart';

void main() {
  const ru = Locale('ru');

  testWidgets(
    'a selected approval option fits the Russian share screen on a small phone',
    (tester) async {
      await usePhoneSurface(tester);
      await pumpPreapprovalForwardScreen(tester, locale: ru);
      await openPreapprovalForm(tester);
      final label = find.text(preapprovalLabelRu);
      await checkPreapprovalOption(tester, label);
      expect(label, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('marked Russian share and member rows fit on a small phone', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await withApprovalPeople(
      tester,
      locale: ru,
      includeMembers: true,
      approval: ShareApproval.consumed,
      (_) async {
        for (final row in [
          shareRow(approvedEdgeId),
          memberRow(approvedMember),
        ]) {
          expect(row, findsOneWidget);
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          final marker = approvalMarker(row, ru);
          expect(marker, findsWidgets);
          for (final text
              in tester.widgetList<Widget>(marker).whereType<Text>()) {
            expect(text.overflow, isNot(TextOverflow.ellipsis));
          }
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
