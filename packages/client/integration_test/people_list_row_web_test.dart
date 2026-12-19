import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('People overflow stays in the list; row tap selects the person', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('people-row'));
    await loginAs(tester, fixture.authorEmail);
    await goToPath(tester, kPathNetwork);

    final card = find.byWidgetPredicate(
      (widget) =>
          widget is NetworkPersonCard &&
          widget.profile.id == fixture.helperUserId,
    );
    await pumpUntilVisible(tester, card);
    final l10n = L10n.of(tester.element(card))!;
    final overflow = find.descendant(
      of: card,
      matching: find.byIcon(Icons.more_vert),
    );
    await tapAndSettle(tester, overflow);
    final addToTag = find.text(l10n.peopleTagsAddToTag);
    await pumpUntilVisible(tester, addToTag);
    expect(find.byType(ProfileViewScreen), findsNothing);
    Navigator.of(tester.element(addToTag)).pop();
    await pumpSettleBounded(tester);

    final person = tester.widget<NetworkPersonCard>(card).profile;
    final secondary = person.canonicalSecondaryLabel;
    final title = secondary.isEmpty
        ? person.shownName
        : '${person.shownName} · $secondary';
    await tapAndSettle(
      tester,
      find.descendant(of: card, matching: find.text(title)),
    );
    final detail = find.byType(ProfileViewScreen);
    await pumpUntilVisible(tester, detail);
    final profile = tester.widget<ProfileViewScreen>(detail);
    expect(profile.id, fixture.helperUserId);
    expect(profile.entry, kProfileEntryPeople);

    final listPane = find.byKey(TenturaListDetailLayout.listPaneKey);
    final row = find.descendant(
      of: find.descendant(of: listPane, matching: card),
      matching: find.byType(TenturaListRow),
    );
    await pumpUntilVisible(tester, row);
    final selected = tester.getSemantics(row);
    expect(selected.flagsCollection.isSelected, Tristate.isTrue);
    final node = web.document.getElementById(
      'flt-semantic-node-${selected.id}',
    );
    expect(
      node?.getAttribute('aria-selected') ?? node?.getAttribute('aria-current'),
      'true',
    );
  });
}

Future<IntegrationFixture> checkPersonMenuEdge(WidgetTester tester) async {
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('people-edges'));
  await loginAs(tester, fixture.authorEmail);
  await goToPath(tester, kPathNetwork);
  final card = find.byWidgetPredicate(
    (w) => w is NetworkPersonCard && w.profile.id == fixture.helperUserId,
  );
  await pumpUntilVisible(tester, card);
  final menu = find.descendant(
    of: card,
    matching: find.byIcon(Icons.more_vert),
  );
  final entry = find.text(L10n.of(tester.element(card))!.peopleTagsAddToTag);
  await tester.tapAt(
    tester.getCenter(menu) - const Offset(23, 0),
  );
  await pumpUntilVisible(tester, entry);
  expect(find.byType(ProfileViewScreen), findsNothing);
  Navigator.of(tester.element(entry)).pop();
  await pumpSettleBounded(tester);
  await tester.tapAt(
    tester.getRect(card).centerLeft + const Offset(1, 0),
  );
  final detail = find.byType(ProfileViewScreen);
  await pumpUntilVisible(tester, detail);
  final profile = tester.widget<ProfileViewScreen>(detail);
  expect(profile.id, fixture.helperUserId);
  expect(profile.entry, kProfileEntryPeople);
  expect(entry, findsNothing);
  return fixture;
}
