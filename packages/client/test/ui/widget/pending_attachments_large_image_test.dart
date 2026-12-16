import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../features/beacon_create/fake_beacon_ports.dart' show kTinyPng;
import '../../support/attachment_feedback_fixtures.dart';
import '../../support/large_attachment_image_fixtures.dart';
import '../../support/phone_surface.dart';

const _tickPeriod = Duration(milliseconds: 16);
const _gapLimit = Duration(milliseconds: 250);
// An off-isolate decoder is allowed to take longer than the tick-gap budget.
const _pickDeadline = Duration(seconds: 20);
final _copy = lookupL10n(const Locale('ru'));
final _invalidImageMessage = find.text(
  _copy.beaconRoomAttachmentInvalidImage,
  findRichText: true,
);

Future<AttachmentFeedbackPickerHostState> _mountPicker(
  WidgetTester tester,
  AttachmentFeedbackImages images,
  AttachmentFeedbackClipboard clipboard,
) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: AttachmentFeedbackPickerHost(images, clipboard),
    ),
  );
  return tester.state<AttachmentFeedbackPickerHostState>(
    find.byType(AttachmentFeedbackPickerHost),
  );
}

Iterable<String> _names(AttachmentFeedbackPickerHostState host) =>
    host.pendingUploads.map((upload) => upload.fileName);

typedef _PickSample = ({AttachmentPickOutcome? outcome, Duration maxGap});

Future<_PickSample> _measurePick(
  Future<AttachmentPickOutcome> Function() pick,
) async {
  final clock = Stopwatch()..start();
  final firstTick = Completer<void>();
  final stalled = Completer<_PickSample>();
  var previous = Duration.zero;
  var maxGap = Duration.zero;
  void sample() {
    final now = clock.elapsed;
    final gap = now - previous;
    if (gap > maxGap) maxGap = gap;
    previous = now;
  }

  final timer = Timer.periodic(_tickPeriod, (_) {
    if (firstTick.isCompleted) {
      sample();
      if (maxGap > _gapLimit && !stalled.isCompleted) {
        stalled.complete((outcome: null, maxGap: maxGap));
      }
    } else {
      previous = clock.elapsed;
      firstTick.complete();
    }
  });
  try {
    await firstTick.future.timeout(const Duration(milliseconds: 400));
    return await Future.any<_PickSample>([
      pick().then((outcome) {
        // Synchronous validation can resolve its Future in a microtask
        // before the delayed periodic timer gets another turn.
        sample();
        return (outcome: outcome, maxGap: maxGap);
      }),
      // Fail at the first overdue heartbeat, without waiting for a still
      // pending validation. The separate deadline bounds a hung pick even
      // when the heartbeat remains healthy.
      stalled.future,
    ]).timeout(_pickDeadline);
  } finally {
    timer.cancel();
  }
}

Future<AttachmentPickOutcome?> _pick(
  WidgetTester tester,
  Future<AttachmentPickOutcome> Function() action,
) => tester.runAsync(() => action().timeout(_pickDeadline));

class _DeferredImages extends AttachmentFeedbackImages {
  final selection = Completer<List<ImagePicked>>();

  @override
  Future<List<ImagePicked>> pickMultipleImages() => selection.future;
}

