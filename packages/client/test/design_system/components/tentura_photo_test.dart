import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import '../support/photo_fixture.dart';
import '../support/surface_widget_harness.dart';

void main() {
  testWidgets('the photo covers a clipped frame with an inset hairline', (
    tester,
  ) async {
    const radius = TenturaRadii.pane;
    const fixtureKey = Key('photo');
    final provider = testPhotoProvider();
    await pumpSurfaceWidget(
      tester,
      TenturaTheme.dark(),
      SizedBox(
        key: fixtureKey,
        width: 200,
        height: 100,
        child: TenturaPhoto(image: provider, radius: radius),
      ),
    );

    final frame = find.byKey(fixtureKey);
    final image = find.descendant(of: frame, matching: find.byType(Image));
    expect(image, findsOneWidget);
    final rendered = tester.widget<Image>(image);
    expect(
      (rendered.image, rendered.fit, rendered.alignment),
      (provider, BoxFit.cover, const Alignment(0, -0.4)),
    );
    expect(tester.getSize(image), const Size(200, 100));
    final clips = tester.widgetList<ClipRRect>(
      find.ancestor(of: image, matching: find.byType(ClipRRect)),
    );
    expect(
      clips
          .where((clip) => clip.clipBehavior != Clip.none)
          .map((clip) => clip.borderRadius),
      contains(BorderRadius.circular(radius)),
    );

    final tt = tester.element(frame).tt;
    final boxes = tester.widgetList<DecoratedBox>(
      find.descendant(of: frame, matching: find.byType(DecoratedBox)),
    );
    final strokes = [
      for (final box in boxes)
        if (box.decoration case BoxDecoration(:final Border border)
            when box.position == DecorationPosition.foreground &&
                border.isUniform)
          border.top,
    ];
    expect(
      strokes,
      contains(
        isA<BorderSide>()
            .having((side) => side.color, 'colour', tt.photoHairline)
            .having((side) => side.width, 'width', 1)
            .having(
              (side) => side.strokeAlign,
              'alignment',
              BorderSide.strokeAlignInside,
            )
            .having((side) => side.style, 'style', BorderStyle.solid),
      ),
    );
  });
}
