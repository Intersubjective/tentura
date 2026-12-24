import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/post_draft_wire.dart' show restoredPostAttachments;
import '../../support/remote_wire_harness.dart';
import '../beacon/copy_source_picker_test_support.dart';
import 'copy_existing_action_test_support.dart';

const _fileName = 'chairs.txt';
const _fileId = 'Achairs00001';
const _copiedDraftId = 'Bcopiedpost1';
const _recipientId = 'Urecipient001';
const _recipientName = 'Anna';
const _pastAutosave = Duration(milliseconds: 1700);
final _form = editorFor(BeaconKind.post);
final _previews = find.byType(PendingAttachmentPreview);
final _lifetime = find.byType(SegmentedButton<int>);
final _recipients = find.byType(ForwardRecipientPicker);

class _AttachmentCopyWire extends CopyEditorWire {
  _AttachmentCopyWire({super.postSourceIsDraft, this.draftHasFile = true});

  final bool draftHasFile;

  late final _picker = PickerWire(
    posts: [
      postSource(
        postSourceId,
        '',
        status: postSourceIsDraft ? BeaconStatus.draft : BeaconStatus.open,
      ),
    ],
  );

  @override
  PickerWire get picker => _picker;

  Map<String, dynamic> _draftFile(String id) => {
    ...restoredPostAttachments().first,
    'id': id == _copiedDraftId ? 'Acopiedfile1' : _fileId,
    'beacon_id': id,
    'file_name': _fileName,
    'file_url': 'https://draft.test/attachments/$_fileName',
  };

  @override
  Map<String, dynamic> beacon(String id) => {
    ...super.beacon(id == _copiedDraftId ? savedPostId : id),
    'id': id,
    'description': '',
    if (id == _copiedDraftId ||
        (id == postSourceId && postSourceIsDraft && draftHasFile))
      'post_draft_attachments': [_draftFile(id)],
  };

  @override
  Future<Map<String, dynamic>> respond(WireSent call) async =>
      switch (call.operationName) {
        'RoomMessageTarget' => {
          'roomMessageTarget': {
            ...(await super.respond(call))['roomMessageTarget']
                as Map<String, dynamic>,
            'body': '',
            'attachmentsJson': jsonEncode([
              {
                'id': _fileId,
                'kind': BeaconRoomMessageAttachmentKind.file,
                'position': 0,
                'mime': 'text/plain',
                'sizeBytes': 5,
                'fileName': _fileName,
              },
            ]),
          },
        },
        'BeaconFork' => {
          'beaconFork': {'__typename': 'v2_Beacon', 'id': _copiedDraftId},
        },
        'ForwardCandidatesFetch' => {
          'forwardCandidates': [
            {
              '__typename': 'v2_user',
              'id': _recipientId,
              'displayName': _recipientName,
              'description': '',
              'my_vote': 1,
              'trusts_viewer': true,
              'is_mutual_friend': true,
              'shares_active_context': true,
              'scores': <Object>[],
            },
          ],
        },
        'PostPublish' => {
          'postPublish': {
            '__typename': 'v2_PostPublishResult',
            'beaconId': call.variables['id'],
            'rootMessageId': 'Mnewroot0001',
            'expiresAt': null,
          },
        },
        _ => await super.respond(call),
      };
}

L10n _l10n(WidgetTester tester) => L10n.of(tester.element(_form))!;

bool _canGoNext(WidgetTester tester) =>
    tester.widget<FilledButton>(postNextButton).onPressed != null;

Future<void> _waitForSource(
  WidgetTester tester,
  _AttachmentCopyWire wire,
) async {
  final copyAction = find.text(
    _l10n(tester).copyExistingAction,
    findRichText: true,
  );
  await waitForEditorState(
    tester,
    () =>
        wire
            .calls('BeaconFetchById')
            .any((call) => call.variables['id'] == postSourceId) &&
        postBodyField.evaluate().length == 1 &&
        tester.widget<TextField>(postBodyField).enabled == true &&
        copyAction.evaluate().isEmpty,
    description: 'The chosen Post should finish loading into the copy form',
  );
  await settleEditor(tester);
}

Future<void> _copyPostFromPicker(
  WidgetTester tester,
  RootRouter router,
  _AttachmentCopyWire wire,
) async {
  await openNewEditor(tester, router, BeaconKind.post);
  final l10n = _l10n(tester);
  final copyAction = find.text(l10n.copyExistingAction, findRichText: true);
  await revealEditorControl(tester, copyAction);
  await tester.tap(copyAction);
  final source = find.text(
    wire.postSourceIsDraft ? l10n.postDraftUntitled : l10n.postScreenTitle,
  );
  await waitForPicker(tester, find.text(l10n.copySourcePickerTitle));
  await waitForPicker(tester, source);
  await revealEditorControl(tester, source);
  await tester.tap(source);
  await _waitForSource(tester, wire);
  expect(find.text(l10n.copySourcePickerTitle), findsNothing);
  if (!wire.postSourceIsDraft) {
    expect(wire.calls('RoomMessageTarget'), isNotEmpty);
  }
}

