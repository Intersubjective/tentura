@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'fixtures/field_caption_screen.dart';
import 'fixtures/field_caption_zoom.dart';
import 'fixtures/tag_move_wire.dart' show tagMoveRequest;

const _landscape = Size(667, 375);
const _tablet = Size(768, 1024);
const _desktop = Size(1440, 900);
const _sizes = [kPhoneSurface, _landscape, _tablet, _desktop];

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'grouped Request controls stay inside the phone map after zooming out and back',
    (tester) async {
      final wire = captionContacts(5, placed: true);
      final field = wire['constellationField'] as Map<String, dynamic>;
      field['requests'] = [
        for (var i = 0; i < 5; i++)
          tagMoveRequest(
            id: 'request$i',
            authorId: captionViewer.id,
            now: DateTime.utc(2026, 12),
          ),
      ];
      await withCaptionScreen(tester, kPhoneSurface, wire, (cubit) async {
        Set<String> controls() {
          final map = tester.getRect(fieldOverlay);
          final keys = fieldKeys(tester, 'constellation.chip.');
          for (final key in keys) {
            final rect = tester.getRect(find.byKey(ValueKey(key)));
            expect(rect.isEmpty, isFalse);
            expect(rect.intersect(map), rect, reason: '$key outside $map');
          }
          return keys;
        }

        expect(fieldCamera(cubit).scale, greaterThanOrEqualTo(0.3));
        final first = controls();
        expect(first, contains('constellation.chip.${captionViewer.id}'));
        final names = captionKeys(tester);
        await zoomRoundTrip(tester, cubit);
        expect(controls(), first);
        expect(captionKeys(tester), names);
      });
    },
  );

  group('Field captions', () {
    for (final size in _sizes) {
      for (final count in [5, 60]) {
        for (final input in [
          FieldZoom.wheel,
          if (size == kPhoneSurface) FieldZoom.pinch,
        ]) {
          testWidgets(
            '$count mutual contacts at $size keep names after ${input.name} zoom and show contacts at 0.38',
            (tester) async {
              await withCaptionScreen(
                tester,
                size,
                captionContacts(count, placed: size == _landscape),
                (
                  cubit,
                ) async {
                  expect(cubit.state.field!.directContactIds, hasLength(count));
                  final first = captionKeys(tester);
                  final fitted = fieldCamera(cubit);
                  expect(fitted.scale, greaterThanOrEqualTo(0.3));
                  expect(
                    first,
                    contains(startsWith('constellation.label.fp:peer')),
                  );
                  await zoomRoundTrip(tester, cubit, input: input);
                  expect(
                    captionKeys(tester),
                    first,
                    reason:
                        'Returning to $fitted by ${input.name} should restore the fitted captions',
                  );

                  // Also inspect a settled, freely zoomed overview for either density.
                  final graph = cubit.graphController;
                  graph.zoomBy(0.38 / graph.cameraScale);
                  await tester.pumpAndSettle();
                  expect(graph.cameraScale, closeTo(0.38, 1e-6));
                  expect(
                    captionKeys(tester),
                    contains(startsWith('constellation.label.fp:peer')),
                  );
                },
              );
            },
          );
        }
      }
    }

    for (final input in [FieldZoom.wheel, FieldZoom.pinch]) {
      testWidgets(
        'phone overview keeps the same names after a ${input.name} round trip',
        (tester) async {
          await withCaptionScreen(
            tester,
            kPhoneSurface,
            captionContacts(5, placed: true),
            (cubit) async {
              final first = captionKeys(tester);
              expect(
                first,
                contains('constellation.label.fp:${captionViewer.id}'),
              );
              expect(first.length, greaterThan(1));
              expect(
                fieldCamera(cubit).scale,
                allOf(greaterThanOrEqualTo(0.3), lessThan(0.45)),
              );
              await zoomRoundTrip(tester, cubit, input: input);
              expect(captionKeys(tester), first);
            },
          );
        },
      );
    }

    // Spread out the saved arrangement on larger displays so that the
    // first fit, both starting scales and both arrivals are in overview.
    for (final size in _sizes) {
      final spacing = switch (size) {
        _tablet => 2.45,
        _desktop => 2.95,
        _ => 1.0,
      };
      testWidgets(
        'overview at $size shows the fitted names when approached from either direction',
        (tester) async {
          await withCaptionScreen(
            tester,
            size,
            captionContacts(5, placed: true, spacing: spacing),
            (cubit) async {
              final fitted = fieldCamera(cubit);
              const lower = 0.31;
              const higher = 0.44;
              expect(fitted.scale, allOf(greaterThan(lower), lessThan(higher)));
              final first = captionKeys(tester);
              expect(
                first,
                contains(startsWith('constellation.label.fp:peer')),
              );
              final graph = cubit.graphController;
              Future<Set<String>> returnToFitScaleFrom(double start) async {
                graph.zoomBy(start / graph.cameraScale);
                await tester.pumpAndSettle();
                expect(graph.cameraScale, closeTo(start, 1e-6));
                captionKeys(tester);
                graph.zoomBy(fitted.scale / graph.cameraScale);
                await tester.pumpAndSettle();
                expectSameCamera(cubit, fitted);
                return captionKeys(tester);
              }

              final fromBelow = await returnToFitScaleFrom(lower);
              final fromAbove = await returnToFitScaleFrom(higher);
              expect(
                {'from 0.31': fromBelow, 'from 0.44': fromAbove},
                {'from 0.31': first, 'from 0.44': first},
                reason: 'Names at ${fitted.scale} should match the first fit',
              );
            },
          );
        },
      );
    }

    for (final size in [_landscape, _tablet]) {
      testWidgets(
        'live resize from 375×667 to $size matches cold load before and after zoom',
        (tester) async {
          final count = size == _landscape ? 5 : 60;
          late Set<String> cold;
          late Size viewport;
          await withCaptionScreen(
            tester,
            size,
            captionContacts(count, placed: size == _landscape),
            (
              cubit,
            ) {
              cold = captionKeys(tester);
              expect(cold, isNotEmpty);
              viewport = tester.getSize(fieldOverlay);
            },
          );
          await withCaptionScreen(
            tester,
            kPhoneSurface,
            captionContacts(count, placed: size == _landscape),
            (cubit) async {
              final screen = tester.state(find.byType(ConstellationScreen));
              tester.view.physicalSize = size;
              await tester.pumpAndSettle();
              expect(
                tester.state(find.byType(ConstellationScreen)),
                same(screen),
              );
              expect(tester.getSize(fieldOverlay), viewport);
              final resized = captionKeys(tester);
              await zoomRoundTrip(tester, cubit, input: FieldZoom.wheel);
              expect(resized, cold, reason: 'Live resize vs cold load');
              expect(
                captionKeys(tester),
                resized,
                reason: 'Zoom after resizing',
              );
            },
            liveResize: true,
          );
        },
      );
    }

    for (final size in _sizes) {
      testWidgets(
        'free overview at $size names the viewer, selected contact and nearby contacts with room',
        (tester) async {
          await withCaptionScreen(
            tester,
            size,
            captionContacts(5, placed: true),
            (cubit) async {
              cubit.selectPerson('peer0');
              await tester.pumpAndSettle();
              expect(cubit.state.selectedPersonId, 'peer0');
              final graph = cubit.graphController;
              final shown = <double, Set<String>>{};
              for (final scale in [0.449, 0.35, 0.300001]) {
                graph.zoomBy(scale / graph.cameraScale);
                await tester.pumpAndSettle();
                expect(graph.cameraScale, closeTo(scale, 1e-7));
                shown[scale] = captionKeys(tester);
              }
              for (final entry in shown.entries) {
                expect(
                  entry.value,
                  containsAll([
                    'constellation.label.fp:${captionViewer.id}',
                    'constellation.label.fp:peer0',
                    'constellation.label.fp:peer1',
                  ]),
                  reason: 'Free overview at ${entry.key}',
                );
              }
            },
          );
        },
      );
    }
  });
}
