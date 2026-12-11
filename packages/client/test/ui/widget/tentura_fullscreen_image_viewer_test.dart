import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

const _photos = [
  TenturaGalleryImage(url: 'https://example.com/1.jpg'),
  TenturaGalleryImage(url: 'https://example.com/2.jpg'),
  TenturaGalleryImage(url: 'https://example.com/3.jpg'),
];

Future<BuildContext> _pumpHost(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      home: const Scaffold(body: Text('Photo album')),
    ),
  );
  return tester.element(find.text('Photo album'));
}

void main() {
  testWidgets('only the photo with alt text has a labelled image node', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    const alt = 'Photo: beach';
    // Exercise the new named argument without preventing the suite from
    // compiling before the constructor supports it.
    final TenturaGalleryImage labelledPhoto;
    try {
      labelledPhoto =
          Function.apply(
                TenturaGalleryImage.new,
                const [],
                {#url: _photos.first.url, #alt: alt},
              )
              as TenturaGalleryImage;
    } on NoSuchMethodError {
      fail('TenturaGalleryImage must accept optional alt text');
    }
    unawaited(
      TenturaFullscreenImageViewer.show(
        context,
        images: [labelledPhoto, _photos[1]],
      ),
    );
    await tester.pumpAndSettle();

    final label = find.bySemanticsLabel(alt);
    expect(label, findsOneWidget);
    expect(tester.getSemantics(label).flagsCollection.isImage, isTrue);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(
      find.semantics.byPredicate(
        (node) => node.flagsCollection.isImage && node.label.isNotEmpty,
      ),
      findsNothing,
    );
  });

  for (final (index, page) in [(9, 3), (-1, 1)]) {
    testWidgets('opening at index $index displays photo $page', (tester) async {
      final context = await _pumpHost(tester);
      unawaited(
        TenturaFullscreenImageViewer.show(
          context,
          images: _photos,
          initialIndex: index,
        ),
      );
      await tester.pump();
      final openingBar = find.byType(AppBar, skipOffstage: false);
      expect(openingBar, findsOneWidget);
      expect(
        tester.widget<AppBar>(openingBar).title,
        isA<Text>().having((title) => title.data, 'counter', '$page / 3'),
        reason: 'the opening frame shows a valid page',
      );
      await tester.pumpAndSettle();
      final counter = find.descendant(
        of: find.byType(AppBar),
        matching: find.text('$page / 3'),
      );
      expect(counter, findsOneWidget);
      expect(
        tester.widget<Image>(find.byType(Image)).image,
        isA<NetworkImage>().having(
          (image) => image.url,
          'visible photo URL',
          _photos[page - 1].url,
        ),
      );
    });
  }

  testWidgets('opening an empty gallery completes without pushing a route', (
    tester,
  ) async {
    final context = await _pumpHost(tester);
    var completed = false;
    unawaited(
      TenturaFullscreenImageViewer.show(context, images: const []).then(
        (_) {
          completed = true;
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TenturaFullscreenImageViewer), findsNothing);
    expect(find.text('Photo album'), findsOneWidget);
    expect(ModalRoute.of(context)!.isCurrent, isTrue);
    expect(Navigator.of(context).canPop(), isFalse);
    expect(completed, isTrue);
  });

  testWidgets('shows InteractiveViewer and network image for one gallery item',
      (tester) async {
    const image = TenturaGalleryImage(
      url: 'https://example.com/avatar.jpg',
      blurHash: 'L6PZfSi_.AyE_3t7t7R**0o#DgR4',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: const TenturaFullscreenImageViewer(
          images: [image],
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets('scaffold uses theme bg in dark mode', (tester) async {
    const image = TenturaGalleryImage(
      url: 'https://example.com/avatar.jpg',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.dark(),
        home: const TenturaFullscreenImageViewer(
          images: [image],
        ),
      ),
    );

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, TenturaColorPalette.dark.bg);
  });

  testWidgets('openProfileAvatarFullscreen pushes viewer when profile has avatar',
      (tester) async {
    const profile = Profile(
      id: 'user-1',
      image: ImageEntity(id: 'img-1'),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openProfileAvatarFullscreen(context, profile),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(TenturaFullscreenImageViewer), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
  });

  testWidgets('openProfileAvatarFullscreen is no-op when profile has no avatar',
      (tester) async {
    const profile = Profile();

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openProfileAvatarFullscreen(context, profile),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.byType(TenturaFullscreenImageViewer), findsNothing);
  });
}
