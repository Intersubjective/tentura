import 'dart:ui' show CheckedState;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';
import 'package:tentura/features/contacts/data/gql/_g/contact_set.req.gql.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/graph/domain/entity/graph_edge_pattern.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/features/phantoms/data/gql/_g/phantom_link.req.gql.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile/data/gql/_g/profile_update.req.gql.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/features/graph/ui/widget/adaptive_context_overlay.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:web/web.dart' as web;

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart' show createPhonePlaceholder;

// Browser QA steps for these Field journeys and the contact import companion:
// 1. Open “Import from contacts” and check the contact total, named checkboxes,
//    duplicate label, remaining capacity, and warning before selecting Import.
// 2. Open Field after the link happens elsewhere. Read “Morgan was linked to
//    a Tentura account” and “Undo”, time the snack, and revisit or reload Field.
// 3. Use “Not her” and refresh, then “Link them” on a fresh same-name suggestion.
//    Use “Undo” twice and check “Not on Tentura yet” and the absence of “Unlink”.
// 4. Open “Suggest a tie”, select a named target and each kind, then use “Save”.
//    Verify the retry message on failure and the named confirmation on success.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerViewerTieFromMoreTests();

  testWidgets(
    'a restored contact can suggest a tie and read the save confirmation',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(runId: uniqueRunId('suggest-tie'));
      final email = fixture.authorEmail;
      await loginAs(tester, email);
      final anna = await createPhonePlaceholder(
        email: email,
        name: 'Anna',
        x: -2,
      );
      final boris = await createPhonePlaceholder(
        email: email,
        name: 'Boris',
        x: 2,
      );
      await openConstellation(tester);
      final semantics = tester.ensureSemantics();
      try {
        await runE2eStep(
          'merge notice after returning to Field',
          () => _checkDeferredMerge(tester, fixture),
        );
        await runE2eStep(
          'same-name actions and restoring Anna with Undo',
          () => _checkSameNameActionsAndUndo(tester, email, anna),
        );
        final panel = find.byType(PhantomContextPanel);
        await tapConstellationControl(
          tester,
          find.descendant(of: panel, matching: find.text('Suggest a tie')),
        );
        final sheet = find.byWidgetPredicate(
          (widget) => widget is Dialog || widget is BottomSheet,
        );
        expect(sheet, findsOneWidget);
        final targetLabel = RegExp(r'^Boris\b');
        expect(_hasBrowserLabel(targetLabel), isTrue);
        await tapConstellationControl(
          tester,
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(targetLabel),
          ),
        );

        const labels = [
          'Know each other',
          'Anna vouches for Boris',
          'Boris vouches for Anna',
        ];
        Finder option(String label) => find.descendant(
          of: sheet,
          matching: find.bySemanticsLabel(label),
        );
        for (final label in [labels[1], labels[0], labels[2]]) {
          expect(_hasBrowserLabel(RegExp(RegExp.escape(label))), isTrue);
          await tapConstellationControl(tester, option(label));
          for (final kind in labels) {
            expect(
              tester
                  .getSemantics(option(kind))
                  .getSemanticsData()
                  .flagsCollection
                  .isChecked,
              kind == label ? CheckedState.isTrue : CheckedState.isFalse,
              reason:
                  '$kind has the checked state expected after choosing $label',
            );
          }
        }
        final save = find.descendant(of: sheet, matching: find.text('Save'));
        final probe = BrowserGraphqlTransportProbe()..install();
        try {
          probe.rejectTieCreate();
          await tapConstellationControl(tester, save);
          await pumpUntilVisible(
            tester,
            find.text('Couldn’t save the tie. Try again.'),
          );
          expect(sheet, findsOneWidget);
          expect(readConstellationCubit(tester).state.field!.ties, isEmpty);
          expect(
            probe.entries.any(
              (entry) =>
                  entry['operation'] == 'PhantomTieCreate' &&
                  entry['failed'] == true,
            ),
            isTrue,
          );
          probe.allowTieCreate();
          await tapConstellationControl(tester, save);
        } finally {
          probe.dispose();
        }
        await pumpUntil(
          tester,
          () => !finderHasMatch(sheet),
          label: 'tie sheet closes',
        );
        await pumpUntil(
          tester,
          () => readConstellationCubit(tester).state.field!.ties.any(
            (tie) =>
                tie.fromId == anna &&
                tie.toId == boris &&
                tie.kind == PhantomTieKind.toVouchesFrom,
          ),
          label: 'saved suggestion appears on the refreshed Field',
        );
        _expectTieConfirmation('Boris');
      } finally {
        semantics.dispose();
      }
    },
  );
}

