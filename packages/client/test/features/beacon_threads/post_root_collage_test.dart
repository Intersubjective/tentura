import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../../support/phone_surface.dart';
import 'support/post_collage_fixture.dart';
import 'support/room_body_harness.dart';

Finder get _root => find.byType(PostRootPinCard);
Finder get _collage => photoCollageIn(_root);

void _expectLargeAndStackedTiles(WidgetTester tester, Finder collage) {
  final frame = tester.getRect(collage);
  final tiles = photoCollageTiles(collage);
  expect(tiles, findsNWidgets(3));
  final large = tester.getRect(tiles.at(0));
  final upper = tester.getRect(tiles.at(1));
  final lower = tester.getRect(tiles.at(2));
  expect(large.width, closeTo(frame.width * 2 / 3, 2));
  expect(large.height, closeTo(frame.height, 1));
  expect(large.left, closeTo(frame.left, 1));
  expect(upper.left - large.right, closeTo(TenturaSpacing.photoGap, 1));
  expect(upper.right, closeTo(frame.right, 1));
  expect(upper.top, closeTo(frame.top, 1));
  expect(lower.left, closeTo(upper.left, 1));
  expect(lower.right, closeTo(upper.right, 1));
  expect(lower.top - upper.bottom, closeTo(TenturaSpacing.photoGap, 1));
  expect(lower.bottom, closeTo(frame.bottom, 1));
}

