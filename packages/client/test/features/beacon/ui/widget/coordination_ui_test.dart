import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/coordination_ui.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/activity_list.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/semantic_color_test_theme.dart';

void main() {
  group('Semantic colors', () {
    const useful = CoordinationResponseType.useful;
    const overlapping = CoordinationResponseType.overlapping;
    const enoughHelp = BeaconStatus.enoughHelp;

    for (final (description, colors, light, dark)
        in <
          (
            String,
            ({Color? fill, Color ink}) Function(ColorScheme),
            ({Color? fill, Color ink}),
            ({Color? fill, Color ink}),
          )
        >[
          (
            'enough-help status',
            (scheme) => (
              fill: null,
              ink: coordinationStatusOnSurfaceColor(scheme, enoughHelp),
            ),
            (fill: null, ink: const Color(0xFF047857)),
            (fill: null, ink: const Color(0xFF34D399)),
          ),
          (
            'useful response on a neutral surface',
            (scheme) => (
              fill: null,
              ink: coordinationResponseOnSurfaceColor(scheme, useful),
            ),
            (fill: null, ink: const Color(0xFF047857)),
            (fill: null, ink: const Color(0xFF34D399)),
          ),
          (
            'useful response pill',
            (scheme) {
              final (:bg, :fg) = coordinationResponseColor(scheme, useful);
              return (fill: bg, ink: fg);
            },
            (fill: const Color(0xFFD1FAE5), ink: const Color(0xFF065F46)),
            (fill: const Color(0xFF0F3D30), ink: const Color(0xFFA7F3D0)),
          ),
          (
            'overlapping response on a neutral surface',
            (scheme) => (
              fill: null,
              ink: coordinationResponseOnSurfaceColor(scheme, overlapping),
            ),
            (fill: null, ink: const Color(0xFF0369A1)),
            (fill: null, ink: const Color(0xFF38BDF8)),
          ),
          (
            'overlapping response pill',
            (scheme) {
              final (:bg, :fg) = coordinationResponseColor(scheme, overlapping);
              return (fill: bg, ink: fg);
            },
            (fill: const Color(0xFFE0F2FE), ink: const Color(0xFF075985)),
            (fill: const Color(0xFF0C3550), ink: const Color(0xFFBAE6FD)),
          ),
        ]) {
      test('keep the $description in its original colors across schemes', () {
        final observed = [
          for (final theme in [TenturaTheme.light(), TenturaTheme.dark()])
            for (final variant in [theme, withRemappedSemanticColors(theme)])
              colors(variant.colorScheme),
        ];

        expect(observed, [light, light, dark, dark]);
      });
    }

    testWidgets('the timeline keeps the overlapping response icon blue', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(const Locale('ru'));
      final at = DateTime.utc(2026, 6, 30, 12);
      const author = Profile(id: 'author', displayName: 'Анна');
      const helper = Profile(id: 'helper', displayName: 'Олег');
      final activity = BeaconActivityList(
        beacon: Beacon(id: 'request', createdAt: at, updatedAt: at),
        isAuthorView: true,
        timeline: [
          TimelineAuthorCoordinationResponse(
            author: author,
            helpOfferer: helper,
            response: overlapping,
            at: at,
          ),
        ],
      );

      final label = l10n.timelineAuthorCoordinationResponseLine(
        'Анна',
        'Олег',
        l10n.coordinationOverlapping,
      );
      final observed = <Color?>[];
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        for (final variant in [theme, withRemappedSemanticColors(theme)]) {
          await pumpSemanticColorSurface(tester, variant, activity);
          expect(find.text(label), findsOneWidget);
          final marker = find.byIcon(Icons.reply_rounded);
          expect(marker, findsOneWidget);
          observed.add(tester.widget<Icon>(marker).color);
          expect(tester.takeException(), isNull);
        }
      }

      expect(observed, const [
        Color(0xFF0369A1),
        Color(0xFF0369A1),
        Color(0xFF38BDF8),
        Color(0xFF38BDF8),
      ]);
      expectNoSemanticColorSentinel(find.byType(BeaconActivityList));
    });
  });
}