/// Also runnable in isolation via constellation_viewer_tie_from_more.dart.
void registerViewerTieFromMoreTests() {
  testWidgets(
    'activating Ego dismisses inspection and More offers the viewer tie',
    (
      tester,
    ) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(runId: uniqueRunId('viewer-tie'));
      await loginAs(tester, fixture.authorEmail);
      final boris = await createPhonePlaceholder(
        email: fixture.authorEmail,
        name: 'Boris',
        x: 2,
      );
      await openConstellation(tester);
      final semantics = tester.ensureSemantics();
      try {
        final cubit = readConstellationCubit(tester);
        Future<void> activatePerson(String id) async {
          final selector =
              '[flt-semantics-identifier="constellation.mapNode:fp:$id"]';
          await pumpUntil(
            tester,
            () => web.document.querySelector(selector) != null,
            label: 'accessible Field marker for $id',
          );
          (web.document.querySelector(selector)! as web.HTMLElement).click();
          await pumpBounded(tester);
        }

        await activatePerson(fixture.helperUserId);
        expect(cubit.state.selectedPersonId, fixture.helperUserId);
        final panel = find.byType(AdaptiveContextOverlay);
        expect(panel, findsOneWidget);
        await activatePerson(fixture.authorUserId);
        expect(cubit.state.selectedPersonId, isNull);
        expect(cubit.state.selectedRequestId, isNull);
        expect(cubit.state.selectedPhantomId, isNull);
        expect(panel, findsNothing);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.bySemanticsLabel('Suggest a tie'), findsNothing);
        await tapConstellationControl(
          tester,
          find.byKey(const Key('constellation.app_bar.more')),
        );
        await tapConstellationControl(
          tester,
          find.bySemanticsLabel('Suggest a tie'),
        );
        final sheet = find.byWidgetPredicate(
          (widget) => widget is Dialog || widget is BottomSheet,
        );
        final targetLabel = RegExp(r'^Boris\b');
        expect(_hasBrowserLabel(targetLabel), isTrue);
        await tapConstellationControl(
          tester,
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel(targetLabel),
          ),
        );
        await tapConstellationControl(
          tester,
          find.descendant(
            of: sheet,
            matching: find.bySemanticsLabel('Know each other'),
          ),
        );
        await tapConstellationControl(
          tester,
          find.descendant(of: sheet, matching: find.text('Save')),
        );
        await pumpUntil(
          tester,
          () =>
              !finderHasMatch(sheet) &&
              readConstellationCubit(tester).state.field!.ties.any(
                (tie) =>
                    tie.fromId == fixture.authorUserId &&
                    tie.toId == boris &&
                    tie.kind == PhantomTieKind.knowEachOther,
              ),
          label: 'the viewer’s suggestion is saved and the sheet closes',
        );
        _expectTieConfirmation('Boris');
      } finally {
        semantics.dispose();
      }
    },
  );

  for (final (size, language) in const [
    (Size(375, 667), kLocalePreferenceRu),
    (Size(320, 568), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Field More saves and draws the viewer’s tie after reload at $size ($language)',
      (tester) async {
        await launchApp(app.main);
        final fixture = await bootstrapFixture(runId: uniqueRunId('more-tie'));
        await loginAs(tester, fixture.authorEmail);
        const target = 'Boris';
        final boris = await createPhonePlaceholder(
          email: fixture.authorEmail,
          name: target,
        );
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(
          () => GetIt.I<SettingsCubit>().setLocalePreference(previous),
        );
        await settings.setLocalePreference(language);
        await openConstellation(tester);

        // Chrome's outer dimensions include its toolbar. Apply the logical
        // app viewport before rebooting with the persisted session on /field.
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(const SizedBox.shrink());
        final dispatcher = tester.binding.platformDispatcher
          ..defaultRouteNameTestValue = kPathConstellation;
        addTearDown(dispatcher.clearDefaultRouteNameTestValue);
        web.window.history.replaceState(null, '', kPathConstellation);
        await launchApp(app.main);
        await openConstellation(tester);
        final context = tester.element(find.byType(ConstellationBody));
        expect(MediaQuery.sizeOf(context), size);
        expect(Localizations.localeOf(context).languageCode, language);
        final l10n = L10n.of(context)!;
        final cubit = readConstellationCubit(tester);
        expect(cubit.viewerId, fixture.authorUserId);
        expect(cubit.state.field!.ties, isEmpty);
        expect(cubit.state.field!.phantoms.map((p) => p.id), contains(boris));
        final semantics = tester.ensureSemantics();
        try {
          final more = find.byKey(const Key('constellation.app_bar.more'));
          expect(more.hitTestable(), findsOneWidget);
          await tapConstellationControl(tester, more);
          final item = find.text(l10n.suggestedTieAction);
          expect(
            item,
            findsOneWidget,
            reason: 'More offers Suggest a tie in map mode',
          );
          await tapConstellationControl(tester, item);
          final sheet = find.byWidgetPredicate(
            (w) => w is Dialog || w is BottomSheet,
          );
          Finder inside(String text) =>
              find.descendant(of: sheet, matching: find.text(text));
          expect(inside(cubit.viewer.shownName), findsOneWidget);
          expect(_hasBrowserLabel(RegExp(r'^Boris\b')), isTrue);
          await tapConstellationControl(tester, inside(target));
          final kind = l10n.suggestedTieFromVouchesTo(
            cubit.viewer.shownName,
            target,
          );
          await tapConstellationControl(tester, inside(kind));
          final probe = BrowserGraphqlTransportProbe()..install();
          try {
            await tapConstellationControl(tester, inside(l10n.buttonSave));
            final confirmation = l10n.suggestedTieSaved(target);
            await pumpUntil(
              tester,
              () =>
                  finderHasMatch(find.text(confirmation).hitTestable()) &&
                  _hasBrowserLabel(RegExp(RegExp.escape(confirmation))),
              label: 'visible and accessible confirmation naming Boris',
            );
            expect(sheet, findsNothing);
            await pumpUntil(
              tester,
              () {
                final traffic = probe.entries;
                final write = traffic.indexWhere(
                  (e) =>
                      e['operation'] == 'PhantomTieCreate' &&
                      e['completed'] == true &&
                      e['failed'] == false,
                );
                return write >= 0 &&
                    traffic
                        .skip(write + 1)
                        .any(
                          (e) =>
                              e['operation'] == 'ConstellationFieldFetch' &&
                              e['completed'] == true &&
                              e['failed'] == false,
                        ) &&
                    cubit.state.field!.ties.any(
                      (tie) =>
                          tie.fromId == fixture.authorUserId &&
                          tie.toId == boris &&
                          tie.kind == PhantomTieKind.fromVouchesTo,
                    );
              },
              label:
                  'successful tie write followed by a refreshed Field containing that tie',
            );
            expect(
              probe.entries
                  .where((e) => e['operation'] == 'PhantomTieCreate')
                  .map((e) => e['variables']),
              [
                {
                  'fromId': fixture.authorUserId,
                  'toId': boris,
                  'kind': 'from_vouches_to',
                },
              ],
            );
            await pumpUntil(
              tester,
              () => cubit
                  .graphController
                  .renderSnapshot
                  .topology
                  .edgesById
                  .values
                  .any((edge) {
                    final drawn = edge.payload;
                    final ends = {drawn.source.id, drawn.destination.id};
                    return drawn.pattern == GraphEdgePattern.dotted &&
                        ends.contains(fixture.authorUserId) &&
                        ends.contains(boris);
                  }),
              label: 'the map draws the new dotted viewer–Boris edge',
            );
          } finally {
            probe.dispose();
          }
        } finally {
          semantics.dispose();
        }
      },
    );
  }
}

