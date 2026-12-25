import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_filter.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_empty_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

Future<L10n> _pumpArchived(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      home: Scaffold(
        body: MyWorkEmptyBody(
          filter: MyWorkFilter.archived,
          onCreateBeacon: () {},
          onOpenInbox: () {},
          onBrowsePosts: () {},
          onOpenConstellation: () {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return L10n.of(tester.element(find.byType(MyWorkEmptyBody)))!;
}

void main() {
  testWidgets(
    'archived empty EN copy names automatic and manual archiving (#1619)',
    (tester) async {
      final l10n = await _pumpArchived(tester);
      expect(find.text(l10n.myWorkEmptyArchivedBody), findsOneWidget);
      expect(
        l10n.myWorkEmptyArchivedBody,
        allOf(contains('after 7 days'), contains('sooner if you archive')),
        reason: 'the server archives closed Requests after seven days',
      );
    },
  );

  testWidgets(
    'archived empty RU copy at 375×667 names both ways to archive (#1619)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = await _pumpArchived(tester, locale: const Locale('ru'));
      expect(find.text(l10n.myWorkEmptyArchivedBody), findsOneWidget);
      expect(
        l10n.myWorkEmptyArchivedBody,
        allOf(contains('через 7 дней'), contains('или раньше')),
        reason: 'the server archives closed Requests after seven days',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