Future<void> _outlastAutosave(WidgetTester tester) async {
  await Future<void>.delayed(_pastAutosave);
  await tester.pump(_pastAutosave);
  await settleEditor(tester);
}

Future<void> _tapNext(WidgetTester tester) async {
  await revealEditorControl(tester, postNextButton);
  await tester.tap(postNextButton);
  await tester.pump();
  // If Next is disabled, stay in the form so the caller can report the missing
  // fork or recipients step, rather than a timeout waiting for the transition.
  if (postNextButton.evaluate().isEmpty) {
    await waitForEditorState(
      tester,
      () =>
          _recipients.evaluate().isNotEmpty ||
          find
              .text(_l10n(tester).beaconRecipientsPrepareFailed)
              .evaluate()
              .isNotEmpty,
      description: 'Next should finish preparing the recipients step',
    );
  }
  await settleEditor(tester);
}

void _expectForkThenSave(
  _AttachmentCopyWire wire, {
  required int lifetime,
  int? policy,
}) {
  expect(wire.calls('BeaconCreate'), isEmpty);
  final forks = wire.calls('BeaconFork');
  expect(forks, hasLength(1), reason: 'Save should fork the chosen Post once');
  expect(forks.single.variables['id'], postSourceId);
  final saves = wire.calls('PostUpdateDraft');
  expect(saves, isNotEmpty);
  expect(
    wire.sent.indexOf(forks.single),
    lessThan(wire.sent.indexOf(saves.first)),
  );
  expect(saves.first.variables, containsPair('id', _copiedDraftId));
  expect(saves.first.variables, containsPair('body', ''));
  if (policy != null) {
    expect(saves.first.variables, containsPair('forwardPolicy', policy));
  }
  expect(saves.first.variables, containsPair('lifetimeHours', lifetime));
}

void _expectOneFilePreview() {
  expect(_previews, findsOneWidget);
  expect(
    find.descendant(of: _previews, matching: find.text(_fileName)),
    findsOneWidget,
  );
}