Future<void> _checkDeferredMerge(
  WidgetTester tester,
  IntegrationFixture fixture,
) async {
  final email = fixture.authorEmail;
  final morgan = await createPhonePlaceholder(email: email, name: 'Morgan');
  await goToPath(tester, kPathConversations);
  final linked = await postGraphQlAsUser(
    email: email,
    restoreEmail: email,
    request: GPhantomLinkReq(
      (b) => b.vars
        ..phantomId = morgan
        ..userId = fixture.helperUserId,
    ),
  );
  expect((linked['data'] as Map)['phantomLink'], isTrue);
  const copy = 'Morgan was linked to a Tentura account';
  final message = find.text(copy);
  final receipt = await _waitForMerge(tester, morgan);
  expect(receipt.isSeen, isFalse);
  expect(message, findsNothing);
  await goToPath(tester, kPathConstellation);
  await pumpUntil(
    tester,
    () => finderHasMatch(message.hitTestable()),
    step: const Duration(milliseconds: 50),
    label: 'merge notification visible on returning to the Field',
  );
  final elapsed = Stopwatch()..start();
  expect(_hasBrowserLabel(RegExp(RegExp.escape(copy))), isTrue);
  expect(_hasBrowserLabel(RegExp(r'^Undo$')), isTrue);
  expect(find.bySemanticsLabel(copy), findsOneWidget);
  expect(find.bySemanticsLabel('Undo'), findsOneWidget);
  await tester.pump(const Duration(seconds: 9));
  expect(message, findsOneWidget);
  await pumpUntil(
    tester,
    () => !finderHasMatch(message),
    step: const Duration(milliseconds: 50),
    timeout: const Duration(milliseconds: 11500) - elapsed.elapsed,
    label: 'merge notification expires within 11.5 seconds',
  );
  expect(
    elapsed.elapsed,
    greaterThanOrEqualTo(const Duration(milliseconds: 9500)),
  );
  await pumpUntilAsync(tester, () async {
    return (await _receiptFor(morgan))?.isSeen ?? false;
  }, label: 'server marks the merge notice seen');
  await goToPath(tester, kPathConversations);
  await openConstellation(tester);
  expect(message, findsNothing);
  await tester.pumpWidget(const SizedBox.shrink());
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = kPathConstellation;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  web.window.history.replaceState(null, '', kPathConstellation);
  await launchApp(app.main);
  await openConstellation(tester);
  expect((await _receiptFor(morgan))?.isSeen, isTrue);
  expect(message, findsNothing);
}

