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
            (fill: null, ink: const Color(0xFF7DDB9E)),
          ),
          (
            'useful response on a neutral surface',
            (scheme) => (
              fill: null,
              ink: coordinationResponseOnSurfaceColor(scheme, useful),
            ),
            (fill: null, ink: const Color(0xFF047857)),
            (fill: null, ink: const Color(0xFF7DDB9E)),
          ),
          (
            'useful response pill',
            (scheme) {
              final (:bg, :fg) = coordinationResponseColor(scheme, useful);
              return (fill: bg, ink: fg);
            },
            (fill: const Color(0xFFB7F1C4), ink: const Color(0xFF00210C)),
            (fill: const Color(0xFF00522A), ink: const Color(0xFFB7F1C4)),
          ),
          (
            'overlapping response on a neutral surface',
            (scheme) => (
              fill: null,
              ink: coordinationResponseOnSurfaceColor(scheme, overlapping),
            ),
            (fill: null, ink: const Color(0xFF006493)),
            (fill: null, ink: const Color(0xFF8DCDFF)),
          ),
          (
            'overlapping response pill',
            (scheme) {
              final (:bg, :fg) = coordinationResponseColor(scheme, overlapping);
              return (fill: bg, ink: fg);
            },
            (fill: const Color(0xFFC9E6FF), ink: const Color(0xFF001E30)),
            (fill: const Color(0xFF004B70), ink: const Color(0xFFC9E6FF)),
          ),
        ]) {
      test('keep the $description in its palette colors across schemes', () {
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
          // Match the activity sheet: older timestamps include the year,
          // so the response can wrap beyond one phone screen.
          await pumpSemanticColorSurface(
            tester,
            variant,
            TenturaSheetBody(child: activity),
          );
          expect(find.text(label), findsOneWidget);
          final marker = find.byIcon(Icons.reply_rounded);
          expect(marker, findsOneWidget);
          observed.add(tester.widget<Icon>(marker).color);
          expect(tester.takeException(), isNull);
        }
      }

      expect(observed, const [
        Color(0xFF006493),
        Color(0xFF006493),
        Color(0xFF8DCDFF),
        Color(0xFF8DCDFF),
      ]);
      expectNoSemanticColorSentinel(find.byType(BeaconActivityList));
    });
  });
}
