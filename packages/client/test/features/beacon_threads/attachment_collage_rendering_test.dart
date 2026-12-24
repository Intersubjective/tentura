import 'dart:async';

import 'package:blurhash_shader/blurhash_shader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_pinned_fact_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/post_collage_fixture.dart';
import 'support/room_hint_wire_harness.dart';

Future<void> _pumpAttachmentWidget(
  WidgetTester tester,
  WidgetBuilder build,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(width: 360, child: Builder(builder: build)),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(BlurHash.loadShader);

  for (final (label, surface, mount) in [
    ('Post root', PostRootPinCard, pumpCollageRootWithAttachments),
    ('reply', RoomMessageTile, pumpCollageReply),
    ('pinned fact', BeaconPinnedFactCard, pumpCollagePinnedFact),
  ]) {
    testWidgets(
      'a $label collage paints a loading preview and an error fallback',
      (tester) async {
        final pending = <Uri, Completer<http.Response>>{};
        final server = RoomHintWireServer()
          ..imageDownload = (uri) =>
              (pending[uri] ??= Completer<http.Response>()).future;
        final wire = (await tester.runAsync(
          () => RoomHintWire.start(server).timeout(const Duration(seconds: 5)),
        ))!;
        addTearDown(() => tester.runAsync(wire.close));
        GetIt.I.registerSingleton<RemoteApiService>(wire.remote);
        addTearDown(() async {
          for (final held in pending.values.where(
            (download) => !download.isCompleted,
          )) {
            held.complete(http.Response('Test finished', 404));
          }
          await GetIt.I.unregister<RemoteApiService>();
          PaintingBinding.instance.imageCache.clear();
        });
        final images = collageAttachments(2);
        final (loading, failing) = (
          images.first.copyWith(blurHash: collageBlurHash),
          images.last,
        );
        await http.runWithClient(
          () => mount(tester, [loading, failing]),
          () => MockClient(server.serve),
        );
        expect(tester.takeException(), isNull);
        expect(
          pending,
          isNotEmpty,
          reason: 'the first preview requested its upload',
        );
        final collage = photoCollageIn(find.byType(surface));
        expect(collage, findsOneWidget);
        final tiles = photoCollageTiles(collage);
        expect(tiles, findsNWidgets(2));
        // The authorized downloads may start in a real async zone.
        for (var frame = 0; frame < 20 && pending.length < 2; frame++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(pending, hasLength(2));
        final placeholder = find.descendant(
          of: tiles.first,
          matching: find.byType(BlurHash),
        );
        expect(placeholder, findsOneWidget);
        expect(tester.widget<BlurHash>(placeholder).hash, collageBlurHash);
        final error = find.descendant(
          of: tiles.last,
          matching: find.byIcon(Icons.broken_image_outlined),
        );
        expect(error, findsNothing);
        final failedUrl = Uri.parse(roomAttachmentImageUrl(failing));
        final failedDownload = pending.entries.singleWhere(
          (entry) => entry.key.path == failedUrl.path,
        );
        failedDownload.value.complete(http.Response('Not found', 404));
        for (var frame = 0; frame < 20 && error.evaluate().isEmpty; frame++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(error, findsOneWidget);
        expect(
          placeholder,
          findsOneWidget,
          reason: 'The other tile is still loading',
        );
        // Drain the held request before Flutter checks for outstanding timers.
        for (final held in pending.values.where(
          (download) => !download.isCompleted,
        )) {
          held.complete(http.Response('Not found', 404));
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (label, surface) in [
    ('root card', PostRootPinCard),
    ('pinned attachments', RoomPinnedStyleAttachments),
    ('inline album', RoomMessageInlineImageAlbum),
  ]) {
    for (final count in [1, 2]) {
      testWidgets('$label adds no clip around its $count-photo collage', (
        tester,
      ) async {
        final attachments = collageAttachments(count);
        if (surface == PostRootPinCard) {
          await pumpCollageRootWithAttachments(tester, attachments);
        } else {
          await _pumpAttachmentWidget(
            tester,
            (context) => surface == RoomPinnedStyleAttachments
                ? RoomPinnedStyleAttachments(
                    attachments: attachments,
                    l10n: L10n.of(context)!,
                  )
                : RoomMessageInlineImageAlbum(attachments: attachments),
          );
        }
        final adapter = find.byType(surface);
        final collage = photoCollageIn(adapter);
        final images = find.descendant(
          of: adapter,
          matching: find.byType(Image),
        );
        expect(images, findsWidgets);
        final clips = find.descendant(
          of: adapter,
          matching: find.byType(ClipRRect),
        );
        final imageClips = find.ancestor(of: images, matching: clips);
        final collageClips = find
            .descendant(of: collage, matching: clips)
            .evaluate()
            .toSet();
        expect(
          imageClips.evaluate().where((clip) => !collageClips.contains(clip)),
          isEmpty,
        );
        expect(photoCollageTiles(collage), findsNWidgets(count));
      });
    }
  }
}