Future<void> _checkSameNameActionsAndUndo(
  WidgetTester tester,
  String email,
  String anna,
) async {
  const hint = 'Is Anna the same person as Anna Petrova?';
  final cardText = find.text(hint);
  Future<void> connectAnnaPetrova() async {
    final peer = await bootstrapFixture(
      runId: uniqueRunId('same-name-contact'),
      authorEmail: email,
    );
    final renamed = await postGraphQlAsUser(
      email: peer.helperEmail,
      restoreEmail: email,
      request: GProfileUpdateReq((b) => b.vars.displayName = 'Anna Petrova'),
    );
    expect(
      renamed['data'],
      containsPair('userUpdate', containsPair('id', peer.helperUserId)),
    );
    final contact = await postGraphQlAsUser(
      email: email,
      restoreEmail: email,
      request: GContactSetReq(
        (b) => b.vars
          ..subjectUserId = peer.helperUserId
          ..contactName = 'Anna Petrova',
      ),
    );
    expect((contact['data'] as Map)['contactSet'], isTrue);
    await reloadConstellation(tester);
    await pumpUntilVisible(tester, cardText);
    for (final label in [hint, 'Link them', 'Not her']) {
      expect(_hasBrowserLabel(RegExp(RegExp.escape(label))), isTrue);
      expect(find.bySemanticsLabel(label), findsOneWidget);
    }
  }

  await connectAnnaPetrova();
  await tapConstellationControl(tester, find.bySemanticsLabel('Not her'));
  await reloadConstellation(tester);
  expect(cardText, findsNothing);

  await connectAnnaPetrova();
  final probe = BrowserGraphqlTransportProbe()..install();
  try {
    await tapConstellationControl(tester, find.bySemanticsLabel('Link them'));
    expect(cardText, findsNothing);
    final receipt = await _waitForMerge(tester, anna);
    final merge = receipt.personLinkNotice! as PersonMergedNotice;
    const merged = 'Anna was linked to a Tentura account';
    await pumpUntilVisible(tester, find.text(merged));
    expect(_hasBrowserLabel(RegExp(RegExp.escape(merged))), isTrue);
    final undo = find.bySemanticsLabel('Undo');
    await tester.tap(undo);
    await tester.tap(undo, warnIfMissed: false);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);

    await pumpUntil(
      tester,
      () => probe.entries.any(
        (entry) =>
            entry['operation'] == 'PhantomUnmerge' &&
            entry['completed'] == true &&
            entry['failed'] == false,
      ),
      label: 'the server acknowledges Undo',
    );
    await reloadConstellation(tester);
    final traffic = probe.entries;
    final undoIndex = traffic.indexWhere(
      (entry) => entry['operation'] == 'PhantomUnmerge',
    );
    expect(
      traffic
          .skip(undoIndex + 1)
          .any(
            (entry) =>
                entry['operation'] == 'ConstellationFieldFetch' &&
                entry['completed'] == true &&
                entry['failed'] == false,
          ),
      isTrue,
      reason: 'The Field was read from the server after Undo',
    );

    await tapConstellationControl(
      tester,
      find.bySemanticsIdentifier(TestIds.constellationAppBarViewModeText),
    );
    final row = find.byKey(Key('constellation.text.phantom.$anna'));
    await pumpUntilVisible(tester, row);
    expect(
      find.descendant(of: row, matching: find.text('Not on Tentura yet')),
      findsOneWidget,
    );
    await tapConstellationControl(tester, row);
    final panel = find.byType(PhantomContextPanel);
    expect(
      find.descendant(of: panel, matching: find.text('Anna')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('Unlink')),
      findsNothing,
    );
    expect(undo, findsNothing);
    expect(
      probe.entries
          .where((entry) => entry['operation'] == 'PhantomUnmerge')
          .map((entry) => entry['variables']),
      [
        {'phantomId': anna, 'mergeId': merge.mergeId},
      ],
    );
  } finally {
    probe.dispose();
  }
}

