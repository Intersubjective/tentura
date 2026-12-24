import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'browser Back preserves the latest text on the same Request draft',
    (
      tester,
    ) async {
      await exerciseRequestDraftHistory(tester, publish: false);
    },
    // Model an ordinary browser session, where the application does not
    // activate assistive technology on startup. The separate forwarding
    // accessibility journey explicitly exercises the semantics tree.
    semanticsEnabled: false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<void> exerciseRequestDraftHistory(
  WidgetTester tester, {
  required bool publish,
}) async {
  await launchApp(app.main);
  await pumpSettleBounded(tester);
  final fixture = await bootstrapFixture(
    runId: uniqueRunId('draft-history'),
  );
  await loginAs(tester, fixture.authorEmail);
  await goToPath(tester, kPathMyWork);
  await pumpSettleBounded(tester);
  unawaited(GetIt.I<AppNavigator>().createBeacon());

  final titleField = find.byKey(TestIds.key(TestIds.requestTitle));
  final bodyField = find.byKey(TestIds.key(TestIds.requestDescription));
  await pumpUntilVisible(tester, titleField);
  final title = uniqueRequestTitle('Request draft in browser history');
  const saved = 'Please bring a trolley for the stairs.';
  const revised = 'Please bring two trolleys and a blanket for the stairs.';
  await tester.enterText(titleField, title);
  await tester.enterText(bodyField, saved);
  await tester.pump();
  final cubit = tester.element(bodyField).read<BeaconCreateCubit>();
  await cubit.flushAutosave().timeout(const Duration(seconds: 15));
  final id = cubit.state.draftId;
  expect(id, isNotNull);
  await pumpUntil(
    tester,
    () => web.window.location.href.contains('$kQueryBeaconDraftId=$id'),
    label: 'draft identity in the browser URL',
  );
  expect(cubit.hasUnpersistedEdits, isFalse);

  await tester.enterText(bodyField, revised);
  await tester.pump();
  expect(
    cubit.hasUnpersistedEdits,
    isTrue,
    reason: 'edit is not saved yet',
  );
  web.window.history.back();
  // If the SPA can intercept Back, choose Keep; otherwise the fallback
  // must flush the same draft before the editor disappears.
  final keep = find.text('Keep draft');
  await pumpUntil(
    tester,
    () => keep.evaluate().isNotEmpty || titleField.evaluate().isEmpty,
    label: 'Back leaves the form or asks to keep the draft',
  );
  if (keep.evaluate().isNotEmpty) await tapAndSettle(tester, keep);
  await pumpUntilVisible(tester, find.textContaining(RegExp(r'^Drafts\b')));

  web.window.history.forward();
  await pumpUntilVisible(tester, titleField);
  await pumpSettleBounded(tester);
  final reopened = tester.element(bodyField).read<BeaconCreateCubit>();
  expect(reopened.state.draftId, id);
  final restoredByForward = find.text(revised).evaluate().length;

  web.window.history.back();
  final desk = await _openDrafts(tester);
  await pumpUntilVisible(tester, find.text(title));
  expect(desk.state.visibleCards.map((card) => card.beaconId), [id]);
  await tapAndSettle(tester, find.text(title));
  await pumpUntilVisible(tester, bodyField);
  final loadedFromDrafts = tester.element(bodyField).read<BeaconCreateCubit>();
  expect(loadedFromDrafts.state.draftId, id);
  final restoredByDrafts = find.text(revised).evaluate().length;

  if (publish) {
    // Publish from outside this editor, as another author tab could. The
    // browser deliberately keeps its old draft_id history entry, so Forward
    // will exercise the stale create route rather than the published detail.
    final repository = GetIt.I<BeaconRepository>();
    final draftId = id!;
    await repository.publishDraft(draftId).timeout(const Duration(seconds: 15));
    expect(
      (await repository.fetchBeaconById(draftId)).status,
      BeaconStatus.open,
    );
  } else {
    await tester.enterText(
      bodyField,
      'Discard this revision of the Request.',
    );
    await tester.pump();
    await tester.tap(_back);
    final discard = find.descendant(
      of: find.byType(TenturaConfirmDialog),
      matching: find.text('Discard'),
    );
    await pumpUntilVisible(tester, discard);
    await tapAndSettle(tester, discard);
  }
  await _checkDraftsAfterHistoryTraversal(tester);

  expect(
    (restoredByForward, restoredByDrafts),
    (1, 1),
    reason: 'latest text is restored by both browser Forward and Drafts',
  );
}

Finder get _back => find.descendant(
  of: find.byType(TenturaTopBar),
  matching: find.byIcon(Icons.arrow_back),
);

Future<MyWorkCubit> _openDrafts(WidgetTester tester) async {
  final desk = find.byType(MyWorkScreen);
  await pumpUntilVisible(tester, desk);
  final cubit = tester.element(desk).read<MyWorkCubit>();
  final drafts = find.textContaining(RegExp(r'^Drafts\b'));
  await pumpUntilVisible(tester, drafts);
  await tapAndSettle(tester, drafts.first);
  return cubit;
}

Future<void> _checkDraftsAfterHistoryTraversal(WidgetTester tester) async {
  for (final go in [
    () => web.window.history.back(),
    () => web.window.history.forward(),
  ]) {
    final left = Completer<void>();
    final sub = web.window.onPopState.listen((_) => left.complete());
    go();
    // A terminal action may also remove the history entry altogether.
    await left.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    await sub.cancel();
    await pumpSettleBounded(tester);
  }
  await goToPath(tester, kPathMyWork);
  await _openDrafts(tester);
  await pumpUntilVisible(tester, find.text('No drafts'));
}
