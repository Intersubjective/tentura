@TestOn('vm')
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/util/constellation_presentation_frame.dart'
    show kConstellationDistrictMarkerDiameter;
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../home/ui/rail_expectations.dart' show railLabel;
import 'fixtures/field_caption_screen.dart';
import 'fixtures/field_caption_zoom.dart';

const _landscape = Size(667, 375);
const _viewer = captionViewer;

// A saved neighborhood, not an extreme placement range: two nearby columns
// with four people each. No coincident pins or distant outlier require overview.
const _contacts = {
  'anna': ('Анна', -0.75, -1.8),
  'boris': ('Борис', 0.75, -1.8),
  'dima': ('Дима', -0.75, -0.6),
  'kira': ('Кира', -0.75, 0.6),
  'lena': ('Лена', 0.75, 0.6),
  'misha': ('Миша', -0.75, 1.8),
  'olga': ('Ольга', 0.75, 1.8),
};

Map<String, dynamic> _wireField() {
  final loadedAt = DateTime.utc(2026, 12);
  return constellationFieldWire(
    now: loadedAt,
    viewerId: _viewer.id,
    phantoms: const [],
    contacts: _contacts.map((id, person) => MapEntry(id, person.$1)),
    anchors: [
      for (final (id, x, y) in [
        (_viewer.id, 0.75, -0.6),
        for (final entry in _contacts.entries)
          (entry.key, entry.value.$2, entry.value.$3),
      ])
        {
          '__typename': 'v2_ConstellationAnchor',
          'targetKind': 'PERSON',
          'targetId': id,
          'xUnits': x,
          'yUnits': y,
          'coordinateSpaceVersion': 1,
          'revision': '1',
          'placedAt': loadedAt.toIso8601String(),
        },
    ],
  );
}

bool _fullyInside(Rect bounds, Rect viewport) =>
    !bounds.isEmpty && viewport.intersect(bounds) == bounds;

Future<void> _withOpenField(
  WidgetTester tester,
  Size surface,
  FutureOr<void> Function() check,
) => withCaptionScreen(tester, surface, _wireField(), (_) => check());

Finder get _field => find.byType(ConstellationScreen);

Rect _mapBounds(WidgetTester tester) => tester.getRect(
  find.descendant(of: _field, matching: find.byType(InteractiveViewer)),
);

bool _isFullyReadable(WidgetTester tester, Finder text, Rect bounds) =>
    text.evaluate().length == 1 &&
    _fullyInside(tester.getRect(text), bounds) &&
    !tester.renderObject<RenderParagraph>(text).didExceedMaxLines;

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets(
    'landscape contact names remain fully readable after zooming out and back',
    (tester) async {
      await withCaptionScreen(tester, _landscape, _wireField(), (cubit) async {
        Set<String> readable() => {
          for (final (name, _, _) in _contacts.values)
            if (_isFullyReadable(
              tester,
              find.descendant(of: _field, matching: find.text(name)),
              _mapBounds(tester),
            ))
              name,
        };
        final names = readable();
        expect(
          names.length,
          greaterThanOrEqualTo((_contacts.length / 2).ceil()),
        );
        await zoomRoundTrip(tester, cubit);
        expect(readable(), names);
      });
    },
  );

  const surfaces = {
    'Phone landscape (667×375)': _landscape,
    'Phone portrait (375×667)': kPhoneSurface,
    'Desktop (1440×900)': Size(1440, 900),
  };
  for (final MapEntry(key: name, value: surface) in surfaces.entries) {
    group(name, () {
      testWidgets(
        'opens the Field with all eight people in view and spread out',
        (
          tester,
        ) async {
          await _withOpenField(tester, surface, () {
            final viewport = _mapBounds(tester);
            final markers = <String, Rect>{};
            for (final id in [_viewer.id, ..._contacts.keys]) {
              final marker = find.descendant(
                of: _field,
                matching: find.byKey(TestIds.key(TestIds.graphNode(id))),
              );
              expect(marker, findsOneWidget, reason: 'Marker for $id');
              markers[id] = tester.getRect(marker);
            }
            expect(
              markers.entries.where(
                (entry) => !_fullyInside(entry.value, viewport),
              ),
              isEmpty,
              reason: 'Every person should be fully inside the map $viewport',
            );
            final entries = markers.entries.toList();
            final distances = {
              for (var i = 0; i < entries.length; i++)
                for (final other in entries.skip(i + 1))
                  (entries[i].key, other.key):
                      (entries[i].value.center - other.value.center).distance,
            };
            final spread = distances.values.reduce(math.max);
            // No pair in this deliberately spaced fixture should be closer
            // than one district marker diameter, even if an outlier makes
            // the overall span large enough.
            expect(
              distances.entries.where(
                (pair) => pair.value < kConstellationDistrictMarkerDiameter,
              ),
              isEmpty,
              reason:
                  'People should not bunch together (total span: $spread px)',
            );
            // Four rows need at least three marker diameters between the first
            // and last centres just to fit adjacent district markers. This sets
            // a 60 logical px floor, not a particular camera scale or position.
            expect(
              spread,
              greaterThanOrEqualTo(3 * kConstellationDistrictMarkerDiameter),
            );
          });
        },
      );

      testWidgets('opens the Field with several fully readable contact names', (
        tester,
      ) async {
        await _withOpenField(tester, surface, () {
          final viewport = _mapBounds(tester);
          final visibleNames = <String>[];
          for (final (name, _, _) in _contacts.values) {
            final label = find.descendant(
              of: _field,
              matching: find.text(name),
            );
            if (!_isFullyReadable(tester, label, viewport)) continue;
            final paragraph = tester.renderObject<RenderParagraph>(label);
            final labelSize = paragraph.textScaler.scale(
              paragraph.text.style?.fontSize ?? 0,
            );
            // The labelMedium role is 12 logical px; larger text is fine.
            expect(
              labelSize,
              greaterThanOrEqualTo(12),
              reason: 'Map label: $name',
            );
            visibleNames.add(name);
          }
          // Require at least half the contacts to be named in this evenly
          // spaced fixture, without prescribing which names survive collision
          // avoidance. The portrait and desktop use the same floor.
          expect(
            visibleNames.length,
            greaterThanOrEqualTo((_contacts.length / 2).ceil()),
            reason: 'Fully readable contact names on the map: $visibleNames',
          );
        });
      });

      testWidgets('shows the full Profile navigation label when revealed', (
        tester,
      ) async {
        await _withOpenField(tester, surface, () async {
          final compact =
              tester.element(_field).windowClass == WindowClass.compact;
          final navigation = compact
              ? find.byType(HomeBottomNavigationBar)
              : find.byType(NavigationRail);
          final profile = L10n.of(tester.element(navigation))!.profile;
          final label = compact
              ? find.descendant(of: navigation, matching: find.text(profile))
              : railLabel(profile);
          expect(label, findsOneWidget, reason: 'Home shows a Profile label');
          // Short rails intentionally scroll. Check for clipping once the
          // label is brought into view, not at the initial scroll offset.
          if (!compact) {
            await tester.ensureVisible(label);
            await tester.pumpAndSettle();
          }
          final bounds = tester
              .getRect(navigation)
              .intersect(Offset.zero & surface);
          expect(
            _isFullyReadable(tester, label, bounds),
            isTrue,
            reason:
                'Profile label ${tester.getRect(label)} must fit inside $bounds',
          );
        });
      });
    });
  }
}
