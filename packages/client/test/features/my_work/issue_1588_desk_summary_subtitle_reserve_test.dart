import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/components/tentura_page_title.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';

import 'requests_title_test_support.dart';

void main() {
  setUpRequestsTitleTests();

  testWidgets(
    'filter chips stay aligned when the desk summary line is empty (#1588)',
    (tester) async {
      final desk = stubRequestsDesk(loadedRequests(needsYou: 1, finished: 3));
      await mountRequests(tester, desk);
      final chipsWithSummary = tester.getRect(requestsChipRow).top;
      expect(
        tester.widget<TenturaPageTitle>(requestsPageTitle).reserveSubtitleLine,
        isTrue,
      );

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

  testWidgets(
    'RU 375×667 keeps the summary line reserved on an empty desk section (#1588)',
    (tester) async {
      final desk = stubRequestsDesk(
        loadedRequests(needsYou: 1).copyWith(filter: MyWorkFilter.helpOffered),
      );
      await mountRequests(
        tester,
        desk,
        size: requestsPhone,
        locale: const Locale('ru'),
      );
      expect(_summaryEmpty(tester), isTrue);
      expect(find.text('Запросы'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

bool _summaryEmpty(WidgetTester tester) {
  final title = tester.widget<TenturaPageTitle>(requestsPageTitle);
  return title.subtitle == null || title.subtitle!.isEmpty;
}
