import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart'
    show BeaconRoomMessageAttachmentKind;
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_attachment_widgets.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fullscreen_photo_viewer_expectations.dart';

RoomMessageAttachment _image(int index, String name) => RoomMessageAttachment(
  id: 'attachment-$index',
  kind: BeaconRoomMessageAttachmentKind.image,
  position: index,
  mime: 'image/jpeg',
  sizeBytes: 1,
  fileName: name,
  imageId: 'img-$index',
  imageAuthorId: 'auth',
);

Future<void> _pumpGallery(
  WidgetTester tester,
  ThemeData theme,
  List<RoomMessageAttachment> photos,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('en'),
      home: const Scaffold(body: Text('Room')),
    ),
  );
  final context = tester.element(find.text('Room'));
  unawaited(openRoomAttachmentImageAlbum(context, photos, 0));
  await tester.pumpAndSettle();
}

const _names = ['beach.jpg', 'IMG_1234.jpg', 'sunset.png'];
final _photos = [
  for (final (index, name) in _names.indexed) _image(index, name),
];

Future<void> _nextPhoto(WidgetTester tester) async {
  await tester.tap(find.widgetWithIcon(IconButton, Icons.chevron_right));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('each room photo stays uncropped and zooms from 1 to 4', (
    tester,
  ) async {
    await _pumpGallery(tester, TenturaTheme.light(), _photos);
    for (var page = 1; page <= _photos.length; page++) {
      expect(find.text('$page / 3'), findsOneWidget);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(viewer.minScale, 1);
      expect(viewer.maxScale, 4);
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
      if (page < _photos.length) await _nextPhoto(tester);
    }
    expectOnlySharedFullscreenPhotoViewer();
  });

  testWidgets('room photo pages announce readable names or a generic label', (
    tester,
  ) async {
    await _pumpGallery(tester, TenturaTheme.light(), _photos);
    const labels = ['Photo: beach', 'Photo', 'Photo: sunset'];
    for (final (index, label) in labels.indexed) {
      expect(find.text('${index + 1} / 3'), findsOneWidget);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      if (index < labels.length - 1) await _nextPhoto(tester);
    }
    expectOnlySharedFullscreenPhotoViewer();
  });

  testWidgets('gallery scaffold uses theme bg in light mode', (tester) async {
    await _pumpGallery(tester, TenturaTheme.light(), [_photos.first]);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, TenturaColorPalette.light.bg);
  });

  testWidgets('gallery scaffold uses theme bg in dark mode', (tester) async {
    await _pumpGallery(tester, TenturaTheme.dark(), [_photos.first]);

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, TenturaColorPalette.dark.bg);
  });
}
