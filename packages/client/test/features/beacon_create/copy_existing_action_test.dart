import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/use_case/beacon_hierarchy_case.dart';
import 'package:tentura/domain/use_case/post_bud_case.dart';
import 'package:tentura/features/beacon_create/ui/widget/info_tab.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../domain/use_case/fake_beacon_hierarchy_ports.dart';
import '../../support/attachment_feedback_fixtures.dart'
    show AttachmentFeedbackFiles;
import '../beacon/copy_source_picker_test_support.dart' show waitForPicker;
import 'copy_existing_action_test_support.dart';
import 'fake_beacon_ports.dart';
import 'post_bud_fakes.dart';

void main() {
  final en = lookupL10n(const Locale('en'));

  for (final (kind, name) in [
    (BeaconKind.request, 'Request'),
    (BeaconKind.post, 'Post'),
  ]) {
    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'a blank new $name offers one enabled copy action in ${locale.languageCode}',
        (tester) async {
          await withCopyEditor(tester, CopyEditorWire(), (router) async {
            await openNewEditor(tester, router, kind);
            final inRussian = locale.languageCode == 'ru';
            final action = inRussian
                ? find.text(russianCopyActionLabel(), findRichText: true)
                : copyExistingAction;
            await expectCopyActionOffered(tester, action);
            await openCopyActionPlace(tester);
            await revealEditorControl(tester, action);
            if (inRussian) expect(copyExistingAction, findsNothing);
            await tester.tap(action);
            await waitForPicker(
              tester,
              find.text(lookupL10n(locale).copySourcePickerTitle),
            );
          }, locale: locale);
        },
      );
    }
  }

  for (final (name, field) in [
    ('title', requestTitleField),
    ('description', requestDescriptionField),
  ]) {
    testWidgets('entering only a Request $name hides the copy action', (
      tester,
    ) async {
      await withCopyEditor(tester, CopyEditorWire(), (router) async {
        await openNewEditor(tester, router, BeaconKind.request);
        await expectCopyActionOffered(tester);
        await revealEditorControl(tester, field);
        final before = tester.getTopLeft(field);
        await tester.enterText(field, 'My own $name');
        await tester.pump();
        await settleEditor(tester);
        expect(
          tester.getTopLeft(field),
          before,
          reason: 'The field must not move as the action goes away',
        );
        expect(fieldText(tester, field), 'My own $name');
        final other = name == 'title'
            ? requestDescriptionField
            : requestTitleField;
        expect(fieldText(tester, other), isEmpty);
        await expectNoCopyAction(tester);
      });
    });
  }

  for (final (mode, draftId, editId, forkSourceId, visible) in [
    ('saved draft', savedRequestId, '', '', en.editDraftTitle),
    ('published Request being edited', '', parcelId, '', en.editBeaconTitle),
    ('Request copy', '', '', parcelId, 'Copied from ‘$parcelTitle’'),
  ]) {
    testWidgets('a $mode does not offer a copy source', (tester) async {
      await withCopyEditor(tester, CopyEditorWire(), (router) async {
        unawaited(
          router.createBeacon(
            draftId: draftId,
            editId: editId,
            forkSourceId: forkSourceId,
          ),
        );
        await waitForPicker(tester, find.text(visible, findRichText: true));
        await settleEditor(tester);
        expect(requestTitleField, findsOneWidget);
        await expectNoCopyAction(tester);
        await expectBlankEditorOffersCopy(tester, router, BeaconKind.request);
      });
    });
  }

  for (final fromPost in [false, true]) {
    final mode = fromPost ? 'Request made from a Post' : 'child Request';
    testWidgets('a blank $mode does not offer an unrelated copy source', (
      tester,
    ) async {
      final fixture = BudHarness();
      await withCopyEditor(
        tester,
        CopyEditorWire(),
        (router) async {
          unawaited(
            router.createBeacon(
              parentBeaconId: fromPost ? postSourceId : parcelId,
            ),
          );
          await waitForPicker(
            tester,
            fromPost
                ? find.text(en.postBudAction)
                : find.byKey(InfoTab.childOfBannerKey),
          );
          expectEmptyEditor(tester, BeaconKind.request);
          await expectNoCopyAction(tester);
          await expectBlankEditorOffersCopy(tester, router, BeaconKind.request);
        },
        registerMode: () {
          GetIt.I
            ..registerSingleton<BeaconHierarchyCase>(
              buildBeaconHierarchyCaseForTest(
                fixture.hierarchy,
                createCase: fixture.createCase,
                beacons: fixture.write,
                commandStore: InMemoryBeaconChildCommandStore(),
              ),
            )
            ..registerSingleton<PostBudCase>(fixture.postBudCase);
        },
      );
    });
  }

  testWidgets('typing in an empty Post hides the copy action', (tester) async {
    await withCopyEditor(tester, CopyEditorWire(), (router) async {
      await openNewEditor(tester, router, BeaconKind.post);
      await expectCopyActionOffered(tester);
      await tester.enterText(postBodyField, 'My own Post');
      await tester.pump();
      expect(fieldText(tester, postBodyField), 'My own Post');
      await expectNoCopyAction(tester);
    });
  });

  for (final (label, icon) in [
    ('photo', Icons.photo_outlined),
    ('file', Icons.attach_file_rounded),
  ]) {
    testWidgets(
      'attaching a $label hides the copy action even with no Post text',
      (tester) async {
        if (label == 'file') {
          AttachmentFeedbackFiles.install().next = RoomPendingUpload(
            bytes: Uint8List.fromList('Parcel details'.codeUnits),
            fileName: 'parcel.txt',
            mimeType: 'text/plain',
          );
        }
        final create = Completer<void>();
        final write = FakeBeaconWritePort()..createHold = create;
        await withCopyEditor(tester, CopyEditorWire(), (router) async {
          try {
            await openNewEditor(tester, router, BeaconKind.post);
            await expectCopyActionOffered(tester);
            final attach = find.byIcon(icon);
            await revealEditorControl(tester, attach);
            await tester.tap(attach);
            await waitForPicker(tester, find.byType(PendingAttachmentPreview));
            expect(fieldText(tester, postBodyField), isEmpty);
            // The attachment itself disqualifies the form, before any server
            // draft can have been assigned.
            await expectNoCopyAction(tester);
          } finally {
            create.complete();
          }
        }, writePort: write);
      },
    );
  }

  testWidgets('the Post recipients step does not offer a copy source', (
    tester,
  ) async {
    await withCopyEditor(tester, CopyEditorWire(), (router) async {
      await openNewEditor(tester, router, BeaconKind.post);
      await expectCopyActionOffered(tester);
      await tester.enterText(postBodyField, 'My own Post');
      await tester.pump();
      await tester.tap(postNextButton);
      await waitForPicker(tester, find.text(en.beaconRecipients));
      await expectNoCopyAction(tester);
    });
  });

  testWidgets(
    'reopening a blank saved Post draft does not offer a copy source',
    (tester) async {
      final wire = CopyEditorWire();
      await withCopyEditor(tester, wire, (router) async {
        unawaited(router.createPost(draftId: savedPostId));
        await waitForEditorState(
          tester,
          () => wire
              .calls('BeaconFactCardList')
              .any(
                (call) => call.variables['beaconId'] == savedPostId,
              ),
          description: 'The saved Post draft should load',
        );
        await settleEditor(tester);
        expectEmptyEditor(tester, BeaconKind.post);
        await expectNoCopyAction(tester);
        await expectBlankEditorOffersCopy(tester, router, BeaconKind.post);
      });
    },
  );

  testWidgets('a Post started from a copy does not offer another source', (
    tester,
  ) async {
    await withCopyEditor(tester, CopyEditorWire(), (router) async {
      await openNewEditor(tester, router, BeaconKind.post);
      await pickSource(tester, BeaconKind.post);
      await waitForEditorState(
        tester,
        () =>
            postBodyField.evaluate().length == 1 &&
            fieldText(tester, postBodyField) == postSourceBody,
        description: 'The copy should populate the Post editor',
      );
      await settleEditor(tester);
      await expectNoCopyAction(tester);
    });
  });
}

/// Positive control for a mode without the action: a blank create screen
/// opened afterwards in the same app does offer it.
Future<void> expectBlankEditorOffersCopy(
  WidgetTester tester,
  RootRouter router,
  BeaconKind kind,
) async {
  router.popUntilRoot();
  await settleEditor(tester);
  await openNewEditor(tester, router, kind);
  await expectCopyActionOffered(tester);
}