Future<void> _pumpPhotoPostRoom(
  WidgetTester tester, {
  required Size size,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  final root = collagePostMessage(5);
  final reply = root.copyWith(
    id: 'Mphoto-reply',
    createdAt: root.createdAt.add(const Duration(minutes: 1)),
    replyToMessageId: root.id,
    body: locale.languageCode == 'ru' ? 'А вот мои фото' : 'Here are mine',
    attachments: collageAttachments(2),
  );
  await pumpBeaconRoomBody(
    tester,
    roomState: roomBodyState(
      beaconId: root.beaconId,
      messages: [root, reply],
    ).copyWith(firstLoadDone: true, participantsLoaded: true),
    capabilities: const RoomCapabilities.post(),
    postRoot: collagePostPin,
    beaconAuthorId: collagePostAuthor.id,
    beaconAuthor: collagePostAuthor,
    postNow: () => collagePostDate,
    width: size.width,
    height: size.height,
    locale: locale,
    brightness: brightness,
    textScaler: textScaler,
  );
  await pumpUntilViewportDone(tester);
  await tester.pumpAndSettle();
}

void main() {
  for (final count in [1, 2, 3, 5]) {
    testWidgets(
      'a Post with $count ${count == 1 ? 'photo' : 'photos'} lays out its visible previews',
      (
        tester,
      ) async {
        await pumpPostCollageRoot(tester, count);
        expect(_collage, findsOneWidget);
        final tiles = photoCollageTiles(_collage);
        switch (count) {
          case 1:
            expect(tiles, findsOneWidget);
            final size = tester.getSize(tiles);
            expect(size.height, closeTo(size.width * 9 / 16, 1));
          case 2:
            expect(tiles, findsNWidgets(2));
            final first = tester.getRect(tiles.first);
            final second = tester.getRect(tiles.last);
            expect(first.width, closeTo(first.height, 1));
            expect(second.width, closeTo(second.height, 1));
            expect(first.top, closeTo(second.top, 1));
            expect(
              second.left - first.right,
              closeTo(TenturaSpacing.photoGap, 1),
            );
          case 3:
            _expectLargeAndStackedTiles(tester, _collage);
          case 5:
            _expectLargeAndStackedTiles(tester, _collage);
            final more = find.descendant(
              of: _collage,
              matching: find.text('+2'),
            );
            expect(more, findsOneWidget);
            expect(
              tester.getRect(tiles.last).contains(tester.getCenter(more)),
              isTrue,
            );
        }
        if (count < 5) {
          expect(
            find.descendant(of: _collage, matching: find.text('+2')),
            findsNothing,
          );
        }
      },
    );
  }

  testWidgets('at 375×667 with larger type the Post and reply fit in Russian', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await _pumpPhotoPostRoom(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        textScaler: const TextScaler.linear(1.3),
      );
      expect(tester.takeException(), isNull);
      expect(photoCollageTiles(_collage), findsNWidgets(3));
      final announcement = find.bySemanticsLabel('Ещё 2 фото');
      expect(announcement, findsOneWidget);
      expect(tester.getSemantics(announcement).label, 'Ещё 2 фото');

      // The viewport can lay out the first reply below the fold. Z3 checks
      // its layout at this width, not that it fits above the fold.
      final reply = find.byType(RoomMessageTile, skipOffstage: false);
      final photos = find.descendant(
        of: reply,
        matching: find.byType(TenturaPhoto, skipOffstage: false),
        skipOffstage: false,
      );
      expect(photos, findsNWidgets(2));
      for (final photo in [photos.first, photos.last]) {
        final tile = tester.getSize(photo);
        expect(tile.width, greaterThan(0));
        expect(tile.width, closeTo(tile.height, 1));
      }
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  for (final size in [const Size(390, 844), const Size(1440, 900)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'Post and reply collages fit the content column at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name} mode',
        (
          tester,
        ) async {
          await _pumpPhotoPostRoom(tester, size: size, brightness: brightness);
          expect(tester.takeException(), isNull);
          final reply = photoCollageIn(find.byType(RoomMessageTile));
          expect(find.byType(RoomMessageTile), findsOneWidget);
          expect(_collage, findsOneWidget);
          expect(reply, findsOneWidget);
          expect(photoCollageTiles(_collage), findsNWidgets(3));
          expect(photoCollageTiles(reply), findsNWidgets(2));
          expect(Theme.of(tester.element(_root)).brightness, brightness);
          for (final collage in [_collage, reply]) {
            // The Post and the messages each stand in a column of their own.
            final chatColumn = find
                .ancestor(
                  of: collage,
                  matching: find.byType(TenturaChatColumn),
                )
                .first;
            final column = tester.widget<TenturaChatColumn>(chatColumn);
            final content = tester.getRect(find.byWidget(column.child));
            final rect = tester.getRect(collage);
            expect(rect.left, greaterThanOrEqualTo(content.left - 1));
            expect(rect.right, lessThanOrEqualTo(content.right + 1));
          }
        },
      );
    }
  }

  testWidgets('the overflow tile announces and opens the first hidden photo', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpPostCollageRoot(tester, 5);
      final more = find.text('+2');
      final announcement = find.bySemanticsLabel('2 more photos');
      expect(more, findsOneWidget);
      expect(announcement, findsOneWidget);
      expect(tester.getSemantics(announcement).label, '2 more photos');
      expect(
        tester.getRect(announcement).contains(tester.getCenter(more)),
        isTrue,
      );

      await tester.tapAt(tester.getCenter(more));
      await tester.pumpAndSettle();
      final viewer = find.byType(TenturaFullscreenImageViewer);
      expect(
        tester.widget<TenturaFullscreenImageViewer>(viewer).initialIndex,
        3,
      );
      expect(find.text('4 / 5'), findsOneWidget);
    } finally {
      semantics.dispose();
    }
  });

  for (final index in [0, 1, 2]) {
    testWidgets('Post preview ${index + 1} opens its own full-screen photo', (
      tester,
    ) async {
      await pumpPostCollageRoot(tester, 3);
      final tiles = photoCollageTiles(_collage);
      expect(tiles, findsNWidgets(3));
      await tester.tapAt(tester.getCenter(tiles.at(index)));
      await tester.pumpAndSettle();
      final viewer = find.byType(TenturaFullscreenImageViewer);
      expect(
        tester.widget<TenturaFullscreenImageViewer>(viewer).initialIndex,
        index,
      );
      expect(find.text('${index + 1} / 3'), findsOneWidget);
    });
  }
}
