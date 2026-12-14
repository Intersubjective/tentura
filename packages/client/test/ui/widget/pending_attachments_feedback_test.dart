import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../features/beacon_threads/support/room_send_harness.dart';
import '../../support/attachment_feedback_fixtures.dart';
import '../../support/phone_surface.dart';

/// Test-only stateful surface that consumes the same picker API as the forms.
class _PickerHost extends StatefulWidget {
  const _PickerHost(this.images, this.clipboard);

  final ImageRepository images;
  final ClipboardImageRepository clipboard;

  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost>
    with PendingAttachmentsMixin<_PickerHost> {
  @override
  ImageRepository get attachmentImageRepository => widget.images;

  @override
  ClipboardImageRepository get attachmentClipboardRepository =>
      widget.clipboard;

  Future<AttachmentPickOutcome> pick({required bool photos}) =>
      photos ? pickImageAttachments() : pickFileAttachments();

  @override
  Widget build(BuildContext context) => const Scaffold();
}

void main() {
  testWidgets(
    'the picker reports the matching typed reason for each rejected attachment',
    (tester) async {
      final images = AttachmentFeedbackImages();
      final files = AttachmentFeedbackFiles.install();
      final clipboard = AttachmentFeedbackClipboard(supported: true);
      final results = <AttachmentRejection, Object?>{};
      final acceptedNames = <AttachmentRejection, List<String>>{};
      final messages = <AttachmentRejection, bool>{};
      for (final rejection in AttachmentRejection.values) {
        rejection.prepare(images, files);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('ru'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            theme: TenturaTheme.light(),
            home: _PickerHost(images, clipboard),
          ),
        );
        final state = tester.state<_PickerHostState>(find.byType(_PickerHost));
        // Capacity must not remove any earlier attachment either.
        final count = rejection == AttachmentRejection.capacity
            ? kMaxRoomMessageAttachments
            : 1;
        for (var index = 0; index < count; index++) {
          state.addPendingUpload(feedbackPhoto('already-picked-$index.png'));
        }
        results[rejection] = await tester.runAsync<Object?>(
          () => state
              .pick(photos: rejection.usesPhotos)
              .timeout(const Duration(seconds: 5)),
        );
        await pumpSendFrames(tester);
        messages[rejection] = find
            .textContaining(rejection.message(sendTestCopy), findRichText: true)
            .evaluate()
            .isNotEmpty;
        acceptedNames[rejection] = state.pendingUploads
            .map((upload) => upload.fileName)
            .toList();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      // Check the meaning, not just distinct values: a capacity result must
      // never ask a consumer to report an invalid image, for example.
      expect(results, {
        AttachmentRejection.capacity: AttachmentPickOutcome.capacity,
        AttachmentRejection.oversize: AttachmentPickOutcome.oversize,
        AttachmentRejection.invalidImage: AttachmentPickOutcome.invalidImage,
        AttachmentRejection.emptyFile: AttachmentPickOutcome.emptyFile,
      });
      expect(
        messages.values,
        everyElement(isTrue),
        reason: 'each rejection explains itself in Russian: $messages',
      );
      expect(acceptedNames, {
        for (final rejection in AttachmentRejection.values)
          rejection: [
            for (
              var index = 0;
              index <
                  (rejection == AttachmentRejection.capacity
                      ? kMaxRoomMessageAttachments
                      : 1);
              index++
            )
              'already-picked-$index.png',
          ],
      });
    },
  );

  testWidgets(
    'Chat explains rejected attachments and keeps them out of the composer',
    (tester) async {
      await usePhoneSurface(tester);
      final images = AttachmentFeedbackImages();
      final files = AttachmentFeedbackFiles.install();
      final session = RoomSendHarness(RecordingRoomSendRepository());
      await session.register(images: images);
      final messages = <AttachmentRejection, bool>{};
      final previews = <AttachmentRejection, List<String>>{};
      for (final rejection in AttachmentRejection.values) {
        rejection.prepare(images, files);
        final room = session.newRoom();
        await session.mount(tester, room);
        await tester.tap(
          find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(
            rejection.usesPhotos
                ? sendTestCopy.beaconRoomAttachPickImages
                : sendTestCopy.beaconRoomAttachPickFiles,
          ),
        );
        await pumpSendFrames(tester);
        messages[rejection] = find
            .textContaining(rejection.message(sendTestCopy), findRichText: true)
            .evaluate()
            .isNotEmpty;
        previews[rejection] = tester
            .widgetList<PendingAttachmentPreview>(
              find.byType(PendingAttachmentPreview),
            )
            .map((preview) => preview.upload.fileName)
            .toList();
        await tester.pumpWidget(const SizedBox.shrink());
        await room.close();
      }
      expect(
        messages.values,
        everyElement(isTrue),
        reason: 'missing rejection copy: $messages',
      );
      expect(previews, {
        for (final rejection in AttachmentRejection.values)
          rejection: [
            if (rejection == AttachmentRejection.capacity)
              for (var i = 0; i < kMaxRoomMessageAttachments; i++)
                'photo-$i.png',
          ],
      });
    },
  );

  testWidgets('Chat shows disabled Paste image with a clipboard explanation', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final clipboard = AttachmentFeedbackClipboard(supported: false);
    final session = RoomSendHarness(RecordingRoomSendRepository());
    await session.register(clipboard: clipboard);
    final room = session.newRoom();
    addTearDown(room.close);
    await session.mount(tester, room);

    final name = sendTestCopy.beaconRoomAttachPasteImage;
    final inlinePaste = find.byWidgetPredicate(
      (w) => w is IconButton && w.tooltip == name,
    );
    if (inlinePaste.evaluate().isNotEmpty) {
      expect(tester.widget<IconButton>(inlinePaste).onPressed, isNull);
    } else {
      await tester.tap(
        find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip),
      );
      await tester.pumpAndSettle();
      final menuPaste = find.ancestor(
        of: find.text(name),
        matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
      );
      expect(tester.widget<PopupMenuItem<Object?>>(menuPaste).enabled, isFalse);
    }
    final explanation = sendTestCopy.beaconRoomAttachPasteImageUnsupported;
    expect(
      find.text(explanation).evaluate().isNotEmpty ||
          find.byTooltip(explanation).evaluate().isNotEmpty,
      isTrue,
    );
    expect(
      clipboard.reads,
      0,
      reason: 'disabled is visible before a clipboard read',
    );
  });
}
