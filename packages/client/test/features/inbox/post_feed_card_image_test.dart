import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/data/repository/posts_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/ui/widget/post_feed_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_gallery_viewer.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import 'post_feed_card_test_support.dart';
import 'posts_tab_wire_test_support.dart' show myPostsWireRow;

void main() {
  Future<void> pumpRow(
    WidgetTester tester, {
    String? rootImageUrl,
    VoidCallback? onOpen,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: TenturaResponsiveScope(
            child: postCardList(
              PostSummary(
                id: 'P1',
                authorId: 'U1',
                authorName: 'Anna',
                rootImageUrl: rootImageUrl,
                rootExcerpt: 'Root message',
                lastActivityAt: DateTime.utc(2030),
              ),
              now: DateTime.utc(2030),
              onOpen: onOpen ?? () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Post feed card crops root artwork to 16:9 and keeps the text', (
    tester,
  ) async {
    await pumpRow(tester, rootImageUrl: 'https://example.test/root.jpg');
    final photo = find.byType(TenturaPhoto);
    expect(photo, findsOneWidget);
    final image = tester.widget<Image>(
      find.descendant(of: photo, matching: find.byType(Image)),
    );
    final provider = image.image;
    final network =
        (provider is ResizeImage ? provider.imageProvider : provider)
            as NetworkImage;
    expect(network.url, 'https://example.test/root.jpg');
    expect(image.fit, BoxFit.cover);
    expect(tester.getSize(photo).aspectRatio, closeTo(16 / 9, 0.01));
    expect(find.text('Root message'), findsOneWidget);
    // There is no separate Image+ClipRRect path parallel to TenturaPhoto.
    expect(find.byType(Image), findsOneWidget);
    // The test HTTP client rejects network images. A failed photo must not
    // throw or resurrect the old conversation placeholder.
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.forum_outlined), findsNothing);
  });

  testWidgets('Post feed card omits empty media and still opens', (
    tester,
  ) async {
    var opened = false;
    await pumpRow(tester, onOpen: () => opened = true);
    expect(find.byType(Image), findsNothing);
    expect(find.byType(TenturaPhoto), findsNothing);
    await tester.tap(find.text('Root message'));
    expect(opened, isTrue);
    expect(find.byIcon(Icons.forum_outlined), findsNothing);
  });

  group('PostFeedCard chooses media from the root photo count', () {
    const urls = [
      'https://example.test/cover.jpg',
      'https://example.test/b.jpg',
      'https://example.test/a.jpg',
    ];
    const body = 'Фотографии с прогулки';
    final now = DateTime.utc(2030);
    late Map<String, PostSummary> summaries;

    // Obtain real domain inputs once, then mount just PostFeedCard, without
    // PostsTabView, a cubit, or a router between the tile and onOpen.
    setUpAll(() async {
      final rows = [
        for (var count = 0; count <= 5; count++)
          myPostsWireRow(
              id: 'Bpostphotos0$count',
              excerpt: body,
              lastActivityAt: now,
            )
            ..['rootImageUrl'] = count == 0 ? null : urls.first
            ..['rootImageUrls'] = urls.take(count).toList()
            ..['rootImageCount'] = count,
      ];
      await withRemoteWire(
        {
          'MyPosts': {'__typename': 'query_root', 'myPosts': rows},
        },
        <WireSent>[],
        (remote) async {
          final posts = await PostsRepository(remote).myPosts();
          summaries = {for (final post in posts) post.id: post};
        },
      );
    });

    Future<void> pumpCard(
      WidgetTester tester,
      int count, {
      VoidCallback? onOpen,
      Locale locale = const Locale('en'),
      Brightness brightness = Brightness.light,
      double scale = 1,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.light
              ? TenturaTheme.light()
              : TenturaTheme.dark(),
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: TenturaResponsiveScope(
              child: SingleChildScrollView(
                child: PostFeedCard(
                  post: summaries['Bpostphotos0$count']!,
                  now: now,
                  onOpen: onOpen ?? () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(PostFeedCard), findsOneWidget);
    }

    final collage = find.byType(TenturaPhotoCollage);
    final photos = find.descendant(
      of: collage,
      matching: find.byType(TenturaPhoto),
    );
    Finder inside(Finder finder) =>
        find.descendant(of: collage, matching: finder);

    testWidgets(
      'a text-only card opens once and gains a collage when photos arrive',
      (tester) async {
        var opens = 0;
        await pumpCard(tester, 0, onOpen: () => opens++);
        expect(find.byType(TenturaPhoto), findsNothing);
        expect(collage, findsNothing);
        await tester.tap(find.text(body));
        expect(opens, 1);
        await pumpCard(tester, 2);
        expect(collage, findsOneWidget);
      },
    );

    testWidgets('a single 16:9 photo becomes a collage with a second photo', (
      tester,
    ) async {
      await pumpCard(tester, 1);
      final photo = find.byType(TenturaPhoto);
      expect(photo, findsOneWidget);
      expect(tester.getSize(photo).aspectRatio, closeTo(16 / 9, 0.01));
      expect(collage, findsNothing);
      await pumpCard(tester, 2);
      expect(collage, findsOneWidget);
    });

    for (final count in [2, 3]) {
      testWidgets('$count photos need no extra-count tile', (tester) async {
        await pumpCard(tester, count);
        expect(collage, findsOneWidget);
        expect(photos, findsNWidgets(count));
        expect(inside(find.textContaining('+')), findsNothing);
      });
    }

    // The overflow scrim can itself have a photo behind it. Count the
    // distinct uncovered previews rather than counting that background.
    List<Finder> previews(WidgetTester tester, Finder more) => [
      for (var i = 0; i < photos.evaluate().length; i++)
        if (!tester.getRect(photos.at(i)).contains(tester.getCenter(more)))
          photos.at(i),
    ];

    for (final (count, text, label) in [
      (4, '+1', '1 more photo'),
      (5, '+2', '2 more photos'),
    ]) {
      testWidgets('$count photos show three previews and announce "$label"', (
        tester,
      ) async {
        await pumpCard(tester, count);
        expect(collage, findsOneWidget);
        final more = inside(find.text(text));
        expect(more, findsOneWidget);
        expect(previews(tester, more), hasLength(3));
        expect(inside(find.bySemanticsLabel(label)), findsOneWidget);
      });
    }

    for (final (index, tile) in [
      'first photo',
      'second photo',
      'third photo',
      '+1',
    ].indexed) {
      testWidgets('the $tile tile calls onOpen once without a gallery', (
        tester,
      ) async {
        var opens = 0;
        await pumpCard(tester, 4, onOpen: () => opens++);
        expect(collage, findsOneWidget);
        final more = inside(find.text('+1'));
        expect(more, findsOneWidget);
        final tiles = [...previews(tester, more), more];
        expect(tiles, hasLength(4));
        await tester.tapAt(tester.getCenter(tiles[index]));
        await tester.pumpAndSettle();
        expect(opens, 1);
        expect(find.byType(BeaconGalleryViewer), findsNothing);
      });
    }

    for (final size in [
      kPhoneSurface,
      const Size(390, 844),
      const Size(1440, 900),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'Russian extra-photo label fits at $size in $brightness at 1.3×',
          (tester) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await pumpCard(
              tester,
              4,
              locale: const Locale('ru'),
              brightness: brightness,
              scale: 1.3,
            );
            expect(tester.takeException(), isNull);
            expect(collage, findsOneWidget);
            final more = inside(find.text('+1'));
            expect(more, findsOneWidget);
            await tester.ensureVisible(more);
            await tester.pump();
            expect(inside(find.bySemanticsLabel('Ещё 1 фото')), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });
}
