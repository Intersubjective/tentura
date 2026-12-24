import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../beacon/copy_source_picker_test_support.dart' show waitForPicker;
import '../../ui/effect/fake_ui_effect_port.dart';
import 'copy_existing_action_test_support.dart';

void main() {
  final en = lookupL10n(const Locale('en'));
  for (final (kind, name, sourceLabel, otherLabel) in [
    (BeaconKind.request, 'Request', parcelTitle, postSourceBody),
    (BeaconKind.post, 'Post', postSourceBody, parcelTitle),
  ]) {
    testWidgets('the $name editor opens a picker for its own kind only', (
      tester,
    ) async {
      await withCopyEditor(tester, CopyEditorWire(), (router) async {
        await openNewEditor(tester, router, kind);
        await tapCopyAction(tester);
        await waitForPicker(tester, find.text(sourceLabel));
        expect(pickerTitle, findsOneWidget);
        expect(find.text(otherLabel), findsNothing);
        // A second Post, listed both among My Posts and in My Work.
        expect(
          find.text('A Post in My Work'),
          kind == BeaconKind.post ? findsOneWidget : findsNothing,
        );
      });
    });

    testWidgets(
      'dismissing the $name source picker keeps the same empty editor and saves nothing',
      (tester) async {
        final wire = CopyEditorWire();
        await withCopyEditor(tester, wire, (router) async {
          await openNewEditor(tester, router, kind);
          final editor = tester.state(editorFor(kind));
          final stack = router.stack
              .map((page) => page.routeData.name)
              .toList();
          await tapCopyAction(tester);
          await waitForPicker(tester, find.text(sourceLabel));
          Navigator.of(tester.element(pickerTitle)).pop();
          await settleEditor(tester);
          expect(pickerTitle, findsNothing);
          expectEmptyEditor(tester, kind);
          expect(tester.state(editorFor(kind)), same(editor));
          expect(router.stack.map((page) => page.routeData.name), stack);
          expectCopyActionOffered(tester);
          expect(wire.mutations, isEmpty);
        });
      },
    );
  }

  testWidgets(
    'choosing a Request opens a local copy with its title, description and attribution',
    (tester) async {
      final wire = CopyEditorWire();
      await withCopyEditor(tester, wire, (router) async {
        await openNewEditor(tester, router, BeaconKind.request);
        final original = tester.state(editorFor(BeaconKind.request));
        await pickSource(tester, BeaconKind.request);
        await waitForPicker(
          tester,
          find.text('Copied from ‘$parcelTitle’', findRichText: true),
        );
        expect(pickerTitle, findsNothing);
        final editor = editorFor(BeaconKind.request);
        expect(tester.state(editor), isNot(same(original)));
        expect(
          tester.widget<BeaconCreateScreen>(editor).forkSourceId,
          parcelId,
        );
        expect(fieldText(tester, requestTitleField), 'Copy of $parcelTitle');
        expect(fieldText(tester, requestDescriptionField), parcelDescription);
        expect(
          wire
              .calls('BeaconFactCardList')
              .map((call) => call.variables['beaconId']),
          contains(parcelId),
        );
      });
    },
  );

  testWidgets(
    'a Request with readable facts offers them first and cancelling keeps the empty form',
    (tester) async {
      final wire = CopyEditorWire(withFact: true);
      await withCopyEditor(tester, wire, (router) async {
        await openNewEditor(tester, router, BeaconKind.request);
        final editor = tester.state(editorFor(BeaconKind.request));
        final pageCount = router.stack.length;
        await pickSource(tester, BeaconKind.request);
        final checklist = find.text('Facts to bring');
        await waitForPicker(tester, checklist);
        expect(find.text(readableFact), findsOneWidget);
        expect(pickerTitle, findsNothing);
        expect(router.stack, hasLength(pageCount));
        Navigator.of(tester.element(checklist)).pop();
        await settleEditor(tester);
        expect(checklist, findsNothing);
        expect(router.stack, hasLength(pageCount));
        expect(tester.state(editorFor(BeaconKind.request)), same(editor));
        expectEmptyEditor(tester, BeaconKind.request);
        expectCopyActionOffered(tester);
        expect(wire.mutations, isEmpty);
      });
    },
  );

  for (final (name, isDraft, hours) in [
    ('published Post', false, 72),
    ('Post draft with a 24-hour lifetime', true, 24),
  ]) {
    testWidgets(
      'choosing a $name restores its text, closed forwarding and $hours hours',
      (tester) async {
        final wire = CopyEditorWire(postSourceIsDraft: isDraft);
        await withCopyEditor(tester, wire, (router) async {
          await openNewEditor(tester, router, BeaconKind.post);
          await _openPrefilledEditor(tester, BeaconKind.post);
          expect(fieldText(tester, postBodyField), postSourceBody);
          final forwarding = find.byType(SwitchListTile);
          await revealEditorControl(tester, forwarding);
          expect(tester.widget<SwitchListTile>(forwarding).value, isFalse);
          final lifetime = find.byType(SegmentedButton<int>);
          await revealEditorControl(tester, lifetime);
          expect(tester.widget<SegmentedButton<int>>(lifetime).selected, {
            hours,
          });
          final next = tester.widget<FilledButton>(postNextButton);
          expect(
            find.descendant(
              of: postNextButton,
              matching: find.text(en.beaconCreateNextRecipients),
            ),
            findsOneWidget,
          );
          expect(next.onPressed, isNotNull);
          expect(wire.mutations, isEmpty);
        });
      },
    );
  }

  testWidgets(
    'a published Post whose text cannot be read is refused, not copied blank',
    (tester) async {
      final wire = CopyEditorWire(rootMessageMissing: true);
      await withCopyEditor(tester, wire, (router) async {
        await openNewEditor(tester, router, BeaconKind.post);
        await pickSource(tester, BeaconKind.post);
        final effects = GetIt.I<UiEffectPort>() as FakeUiEffectPort;
        await waitForEditorState(
          tester,
          () => effects.emitted.whereType<NavigateBack>().isNotEmpty,
          description: 'The failed load should leave the composer',
        );
        expect(effects.emitted.whereType<ShowError>(), hasLength(1));
        expect(wire.mutations, isEmpty);
      });
    },
  );

  for (final (kind, name) in [
    (BeaconKind.request, 'Request'),
    (BeaconKind.post, 'Post'),
  ]) {
    testWidgets(
      'an untouched $name copy survives the autosave delay and closes without a draft or prompt',
      (tester) async {
        final wire = CopyEditorWire();
        await withCopyEditor(tester, wire, (router) async {
          await openNewEditor(tester, router, kind);
          final original = tester.state(editorFor(kind));
          await _openPrefilledEditor(tester, kind);
          final copy = tester.state(editorFor(kind));
          if (kind == BeaconKind.request) expect(copy, isNot(same(original)));
          // Future.delayed also advances real timers while Ferry is in runAsync.
          await Future<void>.delayed(const Duration(milliseconds: 1700));
          await tester.pump(const Duration(milliseconds: 1700));
          await settleEditor(tester);
          expect(
            wire.mutations,
            isEmpty,
            reason: 'Opening a local copy is not an edit',
          );
          [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ].forEach(tester.binding.handleAppLifecycleStateChanged);
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await settleEditor(tester);
          expect(
            wire.calls('BeaconFork'),
            isEmpty,
            reason: 'Hiding the app must not save an untouched copy',
          );
          await tester.tap(editorCloseControl(tester));
          await settleEditor(tester);
          expect(find.text(en.beaconCreateLeaveTitle), findsNothing);
          // Create routes keep no history, so closing the copy returns to
          // the screen the create flow was opened from.
          expect(router.stack.map((page) => page.routeData.name), ['TestHome']);
          expect(editorFor(kind), findsNothing);
          expect(
            wire.mutations,
            isEmpty,
            reason: 'Closing without edits must not persist a draft',
          );
        });
      },
    );
  }
}

Future<void> _openPrefilledEditor(WidgetTester tester, BeaconKind kind) async {
  await pickSource(tester, kind);
  final field = kind == BeaconKind.post ? postBodyField : requestTitleField;
  final expected = kind == BeaconKind.post
      ? postSourceBody
      : 'Copy of $parcelTitle';
  await waitForEditorState(
    tester,
    () => field.evaluate().length == 1 && fieldText(tester, field) == expected,
    description: 'A new editor should display the selected source content',
  );
  await settleEditor(tester);
  expect(pickerTitle, findsNothing);
}
