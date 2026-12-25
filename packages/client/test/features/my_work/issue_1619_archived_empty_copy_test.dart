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
    'archived empty EN copy says archiving is manual (#1619)',
    (tester) async {
      final l10n = await _pumpArchived(tester);
      expect(find.text(l10n.myWorkEmptyArchivedBody), findsOneWidget);
      expect(
        l10n.myWorkEmptyArchivedBody,
        isNot(contains('move here')),
        reason: 'archiving is not automatic when a request closes',
      );
      expect(
        l10n.myWorkEmptyArchivedBody.toLowerCase(),
        anyOf(contains('archive'), contains('archived')),
      );
    },
  );

  testWidgets(
    'archived empty RU copy at 375×667 matches manual archiving (#1619)',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final l10n = await _pumpArchived(tester, locale: const Locale('ru'));
      expect(find.text(l10n.myWorkEmptyArchivedBody), findsOneWidget);
      expect(
        l10n.myWorkEmptyArchivedBody,
        isNot(contains('переносятся')),
        reason: 'old copy implied automatic moves on close/cancel',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
