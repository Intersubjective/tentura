import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon_threads/ui/widget/fact_attachment_preview_strip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/attachment_photo_fixture.dart';
import '../../support/phone_surface.dart';

const _author = 'Uphoto000001';
const _id = 'Iphoto000001';
const _hash = 'LEHV6nWB2yk8pyo0adR*.7kCMdnj';
final _url = serverImageUrl(authorId: _author, imageId: _id);
final _localPhoto = testAttachmentPhoto();
const _mime = 'image/png';
final _strip = find.byType(FactAttachmentPreviewStrip);

FactAttachmentPreviewStrip _preview({
  bool enabled = true,
  bool includeLocal = true,
  String blurHash = '',
  Uint8List? bytes,
  ValueChanged<int>? onRemoveExisting,
  ValueChanged<int>? onRemovePending,
}) => FactAttachmentPreviewStrip(
  existing: [
    RoomMessageAttachment(
      id: 'existing',
      kind: BeaconRoomMessageAttachmentKind.image,
      position: 0,
      mime: _mime,
      sizeBytes: 100,
      imageId: _id,
      imageAuthorId: _author,
      blurHash: blurHash,
      width: 120,
      height: 80,
    ),
  ],
  pending: [
    if (includeLocal)
      (
        bytes: bytes ?? _localPhoto.bytes,
        fileName: 'picked.png',
        mimeType: _mime,
      ),
  ],
  enabled: enabled,
  onRemoveExisting: onRemoveExisting ?? (_) {},
  onRemovePending: onRemovePending ?? (_) {},
);

Future<void> _pump(WidgetTester tester, Widget content) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    locale: const Locale('ru'),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: Align(alignment: Alignment.topLeft, child: content),
    ),
  ),
);

Finder _inside(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);
Finder _photoImage(ImageProvider provider) => _inside(
  _strip,
  find.byWidgetPredicate((w) => w is Image && w.image == provider),
);
Finder _removeControls(WidgetTester tester) => find.byTooltip(
  MaterialLocalizations.of(tester.element(_strip)).deleteButtonTooltip,
);
Size _thumbnailSize(WidgetTester tester) =>
    Size.square(tester.element(_strip).tt.avatarSize * 2);

// Keep the real remote provider in the tree. Resolve its cached stream only
// when the test releases the decoded frame, without a network or wall clock.
Completer<ImageInfo> _deferRemotePhoto() {
  final loading = Completer<ImageInfo>();
  final provider = serverImageProvider(_url);
  final cache = PaintingBinding.instance.imageCache
    ..evict(provider)
    ..putIfAbsent(provider, () => OneFrameImageStreamCompleter(loading.future));
  addTearDown(() => cache.evict(provider));
  return loading;
}

double _paintOpacity(WidgetTester tester, Finder image) {
  var opacity = 1.0;
  for (
    RenderObject? node = tester.renderObject(image);
    node != null;
    node = node.parent
  ) {
    if (node is RenderOpacity) opacity *= node.opacity;
    if (node is RenderAnimatedOpacity) opacity *= node.opacity.value;
  }
  return opacity;
}

