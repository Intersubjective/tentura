import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/widget/beacon_gallery_viewer.dart';

import '../../support/phone_surface.dart';
import 'posts_tab_wire_test_support.dart';

const _id = 'Bpostphotos01';
const _body = 'Фотографии с прогулки';
const _urls = [
  'https://example.test/cover.jpg',
  'https://example.test/b.jpg',
  'https://example.test/a.jpg',
];
const _mobile = Size(390, 844);

Map<String, dynamic> _row(int count, {String id = _id, String body = _body}) {
  final urls = _urls.take(count).toList();
  return myPostsWireRow(
      id: id,
      excerpt: body,
      lastActivityAt: DateTime.now().toUtc().subtract(
        Duration(minutes: id == _id ? 1 : 2),
      ),
    )
    ..['rootImageUrl'] = urls.firstOrNull
    ..['rootImageUrls'] = urls
    ..['rootImageCount'] = count;
}

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder get _card => postRowWith(_body);
Finder get _collage => _in(_card, find.byType(TenturaPhotoCollage));
Finder get _photos => _in(_collage, find.byType(TenturaPhoto));

// The overflow tile may have an image behind its scrim. Only count the
// unobscured previews, just as in the design-system collage tests.
List<Finder> _previews(WidgetTester tester, Finder more) {
  final center = tester.getCenter(more);
  return [
    for (var i = 0; i < _photos.evaluate().length; i++)
      if (!tester.getRect(_photos.at(i)).contains(center)) _photos.at(i),
  ];
}

void _expectPhotos(WidgetTester tester, Iterable<Finder> tiles, int count) {
  // A repeated cover is not a preview of the other photos.
  final urls = tiles.map((tile) {
    final provider = tester.widget<TenturaPhoto>(tile).image;
    final source = provider is ResizeImage ? provider.imageProvider : provider;
    return (source as NetworkImage).url;
  });
  expect(urls, orderedEquals(_urls.take(count)));
}

void main() {
  group('PostsTabView displays media according to the photo count', () {
    testWidgets(
      'a text-only card beside a collage has no tile and opens once',
      (tester) async {
        const other = 'Another walk';
        await withPostsTab(
          tester,
          size: _mobile,
          wire: PostsTabWire([
            _row(0),
            _row(2, id: 'Bpostphotos02', body: other),
          ]),
          body: (h) async {
            expect(_card, findsOneWidget);
            expect(_in(_card, find.byType(TenturaPhoto)), findsNothing);
            expect(_collage, findsNothing);
            await tester.tap(find.text(_body));
            await settlePostsTab(tester);
            expect(h.openedChats, [_id]);
            expect(
              _in(postRowWith(other), find.byType(TenturaPhotoCollage)),
              findsOneWidget,
            );
          },
        );
      },
    );

    testWidgets('a single photo stays 16:9 beside a multi-photo card', (
      tester,
    ) async {
      const other = 'Another walk';
      await withPostsTab(
        tester,
        size: _mobile,
        wire: PostsTabWire([
          _row(1),
          _row(2, id: 'Bpostphotos02', body: other),
        ]),
        body: (_) async {
          final photo = _in(_card, find.byType(TenturaPhoto));
          expect(photo, findsOneWidget);
          expect(tester.getSize(photo).aspectRatio, closeTo(16 / 9, 0.01));
          expect(_collage, findsNothing);
          expect(
            _in(postRowWith(other), find.byType(TenturaPhotoCollage)),
            findsOneWidget,
          );
        },
      );
    });

    for (final count in [2, 3]) {
      testWidgets(
        '$count photos all fit in one collage without overflow text',
        (tester) async {
          await withPostsTab(
            tester,
            size: _mobile,
            wire: PostsTabWire([_row(count)]),
            body: (_) async {
              expect(_card, findsOneWidget);
              expect(_collage, findsOneWidget);
              expect(_photos, findsNWidgets(count));
              _expectPhotos(tester, List.generate(count, _photos.at), count);
              expect(_in(_collage, find.textContaining('+')), findsNothing);
            },
          );
        },
      );
    }

    for (final (count, text, label) in [
      (4, '+1', '1 more photo'),
      (5, '+2', '2 more photos'),
    ]) {
      testWidgets(
        'myPosts with $count photos shows three previews and announces "$label"',
        (tester) async {
          await withPostsTab(
            tester,
            size: _mobile,
            locale: const Locale('en'),
            wire: PostsTabWire([_row(count)]),
            body: (h) async {
              expect(h.cubit.state.visiblePosts.single.id, _id);
              expect(_collage, findsOneWidget);
              final more = _in(_collage, find.text(text));
              expect(more, findsOneWidget);
              _expectPhotos(tester, _previews(tester, more), 3);
              expect(
                _in(_collage, find.bySemanticsLabel(label)),
                findsOneWidget,
              );
            },
          );
        },
      );
    }

    for (final (index, tile) in [
      'first photo',
      'second photo',
      'third photo',
      '+1',
    ].indexed) {
      testWidgets(
        'tapping the $tile tile opens the post once, not the gallery',
        (tester) async {
          await withPostsTab(
            tester,
            size: _mobile,
            wire: PostsTabWire([_row(4)]),
            body: (h) async {
              expect(_collage, findsOneWidget);
              final more = _in(_collage, find.text('+1'));
              expect(more, findsOneWidget);
              final tiles = [..._previews(tester, more), more];
              expect(tiles, hasLength(4));
              // The ink target sits over the image or label, not inside it.
              await tester.tapAt(tester.getCenter(tiles[index]));
              await settlePostsTab(tester);
              expect(h.openedChats, [_id]);
              expect(h.router.pushed, hasLength(1));
              expect(find.byType(BeaconGalleryViewer), findsNothing);
            },
          );
        },
      );
    }

    for (final size in [kPhoneSurface, _mobile, const Size(1440, 900)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'Russian collage fits at $size in $brightness at 1.3× and announces the extra photo',
          (tester) async {
            await withPostsTab(
              tester,
              size: size,
              locale: const Locale('ru'),
              textScale: 1.3,
              brightness: brightness,
              wire: PostsTabWire([_row(4)]),
              body: (_) async {
                expect(tester.takeException(), isNull);
                expect(_collage, findsOneWidget);
                final more = _in(_collage, find.text('+1'));
                expect(more, findsOneWidget);
                await tester.ensureVisible(more);
                await tester.pump();
                expect(
                  _in(_collage, find.bySemanticsLabel('Ещё 1 фото')),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
              },
            );
          },
        );
      }
    }
  });
}
