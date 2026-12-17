import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// Use the real ImageRepository for the Photos menu flow.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/image_picked.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/room_send_outbox.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../features/beacon_create/fake_beacon_ports.dart' show kTinyPng;
import '../../features/beacon_threads/support/room_body_harness.dart';
import '../../support/attachment_feedback_fixtures.dart';
import '../../support/large_attachment_image_fixtures.dart';
import '../../support/phone_surface.dart';

const _validationDeadline = Duration(seconds: 5);
final _copy = lookupL10n(const Locale('ru'));
final _field = find.byType(TextField);
final _send = find.byKey(TestIds.key(TestIds.roomMessageSend));
final _previews = find.byType(PendingAttachmentPreview);
final _invalid = find.text(
  _copy.beaconRoomAttachmentInvalidImage,
  findRichText: true,
);
final _capacity = find.text(
  _copy.beaconRoomAttachmentsTooMany(kMaxRoomMessageAttachments),
  findRichText: true,
);

final _smallPng = ImagePicked(
  bytes: Uint8List.fromList(kTinyPng),
  fileName: 'a.png',
);
// Large enough to use async validation, but cheap to decode repeatedly.
final _jpeg = largeAttachmentJpeg(side: 512);
final _bigJpeg = ImagePicked(bytes: _jpeg, fileName: 'big.jpg');

typedef _Composer = PendingAttachmentsMixin<BeaconRoomComposer>;
typedef _Send = Map<String, Object>;

class _Gallery extends ImagePickerPlatform {
  List<XFile> selection = [];
  int requests = 0;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) {
    requests++;
    return Future.value(selection);
  }
}

class _Room {
  _Room({this.accepted = true});

  final bool accepted;
  final images = AttachmentFeedbackImages();
  final clipboard = AttachmentFeedbackClipboard(supported: true);
  final sends = <_Send>[];
  final outboxSubmissions = <_Send>[];

  _Send _snapshot(String body, List<RoomPendingUpload> uploads) => {
    'body': body,
    'files': [for (final upload in uploads) upload.fileName],
  };

