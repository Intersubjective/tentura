import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';
import 'support/pinned_facts_sheet_finders.dart';

bool _hasPrimaryFocus(Finder control) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final targets = control.evaluate().toSet();
  if (targets.contains(focused)) return true;
  var found = false;
  focused.visitAncestorElements((element) {
    found = targets.contains(element);
    return !found;
  });
  return found;
}

Future<void> _tab(WidgetTester tester, {bool backward = false}) async {
  if (backward) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  try {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  } finally {
    if (backward) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  }
  await pumpSettleBounded(tester);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Tab visits each card in order and wraps after a single Add fact stop',
    (tester) async {
      final l10n = await L10n.delegate.load(const Locale('ru'));
      await launchApp(app.main);
      final fixture = await bootstrapFixture(runId: uniqueRunId('facts-tab'));
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);

      const count = 30;
      final facts = List.generate(count, (i) => 'Факт ${i + 1}');
      final beaconId = await createPublishedBeacon(
        title: uniqueRequestTitle('Факты запроса'),
      );
      final repository = GetIt.I<BeaconFactCardRepository>();
      for (final fact in facts.reversed) {
        await repository.pin(
          beaconId: beaconId,
          factText: fact,
          visibility: BeaconFactCardVisibilityBits.public,
        );
      }
      expect(await repository.list(beaconId: beaconId), hasLength(count));

      await goToPath(tester, '$kPathBeaconView/$beaconId');
      await tapAndSettle(tester, find.byKey(TestIds.key(TestIds.beaconTabNow)));
      final open = find.byKey(TestIds.key(TestIds.beaconFactsOpen));
      await pumpUntilVisible(tester, open);
      await tester.ensureVisible(open);
      await tapAndSettle(tester, open);

      final title = find.text(l10n.beaconFactsSheetTitle).hitTestable();
      await pumpUntilVisible(tester, title);
      final route = ModalRoute.of(tester.element(title));
      expect(route, isNotNull);
      expect(
        inPinnedFactsSheet(
          l10n,
          find.byType(BeaconPinnedFactCard),
        ).hitTestable().evaluate().length,
        inInclusiveRange(1, count - 1),
        reason: 'The sheet must start with some cards below the viewport',
      );
      final close = find.byTooltip(l10n.buttonClose).hitTestable();
      final add = find.byKey(TestIds.key(TestIds.beaconFactsAdd)).hitTestable();
      expect(close, findsOneWidget);
      expect(add, findsOneWidget);

      for (var i = 0; i < 2 * count + 3 && !_hasPrimaryFocus(close); i++) {
        await _tab(tester);
      }
      expect(_hasPrimaryFocus(close), isTrue, reason: 'Tab reaches Close');
      final manageButtons = {
        for (final fact in facts)
          fact: find.descendant(
            of: find.ancestor(
              of: inPinnedFactsSheet(l10n, find.text(fact, findRichText: true)),
              matching: find.byType(BeaconPinnedFactCard),
            ),
            matching: find.byTooltip(l10n.beaconRoomFactManageSheetTitle),
          ),
      };
      final stops = <String>[];
      var previousWasAdd = false;
      for (var i = 0; i < 2 * count + 3; i++) {
        await _tab(tester);
        final focused = FocusManager.instance.primaryFocus;
        expect(focused, isNotNull);
        expect(focused, isNot(isA<FocusScopeNode>()));
        expect(ModalRoute.of(focused!.context!), same(route));
        if (_hasPrimaryFocus(close)) break;
        previousWasAdd = _hasPrimaryFocus(add);
        if (previousWasAdd) stops.add(l10n.beaconFactsAddFact);
        for (final entry in manageButtons.entries) {
          if (_hasPrimaryFocus(entry.value)) stops.add(entry.key);
        }
      }

      expect(
        stops,
        [...facts, l10n.beaconFactsAddFact],
        reason: 'Every card receives focus once in order, followed by Add fact',
      );
      expect(_hasPrimaryFocus(close), isTrue, reason: 'Tab returns to Close');
      expect(previousWasAdd, isTrue, reason: 'Add fact is the last stop');
      await _tab(tester, backward: true);
      expect(
        _hasPrimaryFocus(add),
        isTrue,
        reason: 'Shift+Tab wraps to Add fact',
      );
      await _tab(tester);
      expect(_hasPrimaryFocus(close), isTrue, reason: 'Tab wraps to Close');
    },
  );
}