void main() {
  testWidgets(
    'a file-only published Post is ready to copy without saving on open, hide or close',
    (tester) async {
      final wire = _AttachmentCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        final l10n = _l10n(tester);
        expect(fieldText(tester, postBodyField), isEmpty);
        final nextWasEnabled = _canGoNext(tester);
        expect(wire.mutations, isEmpty);

        await _outlastAutosave(tester);
        expect(
          wire.mutations,
          isEmpty,
          reason: 'Opening a copy is not an edit',
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        try {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(
            wire.mutations,
            isEmpty,
            reason: 'Hiding must not save an untouched copy',
          );
        } finally {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        }
        await _outlastAutosave(tester);
        expect(tester.takeException(), isNull);
        expect(
          wire.mutations,
          isEmpty,
          reason: 'Resuming must not save an untouched copy',
        );

        await tester.tap(editorCloseControl(tester));
        await _outlastAutosave(tester);
        expect(tester.takeException(), isNull);
        expect(find.text(l10n.beaconCreateLeaveTitle), findsNothing);
        expect(router.stack.map((page) => page.routeData.name), ['TestHome']);
        expect(
          wire.mutations,
          isEmpty,
          reason: 'Closing must not save an untouched copy',
        );
        expect(
          nextWasEnabled,
          isTrue,
          reason: 'The file alone should enable Next on open',
        );
      });
    },
  );

  testWidgets(
    'a file enables Next on a copied draft, but an empty draft stays disabled',
    (tester) async {
      final emptyWire = _AttachmentCopyWire(
        postSourceIsDraft: true,
        draftHasFile: false,
      );
      await withCopyEditor(tester, emptyWire, (router) async {
        await _copyPostFromPicker(tester, router, emptyWire);
        expect(fieldText(tester, postBodyField), isEmpty);
        expect(_canGoNext(tester), isFalse);
        await _outlastAutosave(tester);
        expect(emptyWire.mutations, isEmpty);
        await tester.tap(editorCloseControl(tester));
        await settleEditor(tester);
        expect(router.stack.map((page) => page.routeData.name), ['TestHome']);
        expect(emptyWire.mutations, isEmpty);
      });

      final wire = _AttachmentCopyWire(postSourceIsDraft: true);
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        expect(fieldText(tester, postBodyField), isEmpty);
        expect(wire.mutations, isEmpty);
        expect(
          _canGoNext(tester),
          isTrue,
          reason: 'The saved draft file should enable Next on open',
        );
      });
    },
  );

  for (final (source, isDraft) in [
    ('a published Post', false),
    ('a saved draft', true),
  ]) {
    testWidgets(
      'an untouched copy previews the file from $source before making a draft',
      (tester) async {
        final wire = _AttachmentCopyWire(postSourceIsDraft: isDraft);
        await withCopyEditor(tester, wire, (router) async {
          await _copyPostFromPicker(tester, router, wire);
          expect(
            find.text(_l10n(tester).beaconCreateNextRecipients),
            findsOneWidget,
          );
          // Reveal the attachment section on the narrow, Russian-language form.
          await revealEditorControl(
            tester,
            find.byIcon(Icons.attach_file_rounded),
          );
          expect(tester.takeException(), isNull);
          expect(wire.mutations, isEmpty);
          _expectOneFilePreview();
        }, locale: const Locale('ru'));
      },
    );
  }

  testWidgets(
    'Next forks the source once, saves the displayed settings and opens recipients',
    (tester) async {
      final wire = _AttachmentCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        final shownLifetime = tester
            .widget<SegmentedButton<int>>(_lifetime)
            .selected
            .single;
        final shownPolicy =
            tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value
            ? BeaconForwardPolicyValue.open.value
            : BeaconForwardPolicyValue.closed.value;
        expect(wire.mutations, isEmpty);
        await _tapNext(tester);
        _expectForkThenSave(wire, lifetime: shownLifetime, policy: shownPolicy);
        expect(_recipients, findsOneWidget);
        expect(
          find.text(_l10n(tester).beaconRecipientsPrepareFailed),
          findsNothing,
        );
      });
    },
  );

  testWidgets(
    'returning from recipients shows the copied file once and keeps Next enabled',
    (tester) async {
      final wire = _AttachmentCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        await _tapNext(tester);
        expect(
          _recipients,
          findsOneWidget,
          reason: 'Next should open recipients after forking',
        );
        expect(wire.calls('BeaconFork'), hasLength(1));
        await tester.tap(editorCloseControl(tester)); // Back from recipients.
        await settleEditor(tester);
        expect(_recipients, findsNothing);
        _expectOneFilePreview();
        expect(_canGoNext(tester), isTrue);
      });
    },
  );

  testWidgets(
    'Send publishes the copied file-only draft to the selected recipient and opens it',
    (tester) async {
      final wire = _AttachmentCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        await _tapNext(tester);
        expect(
          _recipients,
          findsOneWidget,
          reason: 'Next should open recipients after forking',
        );
        final recipient = find.byKey(
          TestIds.key(TestIds.forwardRecipient(_recipientId)),
        );
        await waitForEditorState(
          tester,
          () => recipient.evaluate().isNotEmpty,
          description: 'The recipient picker should list Anna',
        );
        expect(find.text(_recipientName), findsOneWidget);
        await revealEditorControl(tester, recipient);
        await tester.tap(recipient);
        await settleEditor(tester);
        expect(wire.calls('PostPublish'), isEmpty);
        final send = find.text(_l10n(tester).postCreateSendToCount(1));
        await revealEditorControl(tester, send);
        await tester.tap(send);
        await waitForEditorState(
          tester,
          () => find.text(publishedScreenText).evaluate().isNotEmpty,
          description: 'Send should open the published Post',
        );
        await settleEditor(tester);
        final publishes = wire.calls('PostPublish');
        expect(publishes, hasLength(1));
        expect(publishes.single.variables, containsPair('id', _copiedDraftId));
        expect(publishes.single.variables, containsPair('body', ''));
        expect(
          publishes.single.variables,
          containsPair('recipientIds', [_recipientId]),
        );
        expect(router.currentUrl, endsWith('/$_copiedDraftId'));
        expect(_form, findsNothing);
      });
    },
  );

  testWidgets(
    'changing only lifetime forks and autosaves the copy with six hours',
    (tester) async {
      final wire = _AttachmentCopyWire();
      await withCopyEditor(tester, wire, (router) async {
        await _copyPostFromPicker(tester, router, wire);
        final sixHours = find.text(_l10n(tester).postCreateLifetime6h);
        expect(
          tester.widget<SegmentedButton<int>>(_lifetime).selected,
          isNot(contains(6)),
        );
        await revealEditorControl(tester, sixHours);
        await tester.tap(sixHours);
        await tester.pump();
        expect(tester.widget<SegmentedButton<int>>(_lifetime).selected, {6});
        expect(
          wire.mutations,
          isEmpty,
          reason: 'The lifetime edit should use debounced autosave',
        );
        await _outlastAutosave(tester);
        _expectForkThenSave(wire, lifetime: 6);
      });
    },
  );

  testWidgets('typing and clearing the body leaves Next enabled by the file', (
    tester,
  ) async {
    final wire = _AttachmentCopyWire();
    await withCopyEditor(tester, wire, (router) async {
      await _copyPostFromPicker(tester, router, wire);
      await revealEditorControl(tester, postBodyField);
      await tester.enterText(postBodyField, 'Temporary text');
      await tester.pump();
      expect(fieldText(tester, postBodyField), 'Temporary text');
      expect(_canGoNext(tester), isTrue);
      // Clear within the same autosave window, before a server draft exists.
      await tester.enterText(postBodyField, '');
      await tester.pump();
      expect(fieldText(tester, postBodyField), isEmpty);
      expect(wire.mutations, isEmpty);
      expect(
        _canGoNext(tester),
        isTrue,
        reason: 'Clearing the body does not remove the file',
      );
    });
  });
}
