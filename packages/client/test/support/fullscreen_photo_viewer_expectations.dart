import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/widget/tentura_fullscreen_image_viewer.dart';

void expectOnlySharedFullscreenPhotoViewer() {
  final sharedViewer = find.byType(
    TenturaFullscreenImageViewer,
    skipOffstage: false,
  );
  expect(sharedViewer, findsOneWidget);

  // Inline albums have a PageView but no zoom pages. Include offstage
  // routes so a second full-screen gallery cannot hide behind this one.
  final fullscreenAlbums = find.ancestor(
    of: find.byType(InteractiveViewer, skipOffstage: false),
    matching: find.byType(PageView, skipOffstage: false),
  );
  expect(fullscreenAlbums, findsOneWidget);
  expect(
    find.descendant(of: sharedViewer, matching: fullscreenAlbums),
    findsOneWidget,
  );
}
