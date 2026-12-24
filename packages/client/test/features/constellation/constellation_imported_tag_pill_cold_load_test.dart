// The name pill of a tag area belongs to the fitted Field: it is there when
// the Field opens, and going away (a zoom round trip, another Home tab, a
// mouse coming or leaving) and returning to the same camera changes nothing.
// Tags, memberships and people arrive as server responses; the real screen
// is opened from another Home tab. Every failure lists the camera scale, the
// detail level, the mouse and the hovered node at each moment.
@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/typography_expectations.dart';
import 'fixtures/field_caption_zoom.dart';
import 'fixtures/imported_tag_field.dart';

const _tablet = Size(768, 1024);
const _desktop = Size(1440, 900);

// Accountless contacts have different footprints from connected peers.
// Keep each whole-field fit above bare dots, but below district detail.
const _overviewSpacing = [
  (_tablet, 2.45, 2.45),
  (_desktop, 2.95, 2.2),
];

void main() {
  setUpAll(loadBundledBodyFont);

  for (final (size, connected, imported) in _overviewSpacing) {
    group('tag pill on a ${size.width.toInt()}×${size.height.toInt()} Field', () {
      for (final people in TaggedPeople.values) {
        final spacing = people == TaggedPeople.imported ? imported : connected;
        for (final mouse in [false, true]) {
          testWidgets(
            'names ${people.name} people ${mouse ? "with a mouse off the nodes" : "without a mouse"} on load, after a zoom round trip and after a tab return',
            (tester) async {
              await withImportedTagField(
                tester,
                size,
                importedTagWire(people, spacing: spacing),
                (field) async {
                  final moments = await lookOnLoadAfterZoomAndAfterTabReturn(
                    field,
                    mouse ? FieldZoom.wheel : FieldZoom.controller,
                  );
                  expectFittedPill(
                    moments,
                    mouse: [mouse, mouse, mouse],
                    fitScale: inClosedOpenRange(0.30, 0.45),
                  );
                },
                mouse: mouse,
              );
            },
          );
        }

        testWidgets(
          'for ${people.name} people stays visible and fixed when a mouse is connected or removed',
          (tester) async {
            await withImportedTagField(
              tester,
              size,
              importedTagWire(people, spacing: spacing),
              (field) async {
                final moments = [field.look('no mouse')];
                final mouse = await tester.createGesture(
                  kind: PointerDeviceKind.mouse,
                );
                await mouse.addPointer(location: const Offset(2, 2));
                await tester.pumpAndSettle();
                moments.add(field.look('mouse connected'));
                await mouse.removePointer();
                await tester.pumpAndSettle();
                moments.add(field.look('mouse removed'));

                expectFittedPill(
                  moments,
                  mouse: [false, true, false],
                  fitScale: inClosedOpenRange(0.30, 0.45),
                );
              },
            );
          },
        );
      }

      testWidgets(
        'keeps its position after zoom and tab return without a mouse when the fitted scale is at least 0.45',
        (tester) async {
          await withImportedTagField(
            tester,
            size,
            importedTagWire(TaggedPeople.connected),
            (field) async {
              final moments = await lookOnLoadAfterZoomAndAfterTabReturn(
                field,
                FieldZoom.controller,
              );
              expectFittedPill(moments, fitScale: greaterThanOrEqualTo(0.45));
            },
          );
        },
      );
    });
  }

  for (final people in TaggedPeople.values) {
    testWidgets(
      'tag pill for ${people.name} people stays inside a 375×667 Russian phone map on load, after a pinch out and back and after a tab return',
      (tester) => checkPhonePill(tester, people),
    );
  }
}
