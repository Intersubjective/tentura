// When the name pill of a tag area is shown. On a phone without a mouse it
// follows the zoom level, from the first frame on; on larger windows and with
// a mouse it belongs to the whole-field view. Either way, going away (a zoom
// round trip, another Home tab, a mouse coming or leaving) and returning to the
// same camera changes nothing.
// Tags, memberships and people arrive as server responses; the real screen
// is opened from another Home tab. Every failure lists the camera scale, the
// detail level, the mouse and the hovered node at each moment.
@TestOn('vm')
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/phone_surface.dart';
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
    group('tag label on a 375×667 phone, ${people.name} people', () {
      testWidgets(
        'is absent below reading scale on load, after a pinch out and back and after a tab return',
        (tester) => checkPhonePill(tester, people, readingScale: false),
      );

      testWidgets(
        'stays inside the map in one place from reading scale up, on load, after a pinch out and back and after a tab return',
        (tester) => checkPhonePill(tester, people, readingScale: true),
      );

      testWidgets(
        'is absent in every frame while the Field first opens, with person names as the zoom allows',
        (tester) async {
          final framesWithPill = <String>[];
          var frames = 0;
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people),
            (field) async {
              expect(frames, greaterThan(1));
              expect(
                framesWithPill,
                isEmpty,
                reason: 'Frames of $frames that showed the tag label',
              );
              expectNoPill(
                [field.look('cold load')],
                fitScale: inClosedOpenRange(0.30, 0.45),
              );
              // Below reading scale the map names only the nearest ring;
              // imported people are beyond it.
              expect(
                field.otherCaptions,
                people == TaggedPeople.connected ? isNotEmpty : isEmpty,
              );
            },
            onOpeningFrame: (field, frame) {
              frames++;
              if (field.pill.evaluate().isNotEmpty) {
                framesWithPill.add(
                  'frame $frame at scale '
                  '${field.cubit.graphController.cameraScale}',
                );
              }
            },
          );
        },
      );

      testWidgets(
        'appears when zoomed in to reading scale and goes again at the fitted view',
        (tester) async {
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people),
            (field) async {
              final graph = field.cubit.graphController;
              final fitted = fieldCamera(field.cubit);
              final moments = [field.look('cold load')];
              final factor = 0.5 / graph.cameraScale;
              graph.zoomBy(factor);
              await tester.pumpAndSettle();
              final zoomed = field.look('zoomed in');
              expect(zoomed.camera.scale, closeTo(0.5, 1e-6));
              expect(
                (zoomed.mountedPills, zoomed.pills.length),
                (1, 1),
                reason: '$zoomed',
              );
              graph.zoomBy(1 / factor);
              await tester.pumpAndSettle();
              expectSameCamera(field.cubit, fitted);
              moments.add(field.look('back at the fit'));
              expectNoPill(moments, fitScale: inClosedOpenRange(0.30, 0.45));
            },
          );
        },
      );

      testWidgets(
        'is absent when even person names are dropped at the fitted view',
        (tester) async {
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people, spacing: phoneBareSpacing),
            (field) async {
              expectNoPill([field.look('cold load')], fitScale: lessThan(0.30));
              expect(captionKeys(tester), isEmpty);
              expect(field.otherCaptions, isEmpty);
            },
          );
        },
      );

      testWidgets(
        'stays absent after «Показать всё поле» lands below reading scale',
        (tester) async {
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people),
            (field) async {
              final graph = field.cubit.graphController;
              graph.zoomBy(0.5 / graph.cameraScale);
              await tester.pumpAndSettle();
              expect(field.look('zoomed in').pills, hasLength(1));

              final fitAll = find.byTooltip('Показать всё поле');
              expect(fitAll.hitTestable(), findsOneWidget);
              await tester.tap(fitAll);
              await tester.pumpAndSettle();

              final moment = field.look('after show whole field');
              expect(moment.camera.scale, lessThan(0.45), reason: '$moment');
              expectPillsHidden([moment]);
            },
          );
        },
      );

      testWidgets(
        'follows a mouse: there while one is connected, gone without it',
        (tester) async {
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people),
            (field) async {
              final before = field.look('no mouse');
              final mouse = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
              );
              await mouse.addPointer(location: const Offset(2, 2));
              await tester.pumpAndSettle();
              final connected = field.look('mouse connected');
              await mouse.removePointer();
              await tester.pumpAndSettle();
              final removed = field.look('mouse removed');

              expectAtFit(
                [before, connected, removed],
                mouse: [false, true, false],
                fitScale: inClosedOpenRange(0.30, 0.45),
              );
              expect(
                (connected.mountedPills, connected.pills.length),
                (1, 1),
                reason: '$connected',
              );
              expect(connected.misplaced, isEmpty, reason: '$connected');
              expectPillsHidden([before, removed]);
            },
          );
        },
      );

      testWidgets(
        'is there on load and stays in place on a narrow window with a mouse',
        (tester) async {
          await withImportedTagField(
            tester,
            kPhoneSurface,
            importedTagWire(people),
            (field) async {
              final moments = await lookOnLoadAfterZoomAndAfterTabReturn(
                field,
                FieldZoom.wheel,
              );
              expectFittedPill(
                moments,
                mouse: [true, true, true],
                fitScale: inClosedOpenRange(0.30, 0.45),
              );
            },
            mouse: true,
          );
        },
      );
    });
  }

  testWidgets(
    'tag label is absent below reading scale on a phone held in landscape',
    (tester) async {
      await withImportedTagField(
        tester,
        const Size(667, 375),
        importedTagWire(TaggedPeople.connected, spacing: 0.8),
        (field) async {
          expectNoPill(
            [field.look('cold load')],
            fitScale: inClosedOpenRange(0.30, 0.45),
          );
        },
      );
    },
  );
}