void main() {
  final jpeg = largeAttachmentJpeg();
  final big = ImagePicked(bytes: jpeg, fileName: 'big.jpg');
  final small = ImagePicked(
    bytes: Uint8List.fromList(kTinyPng),
    fileName: 'small.png',
  );
  final jpegUpload = RoomPendingUpload(
    bytes: jpeg,
    fileName: big.fileName,
    mimeType: 'image/jpeg',
  );
  late AttachmentFeedbackImages images;
  late AttachmentFeedbackClipboard clipboard;
  setUp(() {
    images = AttachmentFeedbackImages();
    clipboard = AttachmentFeedbackClipboard(supported: true);
  });

  testWidgets('picking a large photo adds it without stalling the UI isolate', (
    tester,
  ) async {
    expect(jpeg.length, lessThan(kMaxRoomMessageAttachmentBytes));
    images.next = [big];
    final host = await _mountPicker(tester, images, clipboard);
    final sample = (await tester.runAsync(
      () => _measurePick(host.pickImageAttachments),
    ))!;
    await tester.pumpAndSettle();
    expect(
      sample.maxGap,
      lessThanOrEqualTo(_gapLimit),
      reason: 'photo validation must not delay UI timer ticks',
    );
    expect(sample.outcome, AttachmentPickOutcome.added);
    expect(_names(host), ['big.jpg']);
    expect(_invalidImageMessage, findsNothing);
  }, tags: ['timing']);

  testWidgets('pasting a large JPEG adds it without stalling the UI isolate', (
    tester,
  ) async {
    clipboard.next = jpegUpload;
    final host = await _mountPicker(tester, images, clipboard);
    final sample = (await tester.runAsync(
      () => _measurePick(host.pasteImageAttachment),
    ))!;
    expect(
      sample.maxGap,
      lessThanOrEqualTo(_gapLimit),
      reason: 'clipboard image validation must not delay UI timer ticks',
    );
    expect(sample.outcome, AttachmentPickOutcome.added);
    expect(_names(host), ['big.jpg']);
  }, tags: ['timing']);

  testWidgets('the file picker keeps a large JPEG with its image MIME type', (
    tester,
  ) async {
    AttachmentFeedbackFiles.install().next = jpegUpload;
    final host = await _mountPicker(tester, images, clipboard);
    expect(
      await _pick(tester, host.pickFileAttachments),
      AttachmentPickOutcome.added,
    );
    expect(_names(host), ['big.jpg']);
    expect(host.pendingUploads.single.mimeType, 'image/jpeg');
  });

  final oversized = {
    'PNG header': ImagePicked(
      bytes: oversizedAttachmentPngHeader(),
      fileName: 'huge.png',
    ),
    // A complete image makes sure that rejecting the header-only PNG isn't
    // merely a side effect of the missing pixel data.
    'complete JPEG': ImagePicked(
      bytes: largeAttachmentJpeg(side: 10000),
      fileName: 'huge.jpg',
    ),
  };
  for (final entry in oversized.entries) {
    testWidgets('a ${entry.key} declaring too many pixels is not queued', (
      tester,
    ) async {
      images.next = [entry.value];
      final host = await _mountPicker(tester, images, clipboard);
      expect(
        await _pick(tester, host.pickImageAttachments),
        AttachmentPickOutcome.invalidImage,
      );
      expect(host.pendingUploads, isEmpty);
    });
  }

  for (final seedQueue in [false, true]) {
    final queue = seedQueue ? 'an existing photo' : 'an empty queue';
    testWidgets('pasting unrecognized PNG bytes explains rejection and keeps '
        '$queue unchanged', (tester) async {
      clipboard.next = feedbackPhoto('unrecognized.png', bytes: Uint8List(64));
      final host = await _mountPicker(tester, images, clipboard);
      if (seedQueue) {
        images.next = [small];
        expect(
          await _pick(tester, host.pickImageAttachments),
          AttachmentPickOutcome.added,
        );
      }
      expect(_names(host), seedQueue ? ['small.png'] : isEmpty);
      expect(
        await _pick(tester, host.pasteImageAttachment),
        AttachmentPickOutcome.invalidImage,
      );
      await tester.pumpAndSettle();
      expect(_invalidImageMessage, findsOneWidget);
      expect(_names(host), seedQueue ? ['small.png'] : isEmpty);
    });
  }

  group('images missing pixel data', () {
    final truncatedJpeg = ImagePicked(
      bytes: attachmentJpegWithoutScan(),
      fileName: 'truncated.jpg',
    );
    final corrupt = {
      'PNG cut after IHDR': feedbackPhoto(
        'truncated.png',
        bytes: truncatedAttachmentPng(),
      ),
      'PNG with IEND but no IDAT': feedbackPhoto(
        'missing-pixels.png',
        bytes: attachmentPngWithoutPixels(),
      ),
      'JPEG cut after SOS': RoomPendingUpload(
        bytes: truncatedJpeg.bytes,
        fileName: truncatedJpeg.fileName,
        mimeType: 'image/jpeg',
      ),
    };
    for (final MapEntry(key: format, value: upload) in corrupt.entries) {
      testWidgets('photo picker rejects $format and explains why', (
        tester,
      ) async {
        images.next = [
          ImagePicked(bytes: upload.bytes!, fileName: upload.fileName),
        ];
        final host = await _mountPicker(tester, images, clipboard);
        final outcome = await _pick(tester, host.pickImageAttachments);
        await tester.pumpAndSettle();
        expect(outcome, AttachmentPickOutcome.invalidImage);
        expect(host.pendingUploads, isEmpty);
        expect(_invalidImageMessage, findsOneWidget);
      });

      testWidgets(
        'pasting $format explains rejection and keeps the queued photo',
        (
          tester,
        ) async {
          images.next = [small];
          clipboard.next = upload;
          final host = await _mountPicker(tester, images, clipboard);
          expect(
            await _pick(tester, host.pickImageAttachments),
            AttachmentPickOutcome.added,
          );
          expect(_names(host), ['small.png']);

          final outcome = await _pick(tester, host.pasteImageAttachment);
          await tester.pumpAndSettle();
          expect(outcome, AttachmentPickOutcome.invalidImage);
          expect(_invalidImageMessage, findsOneWidget);
          expect(_names(host), ['small.png']);
        },
      );

      testWidgets('file picker rejects $format without queuing it', (
        tester,
      ) async {
        AttachmentFeedbackFiles.install().next = upload;
        final host = await _mountPicker(tester, images, clipboard);
        expect(
          await _pick(tester, host.pickFileAttachments),
          AttachmentPickOutcome.invalidImage,
        );
        expect(host.pendingUploads, isEmpty);
      });
    }

    testWidgets('a valid photo stays queued when the next photo is truncated', (
      tester,
    ) async {
      images.next = [small, truncatedJpeg];
      final host = await _mountPicker(tester, images, clipboard);
      await _pick(tester, host.pickImageAttachments);
      expect(_names(host), ['small.png']);
    });
  });

  testWidgets('a small PNG can still be picked', (tester) async {
    images.next = [small];
    final host = await _mountPicker(tester, images, clipboard);
    expect(
      await _pick(tester, host.pickImageAttachments),
      AttachmentPickOutcome.added,
    );
    expect(_names(host), ['small.png']);
  });

  testWidgets('photos are queued in selection order even when sizes differ', (
    tester,
  ) async {
    images.next = [big, small];
    final host = await _mountPicker(tester, images, clipboard);
    expect(
      await _pick(tester, host.pickImageAttachments),
      AttachmentPickOutcome.added,
    );
    expect(_names(host), ['big.jpg', 'small.png']);
  });

  testWidgets('validation that outlives the picker host cannot queue a photo', (
    tester,
  ) async {
    final deferred = _DeferredImages();
    final host = await _mountPicker(tester, deferred, clipboard);
    final result = await tester.runAsync(() async {
      final pick = host.pickImageAttachments();
      deferred.selection.complete([big]);
      // Deliver the picker result and enter the validator before closing.
      // An immediate header check may already have accepted the photo; an
      // in-flight asynchronous check must not commit after the close.
      await Future<void>.delayed(Duration.zero);
      final addedBeforeClose = host.pendingUploads.isNotEmpty;
      await tester.pumpWidget(const SizedBox.shrink());
      return (
        addedBeforeClose: addedBeforeClose,
        outcome: await pick.timeout(_pickDeadline),
      );
    });
    expect(host.mounted, isFalse);
    expect(result, isNotNull);
    if (result!.addedBeforeClose) {
      expect(result.outcome, AttachmentPickOutcome.added);
      expect(_names(host), ['big.jpg']);
    } else {
      expect(result.outcome, AttachmentPickOutcome.noSelection);
      expect(host.pendingUploads, isEmpty);
    }
    expect(tester.takeException(), isNull);
  });
}
