import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/components/server_image_provider.dart';

const requestCoverId = 'c0ffee00-1000-4000-8000-000000000001';

/// A successfully decoded cover, without hitting the image server or relying on
/// a pending network frame. Seed the plain provider and every thumbnail size so
/// this exercises the cover (not the load-error fallback) before and after the
/// redesign.
Future<void> cacheRequestCover(String authorId) async {
  final source = serverImageProvider(
    serverImageUrl(authorId: authorId, imageId: requestCoverId),
  );
  final cache = PaintingBinding.instance.imageCache;
  for (final provider in <ImageProvider<Object>>[
    source,
    ResizeImage(source, width: 40, height: 40),
    // The compact Requests media slot.
    ResizeImage(source, width: 56, height: 56),
    ResizeImage(source, width: 64, height: 64),
  ]) {
    final key = await provider.obtainKey(ImageConfiguration.empty);
    cache.putIfAbsent(key, () {
      final recorder = ui.PictureRecorder();
      ui.Canvas(
        recorder,
      ).drawColor(const ui.Color(0xFF1565C0), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final pixels = picture.toImageSync(2, 2);
      picture.dispose();
      return OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: pixels)),
      );
    });
    addTearDown(() => cache.evict(key));
  }
}
