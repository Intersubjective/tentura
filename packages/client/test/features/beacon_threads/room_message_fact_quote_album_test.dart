// A quoted fact's photos use the same chat album widget and full-screen viewer
// as a direct album message. A tap on a photo opens the viewer; a tap on the
// text toggles the quote.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_responsive_scope.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/design_system/components/tentura_photo.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/quoted_fact.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_fact_quote.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

import '../../support/fullscreen_photo_viewer_expectations.dart';

const _kText =
    'The venue moved to 221B Baker Street, second floor, use the side '
    'entrance after 6pm since the main door is locked, and bring your own '
    'badge because the front desk stops issuing guest passes at five.';

List<RoomMessageAttachment> _images(int n) => [
  for (var i = 0; i < n; i++)
    RoomMessageAttachment(
      id: 'a$i',
      kind: BeaconRoomMessageAttachmentKind.image,
      position: i,
      mime: 'image/jpeg',
      sizeBytes: 1,
      imageId: 'img-$i',
      imageAuthorId: 'peer-1',
    ),
];

QuotedFact _quote(int images) => QuotedFact(
  factCardId: 'fact-1',
  seq: 1,
  currentSeq: 1,
  status: BeaconFactCardStatusBits.active,
  factText: _kText,
  pinnedById: 'peer-1',
  pinnedByTitle: 'Peer One',
  attachments: _images(images),
);

Widget _harness(Widget child, {Size size = const Size(375, 667)}) =>
    MaterialApp(
      locale: const Locale('en'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: TenturaResponsiveScope(
          child: Scaffold(
            body: SizedBox(width: 340, child: child),
          ),
        ),
      ),
    );

final _album = find.byType(RoomMessageInlineImageAlbum);
final _gallery = find.byType(TenturaFullscreenImageViewer);
final _open = find.text('Open');

Finder _galleryTitle(String counter) =>
    find.descendant(of: find.byType(AppBar), matching: find.text(counter));

Future<void> _closeGallery(WidgetTester tester) async {
  expect(find.byIcon(Icons.close), findsNothing);
  await tester.tap(
    find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(BackButton),
    ),
  );
}

Future<void> _pump(WidgetTester tester, int images) async {
  await tester.pumpWidget(
    _harness(RoomMessageFactQuote(quotedFact: _quote(images))),
  );
  await tester.pump();
}

Future<void> _tapPhoto(WidgetTester tester, {int index = 0}) async {
  await tester.tapAt(tester.getCenter(_photos().at(index)));
  await tester.pumpAndSettle();
}

Finder get _quoteFinder => find.byType(RoomMessageFactQuote);
Finder get _excerpt => find.descendant(
  of: _quoteFinder,
  matching: find.textContaining('The venue moved'),
);
Finder get _fullText =>
    find.descendant(of: _quoteFinder, matching: find.text(_kText));

Finder _photos() =>
    find.descendant(of: _album, matching: find.byType(TenturaPhoto));

/// The collapsed quote is one line: excerpt visible, full text and "Open" not.
void _expectCollapsed() {
  expect(_excerpt, findsOneWidget);
  expect(_fullText, findsNothing);
  expect(_open, findsNothing);
}

void main() {
  testWidgets('collapsed quote shows all three photos in the shared collage', (
    tester,
  ) async {
    await _pump(tester, 3);
    expect(_album, findsOneWidget);
    expect(_photos(), findsNWidgets(3));
    expect(find.byType(PageView), findsNothing);
    expect(
      find.descendant(
        of: _quoteFinder,
        matching: find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        ),
      ),
      findsNothing,
    );
    // No image outside the album (no avatar-sized thumbnail of its own).
    final images = find
        .descendant(of: _quoteFinder, matching: find.byType(Image))
        .evaluate()
        .toList();
    expect(images, isNotEmpty);
    for (final e in images) {
      expect(
        e.findAncestorWidgetOfExactType<RoomMessageInlineImageAlbum>(),
        isNotNull,
        reason: 'every image of the quote is drawn by the chat album',
      );
    }
    _expectCollapsed();
  });

  testWidgets(
    'tapping the text expands then collapses the quote around the single '
    'album',
    (tester) async {
      await _pump(tester, 3);
      await tester.tap(_excerpt);
      await tester.pump();
      expect(_fullText, findsOneWidget);
      expect(_open, findsOneWidget);
      expect(_album, findsOneWidget);
      expect(_photos(), findsNWidgets(3));
      expect(_gallery, findsNothing);

      await tester.tap(_fullText);
      await tester.pump();
      _expectCollapsed();
      expect(_album, findsOneWidget);
      expect(_gallery, findsNothing);
    },
  );

  testWidgets('tapping the second photo opens the viewer with top-bar counter '
      '2 / 3', (tester) async {
    await _pump(tester, 3);
    _expectCollapsed();
    await _tapPhoto(tester, index: 1);
    expectOnlySharedFullscreenPhotoViewer();
    expect(_galleryTitle('2 / 3'), findsOneWidget);
    await _closeGallery(tester);
    await tester.pumpAndSettle();
    expect(_gallery, findsNothing);
    expect(_album, findsOneWidget);
    _expectCollapsed();
  });

  testWidgets('photo tap leaves the quote collapsed after closing the viewer', (
    tester,
  ) async {
    await _pump(tester, 3);
    await _tapPhoto(tester);
    expect(_gallery, findsOneWidget);
    expect(_galleryTitle('1 / 3'), findsOneWidget);
    await _closeGallery(tester);
    await tester.pumpAndSettle();
    expect(_gallery, findsNothing);
    expect(_album, findsOneWidget);
    _expectCollapsed();
  });

  testWidgets('single-image quote has one preview and opens the '
      'viewer with one photo', (tester) async {
    await _pump(tester, 1);
    expect(_album, findsOneWidget);
    expect(find.textContaining(RegExp(r'^\d+/\d+$')), findsNothing);
    expect(_photos(), findsOneWidget);
    await _tapPhoto(tester);
    expect(_gallery, findsOneWidget);
    expect(
      find.descendant(of: _gallery, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'^\d+ / \d+$')), findsNothing);
  });
}