Future<AttentionReceipt?> _receiptFor(String phantomId) async {
  final feed = await GetIt.I<AttentionRepositoryPort>().fetch(
    view: AttentionView.all,
    surface: AttentionSurface.fieldPersonLinks,
  );
  return feed.page.items.where((receipt) {
    final notice = receipt.personLinkNotice;
    return notice is PersonMergedNotice && notice.phantomId == phantomId;
  }).singleOrNull;
}

Future<AttentionReceipt> _waitForMerge(
  WidgetTester tester,
  String phantomId,
) async {
  AttentionReceipt? receipt;
  await pumpUntilAsync(
    tester,
    () async => (receipt = await _receiptFor(phantomId)) != null,
    label: 'merged notice delivered by the server',
  );
  return receipt!;
}

void _expectTieConfirmation(String targetName) {
  final target = RegExp.escape(targetName);
  const success = r'\b(?:saved|added|created|suggested)\b';
  final confirmation = RegExp(
    '(?=.*\\b$target\\b)(?=.*$success)',
    caseSensitive: false,
  );
  expect(
    (
      finderHasMatch(find.textContaining(confirmation).hitTestable()),
      _hasBrowserLabel(confirmation),
    ),
    (true, true),
    reason:
        'Chrome exposes the visible confirmation that the suggestion for $targetName was saved',
  );
}

bool _hasBrowserLabel(RegExp pattern) {
  final elements = web.document.querySelectorAll('flt-semantics');
  return Iterable<int>.generate(elements.length).any((index) {
    final element = elements.item(index)! as web.Element;
    final label =
        element.getAttribute('aria-label') ??
        (element.querySelector('flt-semantics') == null
            ? element.textContent
            : null);
    return label != null && pattern.hasMatch(label);
  });
}
