import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/tentura_sheet_snack_bar_host.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_history_sheet.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('touching Undo above the open history restores the prior head', (
    tester,
  ) async {
    expect(
      tester.view.physicalSize / tester.view.devicePixelRatio,
      const Size(375, 667),
    );
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('history-undo'));
    await loginAs(tester, fixture.authorEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceRu);
    final l10n = await L10n.delegate.load(const Locale('ru'));
    final repository = GetIt.I<BeaconFactCardRepository>();
    final beaconId = await createPublishedBeacon(
      title: uniqueRequestTitle('История изменений'),
    );
    const original = 'Ключ';
    const head = 'Ключ у двери';
    await repository.pin(
      beaconId: beaconId,
      factText: original,
      visibility: BeaconFactCardVisibilityBits.public,
    );
    final fact = (await repository.list(
      beaconId: beaconId,
    )).singleWhere((fact) => fact.factText == original);
    final seq = await repository.correct(
      beaconId: beaconId,
      factCardId: fact.id,
      newText: head,
      baseRevisionSeq: fact.revisionSeq,
    );

    await goToPath(tester, '$kPathBeaconView/$beaconId');
    await tapAndSettle(tester, find.byKey(TestIds.key(TestIds.beaconTabNow)));
    final facts = find.byKey(TestIds.key(TestIds.beaconFactsOpen));
    await pumpUntilVisible(tester, facts);
    unawaited(
      showFactHistorySheet(
        tester.element(facts),
        beaconId: beaconId,
        factCardId: fact.id,
        baseRevisionSeq: seq,
        canMutate: true,
      ),
    );
    final restore = find.text(l10n.beaconRoomFactHistoryRestoreAction);
    await tapAndSettle(tester, restore);
    final confirmation = find.text(
      l10n.beaconRoomFactHistoryRestoredSnackbar,
      findRichText: true,
    );
    await pumpUntilVisible(tester, confirmation);
    final history = find.byType(FactHistorySheet);
    expect(history, findsOneWidget);
    final undo = find.descendant(
      of: find.byType(TenturaSheetSnackBarHost),
      matching: find.widgetWithText(
        SnackBarAction,
        l10n.beaconRoomFactHistoryUndo,
      ),
    );
    expect(undo, findsOneWidget);
    await pumpUntilVisible(
      tester,
      undo.hitTestable(),
      timeout: const Duration(seconds: 2),
    );
    final point = tester.getCenter(undo);
    // tapAt sends a touch gesture by default.
    await tester.tapAt(point);
    await tester.tapAt(point);

    await pumpUntilVisible(
      tester,
      find.text(l10n.beaconRoomFactHistoryRestoredFrom(seq)),
    );
    expect(history, findsOneWidget);
    final updatedFact = (await repository.list(
      beaconId: beaconId,
    )).singleWhere((f) => f.id == fact.id);
    expect(updatedFact.factText, head);
    expect(updatedFact.revisionSeq, seq + 2);
  });
}