void main() {
  testWidgets(
    'existing photo precedes the picked photo in shared framed previews',
    (tester) async {
      await _pump(tester, _preview());
      final previews = _inside(_strip, find.byType(PendingAttachmentPreview));
      expect(previews, findsNWidgets(2));
      for (final (index, provider) in <(int, ImageProvider)>[
        (0, serverImageProvider(_url)),
        (1, _localPhoto),
      ]) {
        final frame = _inside(previews.at(index), find.byType(TenturaPhoto));
        expect(frame, findsOneWidget);
        expect(_inside(frame, _photoImage(provider)), findsOneWidget);
        expect(tester.getSize(frame), _thumbnailSize(tester));
      }
      expect(
        tester.getTopLeft(previews.first).dx,
        lessThan(tester.getTopLeft(previews.last).dx),
      );
    },
  );

  testWidgets(
    'each photo removes only its own list entry and neither can be removed when disabled',
    (tester) async {
      final calls = <(String, int)>[];
      Future<void> pump({required bool enabled}) => _pump(
        tester,
        _preview(
          enabled: enabled,
          onRemoveExisting: (index) => calls.add(('existing', index)),
          onRemovePending: (index) => calls.add(('pending', index)),
        ),
      );
      await pump(enabled: true);
      final remove = _inside(_strip, _removeControls(tester));
      expect(remove, findsNWidgets(2));
      await tester.tap(remove.first);
      expect(calls, [('existing', 0)]);
      await tester.tap(remove.last);
      expect(calls, [('existing', 0), ('pending', 0)]);

      await pump(enabled: false);
      expect(_photoImage(serverImageProvider(_url)), findsOneWidget);
      expect(_photoImage(_localPhoto), findsOneWidget);
      expect(remove, findsNothing);
      expect(calls, [('existing', 0), ('pending', 0)]);
      expect(
        _inside(_strip, find.byType(PendingAttachmentPreview)),
        findsNWidgets(2),
        reason:
            'disabled photos retain the shared previews, not their remove controls',
      );
    },
  );

  testWidgets(
    'every photo remove target has the same size and is at least 36 by 36',
    (tester) async {
      await usePhoneSurface(tester);
      await _pump(
        tester,
        Column(
          children: [
            PendingAttachmentPreview(
              upload: RoomPendingUpload(
                bytes: _localPhoto.bytes,
                fileName: 'picked.png',
                mimeType: _mime,
              ),
              onRemove: () {},
            ),
            PendingAttachmentPreview(
              upload: RoomPendingUpload.saved(
                attachmentId: 'saved',
                fileName: 'saved.png',
                mimeType: _mime,
                imageUrl: _url,
              ),
              onRemove: () {},
            ),
            _preview(),
          ],
        ),
      );
      final remove = _removeControls(tester);
      expect(remove.hitTestable(), findsNWidgets(4));
      final sizes = [for (var i = 0; i < 4; i++) tester.getSize(remove.at(i))];
      expect(
        sizes.toSet(),
        hasLength(1),
        reason: 'picked, saved, existing fact, pending fact: $sizes',
      );
      for (final size in sizes) {
        expect(size.width, greaterThanOrEqualTo(36));
        expect(size.height, greaterThanOrEqualTo(36));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the unresolved remote photo shows its BlurHash at the final framed size',
    (tester) async {
      await tester.runAsync(BlurHash.loadShader);
      _deferRemotePhoto();
      await _pump(tester, _preview(includeLocal: false, blurHash: _hash));
      final blur = _inside(_strip, find.byType(BlurHash));
      expect(blur, findsOneWidget);
      expect(tester.widget<BlurHash>(blur).hash, _hash);
      final frame = _inside(_strip, find.byType(TenturaPhoto));
      expect(
        frame,
        findsOneWidget,
        reason: 'the shared frame is reserved before the image resolves',
      );
      expect(_inside(frame, blur), findsOneWidget);
      expect(tester.getSize(blur), _thumbnailSize(tester));
      expect(tester.getSize(frame), _thumbnailSize(tester));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the remote photo fades in after decode without changing thumbnail size',
    (tester) async {
      final loading = _deferRemotePhoto();
      await _pump(tester, _preview(includeLocal: false));
      final photo = _photoImage(serverImageProvider(_url));
      final before = tester.getSize(_strip);
      final initialOpacity = _paintOpacity(tester, photo);
      final decoded = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(_localPhoto.bytes);
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      });
      loading.complete(ImageInfo(image: decoded!));
      await tester.pump();
      final opacityAtDecode = _paintOpacity(tester, photo);
      await tester.pumpAndSettle();
      expect(
        tester.widget<RawImage>(_inside(photo, find.byType(RawImage))).image,
        isNotNull,
      );
      expect(tester.getSize(_strip), before);
      expect(
        initialOpacity,
        0,
        reason: 'the unresolved photo starts transparent',
      );
      expect(
        opacityAtDecode,
        lessThan(1),
        reason:
            'the decoded photo does not appear at full opacity in one frame',
      );
      expect(_paintOpacity(tester, photo), 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed remote and corrupt picked images keep framed broken-image tiles',
    (tester) async {
      final loading = _deferRemotePhoto();
      await _pump(tester, _preview(bytes: Uint8List.fromList([1, 2, 3])));
      final before = tester.getSize(_strip);
      loading.completeError(StateError('remote load failed'));
      final broken = _inside(_strip, find.byIcon(Icons.broken_image_outlined));
      // The local codec completes on the engine thread, outside fake time.
      for (var i = 0; i < 20 && broken.evaluate().length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      expect(broken, findsNWidgets(2));
      expect(tester.getSize(_strip), before);
      final frames = _inside(_strip, find.byType(TenturaPhoto));
      expect(
        frames,
        findsNWidgets(2),
        reason: 'both error tiles keep their photo frame',
      );
      for (var i = 0; i < 2; i++) {
        expect(_inside(frames.at(i), broken), findsOneWidget);
        expect(tester.getSize(frames.at(i)), _thumbnailSize(tester));
      }
    },
  );
}