  Future<_Composer> mount(
    WidgetTester tester, {
    bool outbox = false,
    ImageRepository? imageRepository,
  }) async {
    await usePhoneSurface(tester);
    const profile = Profile(id: 'me', displayName: 'Me');
    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<ProfileCubit>.value(
            value: RoomBodyHarnessProfileCubit(profile),
          ),
          BlocProvider<PresenceCubit>.value(
            value: RoomBodyHarnessPresenceCubit(),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: BasicChatBody(
                messages: const [],
                myProfile: profile,
                participants: const [],
                isLoading: false,
                enableComposerAttachments: true,
                enableParticipantMentions: false,
                imageRepository: imageRepository ?? images,
                clipboardImageRepository: clipboard,
                onToggleReaction: (_, _) async {},
                onSend: (body, uploads) async {
                  sends.add(_snapshot(body, uploads));
                  return accepted;
                },
                composerSends: outbox
                    ? (
                        view: const RoomOutboxView(
                          uploading: false,
                          cancelKey: null,
                          failures: [],
                          restore: null,
                          refusedReadOnly: false,
                        ),
                        submit: (body, uploads, _) async {
                          outboxSubmissions.add(_snapshot(body, uploads));
                          return true;
                        },
                        retry: (_) {},
                        cancel: (_) {},
                        restored: (_) {},
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<_Composer>(find.byType(BeaconRoomComposer));
  }
}

Future<void> _type(WidgetTester tester, String body) async {
  await tester.showKeyboard(_field);
  // Avoid enterText()'s idle wait so a decoder cannot finish between the
  // simulated keystrokes and Send just because the test yielded to real I/O.
  tester.testTextInput.enterText(body);
  await tester.pump();
}

Future<void> _tapSend(WidgetTester tester) async {
  expect(tester.widget<IconButton>(_send).onPressed, isNotNull);
  await tester.tap(_send);
  await tester.pump();
}

String _draftText(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

Iterable<String> _pendingNames(_Composer composer) =>
    composer.pendingUploads.map((upload) => upload.fileName);

Future<void> _sendWhileValidating(
  WidgetTester tester,
  Future<AttachmentPickOutcome> Function() select, {
  int previewsBeforeSend = 0,
}) async {
  // Use the composer's public attachment action so the test can await the
  // actual operation, including when a stale selection is silently discarded.
  await tester.runAsync(() async {
    var finished = false;
    final selection = select().whenComplete(() => finished = true);
    // Deliver the picker/clipboard result without yielding to isolate events.
    await Future<void>.value();
    await _type(tester, 'hello');
    expect(finished, isFalse, reason: 'Send must overlap validation');
    expect(_previews, findsNWidgets(previewsBeforeSend));
    await _tapSend(tester);
    await selection.timeout(_validationDeadline);
  });
  await tester.pumpAndSettle();
}

_Gallery _installGallery() {
  final gallery = _Gallery();
  final previous = ImagePickerPlatform.instance;
  ImagePickerPlatform.instance = gallery;
  addTearDown(() => ImagePickerPlatform.instance = previous);
  return gallery;
}

XFile _galleryJpeg(String name) =>
    XFile.fromData(_jpeg, name: name, path: kIsWeb ? null : name);

void main() {
  testWidgets('Photos validation cannot put a photo in a later message', (
    tester,
  ) async {
    final room = _Room();
    final gallery = _installGallery()..selection = [_galleryJpeg('big.jpg')];
    final composer = await room.mount(
      tester,
      imageRepository: ImageRepository(),
    );

    // Run the same Photos action the menu dispatches, so the test can await
    // validation even if it completes silently. The gallery is the only fake
    // on the photo path; the repository reads the bytes and the composer
    // validates them as it does for a native selection.
    await _sendWhileValidating(tester, composer.pickImageAttachments);
    expect(gallery.requests, 1);
    expect(room.sends, [
      {'body': 'hello', 'files': <String>[]},
    ]);

    // Observe the completed draft before typing into the next one. Include
    // both error messages in the same comparison so a leak cannot mask one.
    final clearedDraft = {
      'text': _draftText(tester),
      'tiles': _previews.evaluate().length,
      'pendingUploads': _pendingNames(composer).toList(),
      'capacityWarning': _capacity.evaluate().isNotEmpty,
      'invalidImageWarning': _invalid.evaluate().isNotEmpty,
    };
    await _type(tester, 'next');
    await _tapSend(tester);
    expect(
      {'draft': clearedDraft, 'next': room.sends.skip(1).toList()},
      {
        'draft': {
          'text': '',
          'tiles': 0,
          'pendingUploads': <String>[],
          'capacityWarning': false,
          'invalidImageWarning': false,
        },
        'next': [
          {'body': 'next', 'files': <String>[]},
        ],
      },
    );
  });

  testWidgets(
    'Send includes the validated photo but drops the unfinished one',
    (
      tester,
    ) async {
      final room = _Room();
      final composer = await room.mount(tester);
      room.images.next = [_smallPng];
      await composer.pickImageAttachments();
      await tester.pumpAndSettle();
      expect(_pendingNames(composer), ['a.png']);

      room.images.next = [ImagePicked(bytes: _jpeg, fileName: 'b.jpg')];
      await _sendWhileValidating(
        tester,
        composer.pickImageAttachments,
        previewsBeforeSend: 1,
      );

      expect(room.sends, [
        {
          'body': 'hello',
          'files': ['a.png'],
        },
      ]);
      expect(_previews, findsNothing);
      expect(composer.pendingUploads, isEmpty);
    },
  );

  testWidgets('outbox submission receives only uploads ready at Send', (
    tester,
  ) async {
    final room = _Room();
    final composer = await room.mount(tester, outbox: true);
    room.images.next = [_bigJpeg];

    await _sendWhileValidating(tester, composer.pickImageAttachments);

    expect(room.sends, isEmpty);
    expect(room.outboxSubmissions, [
      {'body': 'hello', 'files': <String>[]},
    ]);
    expect(_previews, findsNothing);
    expect(composer.pendingUploads, isEmpty);
  });

  testWidgets(
    'a clipboard image finishing after Send does not join the draft',
    (
      tester,
    ) async {
      final room = _Room();
      final composer = await room.mount(tester);
      room.clipboard.next = RoomPendingUpload(
        bytes: _jpeg,
        fileName: 'clipboard.jpg',
        mimeType: 'image/jpeg',
      );

      await _sendWhileValidating(tester, composer.pasteImageAttachment);

      expect(room.clipboard.reads, 1);
      expect(room.sends, [
        {'body': 'hello', 'files': <String>[]},
      ]);
      expect(_previews, findsNothing);
      expect(composer.pendingUploads, isEmpty);
    },
  );

  testWidgets('a photo rejected after Send does not show an attachment error', (
    tester,
  ) async {
    final room = _Room();
    final composer = await room.mount(tester);
    // A plausible full-size header with no scan: the async decoder, not a
    // header check, discovers that there are no pixels to attach.
    final truncated = _jpeg.sublist(0, attachmentJpegWithoutScan().length);
    room.images.next = [ImagePicked(bytes: truncated, fileName: 'broken.jpg')];

    await _sendWhileValidating(tester, composer.pickImageAttachments);

    expect(room.sends, [
      {'body': 'hello', 'files': <String>[]},
    ]);
    expect(_invalid, findsNothing);
    expect(_capacity, findsNothing);
    expect(_previews, findsNothing);
  });

  testWidgets('an old photo selection does not show a capacity warning', (
    tester,
  ) async {
    final room = _Room();
    final composer = await room.mount(tester);
    final ready = [
      for (var index = 1; index < kMaxRoomMessageAttachments; index++)
        ImagePicked(bytes: _smallPng.bytes, fileName: 'ready-$index.png'),
    ];
    room.images.next = ready;
    await composer.pickImageAttachments();
    await tester.pumpAndSettle();

    // Only one slot remains when this two-photo selection arrives. The old
    // draft is sent before either selected photo can be accepted or rejected.
    room.images.next = [_bigJpeg, _smallPng];
    await _sendWhileValidating(
      tester,
      composer.pickImageAttachments,
      previewsBeforeSend: ready.length,
    );

    expect(room.sends, [
      {'body': 'hello', 'files': ready.map((photo) => photo.fileName).toList()},
    ]);
    expect(_capacity, findsNothing);
    expect(_previews, findsNothing);
  });

  testWidgets('Photos adds a validating photo when the draft is not sent', (
    tester,
  ) async {
    final room = _Room();
    final gallery = _installGallery()..selection = [_galleryJpeg('big.jpg')];
    final composer = await room.mount(
      tester,
      imageRepository: ImageRepository(),
    );

    await tester.runAsync(() async {
      var finished = false;
      final selection = composer.pickImageAttachments().whenComplete(
        () => finished = true,
      );
      // Let the gallery hand the JPEG to the validator, without yielding to
      // the worker's completion event or tapping Send.
      await tester.pump();
      expect(gallery.requests, 1);
      expect(
        finished,
        isFalse,
        reason: 'the selection must still be validating',
      );
      expect(_previews, findsNothing);
      await selection.timeout(_validationDeadline);
    });
    await tester.pumpAndSettle();

    expect(room.sends, isEmpty);
    expect(_previews, findsOneWidget);
    expect(
      tester.widget<PendingAttachmentPreview>(_previews).upload.fileName,
      'big.jpg',
    );
    await _tapSend(tester);
    expect(room.sends, [
      {
        'body': '',
        'files': ['big.jpg'],
      },
    ]);
  });

  testWidgets(
    'a failed Send keeps the caption and accepts the validating photo',
    (
      tester,
    ) async {
      final room = _Room(accepted: false);
      final composer = await room.mount(tester);
      room.images.next = [_bigJpeg];

      await _sendWhileValidating(tester, composer.pickImageAttachments);

      expect(room.sends, [
        {'body': 'hello', 'files': <String>[]},
      ]);
      expect(_draftText(tester), 'hello');
      expect(_previews, findsOneWidget);
      expect(_pendingNames(composer), ['big.jpg']);
    },
  );
}
