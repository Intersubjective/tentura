import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_page_title.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';

import 'requests_setup_test_support.dart';
import 'requests_title_test_support.dart';

void main() {
  setUpRequestsTitleTests();

  testWidgets(
    'filter chips stay aligned when the desk summary line is empty (#1588)',
    (tester) async {
      final desk = stubRequestsDesk(loadedRequests(needsYou: 1, finished: 3));
      await mountRequests(tester, desk);
      final chipsWithSummary = tester.getRect(requestsChipRow).top;
      desk.setFilter(MyWorkFilter.helpOffered);
      await tester.pumpAndSettle();
      expect(_summaryEmpty(tester), isTrue);

      expect(
        tester.getRect(requestsChipRow).top,
        closeTo(chipsWithSummary, 0.5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  // The reporter's header: a summary long enough to push the setup chip onto
  // its own line. A blank reserved line left the chip beside it (42 dp jump).
  for (final locale in const [Locale('ru'), Locale('en')]) {
    testWidgets(
      '${locale.languageCode} 375×667 with the setup chip: no jump on Drafts '
      '(#1588)',
      (tester) async {
        final desk = stubRequestsDesk(
          loadedRequests(inProgress: 10, finished: 2, drafts: 1),
        );
        await mountRequestsWithSetup(
          tester,
          desk: desk,
          size: const Size(375, 667),
          locale: locale,
        );
        final chips = tester.getRect(requestsChipRow).top;
        final chip = tester.getTopLeft(find.byType(TenturaSetupChip));

        desk.setFilter(MyWorkFilter.drafts);
        await tester.pumpAndSettle();

        expect(tester.getRect(requestsChipRow).top, closeTo(chips, 0.5));
        expect(tester.getTopLeft(find.byType(TenturaSetupChip)), chip);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

bool _summaryEmpty(WidgetTester tester) {
  final title = tester.widget<TenturaPageTitle>(requestsPageTitle);
  return title.subtitle == null || title.subtitle!.isEmpty;
}
