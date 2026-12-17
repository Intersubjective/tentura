import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Fake the platform gallery rather than the production ImageRepository.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../features/beacon_threads/support/room_send_harness.dart';
import '../../support/attachment_feedback_fixtures.dart';
import '../../support/large_attachment_image_fixtures.dart';
import '../../support/phone_surface.dart';

final class _ChatPhotoPicker extends AttachmentFeedbackImages {
  final selection = Completer<List<ImagePicked>>();
  int requests = 0;

  @override
  Future<List<ImagePicked>> pickMultipleImages() {
    requests++;
    return selection.future;
  }
}

final class _TruncatedGallery extends ImagePickerPlatform {
  _TruncatedGallery(this.extension, this.makeBytes);

  final String extension;
  final Uint8List Function() makeBytes;

  int requests = 0;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async {
    requests++;
    return [
      XFile.fromData(
        makeBytes(),
        name: 'truncated.$extension',
        // Web needs to create a blob URL; native derives the name from path.
        path: kIsWeb ? null : 'truncated.$extension',
      ),
    ];
  }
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
            home: AttachmentFeedbackPickerHost(images, clipboard),
          ),
        );
        final state = tester.state<AttachmentFeedbackPickerHostState>(
          find.byType(AttachmentFeedbackPickerHost),
        );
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

  for (final (format, extension, makeBytes) in [
    ('JPEG', 'jpg', attachmentJpegWithoutScan),
    ('PNG', 'png', truncatedAttachmentPng),
  ]) {
    testWidgets('Chat explains a truncated $format without showing a preview', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final gallery = _TruncatedGallery(extension, makeBytes);
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = gallery;
      addTearDown(() => ImagePickerPlatform.instance = previous);
      final session = RoomSendHarness(RecordingRoomSendRepository());
      await session.register(); // Use the real ImageRepository.
      final room = session.newRoom();
      addTearDown(room.close);
      await session.mount(tester, room);

      await tester.tap(
        find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(sendTestCopy.beaconRoomAttachPickImages));
      final preview = inSendComposer(find.byType(PendingAttachmentPreview));
      final rejection = find.text(
        sendTestCopy.beaconRoomAttachmentInvalidImage,
        findRichText: true,
      );
      // Let validation finish even if it runs off the UI isolate; stop at
      // either observable result so we don't pump past the snackbar's lifetime.
      const frame = Duration(milliseconds: 16);
      final elapsed = Stopwatch()..start();
      do {
        await tester.pump(frame);
        if (preview.evaluate().isNotEmpty || rejection.evaluate().isNotEmpty) {
          break;
        }
        await tester.runAsync(() => Future<void>.delayed(frame));
      } while (elapsed.elapsed < const Duration(seconds: 5));

      expect(gallery.requests, 1);
      expect(tester.takeException(), isNull);
      expect(
        (
          messages: rejection.evaluate().length,
          previews: preview.evaluate().length,
        ),
        (messages: 1, previews: 0),
      );
    });
  }

  testWidgets('Chat previews a large photo without blocking the next UI event', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final images = _ChatPhotoPicker();
    final photo = ImagePicked(
      bytes: largeAttachmentJpeg(),
      fileName: 'big.jpg',
    );
    final session = RoomSendHarness(RecordingRoomSendRepository());
    await session.register(images: images);
    final room = session.newRoom();
    addTearDown(room.close);
    await session.mount(tester, room);

    await tester.tap(find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip));
    await tester.pumpAndSettle();
    await tester.tap(find.text(sendTestCopy.beaconRoomAttachPickImages));
    await tester.pumpAndSettle();
    expect(images.requests, 1, reason: 'Photos must open the image picker');
    final eventDelay = await tester.runAsync(() async {
      final nextEvent = Completer<Duration>();
      final clock = Stopwatch()..start();
      Timer.run(() => nextEvent.complete(clock.elapsed));
      images.selection.complete([photo]);
      // The menu registered its picker continuation in the widget test zone.
      // Flush it while the real timer watches for a blocked event loop.
      await tester.pump();
      return nextEvent.future.timeout(const Duration(seconds: 2));
    });
    expect(eventDelay, isNotNull);
    final preview = inSendComposer(find.byType(PendingAttachmentPreview));
    final rejection = find.text(
      sendTestCopy.beaconRoomAttachmentInvalidImage,
      findRichText: true,
    );
    // Pump frames and give real async work (such as isolate validation) time
    // to deliver a result. Stop at a rejection too, before its snackbar hides.
    final elapsed = Stopwatch()..start();
    do {
      await tester.pump(const Duration(milliseconds: 16));
      if (preview.evaluate().isNotEmpty || rejection.evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(
          const Duration(milliseconds: 16),
        ),
      );
    } while (elapsed.elapsed < const Duration(seconds: 20));
    expect(rejection, findsNothing);
    expect(preview, findsOneWidget);
    expect(
      tester.widget<PendingAttachmentPreview>(preview).upload.fileName,
      'big.jpg',
    );
    expect(tester.takeException(), isNull);
    expect(
      eventDelay,
      lessThanOrEqualTo(const Duration(milliseconds: 250)),
      reason: 'validating the selected photo must not block the UI event loop',
    );
  }, tags: ['timing']);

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
