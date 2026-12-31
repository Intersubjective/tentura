import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news.dart';
import 'package:tentura/features/constellation/ui/dashboard/news/dashboard_news_row.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

final _events = find.byType(DashboardNews);

Finder _in(Finder root, Finder child) =>
    find.descendant(of: root, matching: child);
Finder _row(String title) =>
    _in(_events, find.widgetWithText(DashboardNewsRow, title));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (language, markRead) in [
    ('en', 'Mark as read'),
    ('ru', 'Отметить прочитанным'),
  ]) {
    for (final fullPage in [false, true]) {
      final surface = fullPage ? 'Events → All' : 'Events preview';
      testWidgets(
        '$surface on a $language phone: dismiss one row with assistive technology or keyboard, without a visible cross',
        (
          tester,
        ) async {
          final semantics = tester.ensureSemantics();
          try {
            await launchApp(app.main);
            await pumpSettleBounded(tester);
            final fixture = await bootstrapFixture(
              runId: uniqueRunId('field-events'),
            );
            await logout(tester);
            await loginAs(tester, fixture.authorEmail);
            final title = uniqueRequestTitle('Garden tools');
            final other = uniqueRequestTitle('Foldable chairs');
            await createPublishedBeacon(title: title);
            await createPublishedBeacon(title: other);
            await logout(tester);
            await loginAs(tester, fixture.helperEmail);
            await GetIt.I<SettingsCubit>().setLocalePreference(language);
            await goToPath(tester, kPathConstellation);

            final overview = find.byKey(
              TestIds.key(TestIds.constellationAppBarViewModeOverview),
            );
            await pumpUntilVisible(
              tester,
              overview,
              label: 'Field mode switch',
            );
            if (!finderHasMatch(_events)) await tapAndSettle(tester, overview);
            final row = _row(title);
            final sibling = _row(other);
            await pumpUntilVisible(
              tester,
              row,
              label: 'Seeded Request in Events',
            );
            final l10n = L10n.of(tester.element(row))!;
            expect(l10n.localeName, language);
            if (fullPage) {
              final all = _in(_events, find.text(l10n.dashboardAll));
              await tester.ensureVisible(all);
              await pumpBounded(tester);
              await tapAndSettle(tester, all.hitTestable());
              await pumpUntilVisible(
                tester,
                row,
                label: 'Seeded Request in full list',
              );
              expect(_in(_events, find.text(l10n.dashboardAll)), findsNothing);
            }
            expect(
              MediaQuery.sizeOf(tester.element(row)),
              const Size(375, 667),
            );
            await tester.ensureVisible(row);
            await pumpSettleBounded(tester);
            expect(row.hitTestable(), findsOneWidget);
            expect(sibling, findsOneWidget);
            final cross = _in(_events, find.byIcon(Icons.close)).hitTestable();
            final hadVisibleCross = finderHasMatch(cross);

            final label = '$markRead: $title';
            final siblingLabel = '$markRead: $other';
            final button = _browserButton(label);
            _browserButton(siblingLabel);
            _browserButton('${l10n.dashboardNewRequest} · $title');
            button.click();
            await _expectDismissAndUndo(tester, row, sibling, l10n, label);

            // Neither the row nor the dismiss target is focused programmatically.
            // Tab must reach the named action through the page's normal traversal.
            for (var i = 0; i < 50 && !_isFocused(tester, label); i++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.tab);
              await pumpBounded(tester);
            }
            expect(
              _isFocused(tester, label),
              isTrue,
              reason: 'Tab must reach $label',
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await _expectDismissAndUndo(tester, row, sibling, l10n, label);
            expect(
              hadVisibleCross,
              isFalse,
              reason:
                  'The named action must not require a visible X on the phone',
            );
            expect(cross, findsNothing);
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }
}

web.HTMLElement _browserButton(String name) {
  final buttons = web.document.querySelectorAll(
    'flt-semantics[role="button"], flt-semantics button',
  );
  final matches = [
    for (var i = 0; i < buttons.length; i++)
      if (buttons.item(i) case final web.HTMLElement node)
        if ((node.getAttribute('aria-label') ?? node.textContent?.trim()) ==
            name)
          node,
  ];
  expect(
    matches,
    hasLength(1),
    reason: 'One actionable browser control named "$name"',
  );
  return matches.single;
}

bool _isFocused(WidgetTester tester, String label) {
  final semantics = find.bySemanticsLabel(label);
  return finderHasMatch(semantics) &&
      tester
              .getSemantics(semantics)
              .getSemanticsData()
              .flagsCollection
              .isFocused ==
          Tristate.isTrue;
}

Future<void> _expectDismissAndUndo(
  WidgetTester tester,
  Finder row,
  Finder sibling,
  L10n l10n,
  String label,
) async {
  await pumpSettleBounded(tester);
  expect(
    _events,
    findsOneWidget,
    reason: 'Dismiss must not open the Request or leave Events',
  );
  expect(row, findsNothing, reason: 'Dismiss removes the targeted row');
  expect(
    sibling,
    findsOneWidget,
    reason: 'Dismiss must not mark the entire list read',
  );
  final undo = find.text(l10n.dashboardUndo).hitTestable();
  expect(undo, findsOneWidget);
  await tapAndSettle(tester, undo);
  expect(row, findsOneWidget);
  expect(sibling, findsOneWidget);
  await tester.ensureVisible(row);
  await pumpSettleBounded(tester);
  _browserButton(label);
}
