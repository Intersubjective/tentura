import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/activity_list.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/semantic_color_test_theme.dart';

void main() {
  group('Semantic colors', () {
    const helper = Profile(id: 'helper', displayName: 'Олег');
    const author = Profile(id: 'author', displayName: 'Анна');
    final at = DateTime.utc(2026, 6, 30, 12);
    final beacon = Beacon(id: 'request', createdAt: at, updatedAt: at);
    final activity = BeaconActivityList(
      beacon: beacon,
      isAuthorView: true,
      timeline: [
        TimelineHelpOfferCreated(
          helpOfferer: helper,
          message: 'Помогу',
          createdAt: at,
        ),
        TimelineAuthorCoordinationResponse(
          author: author,
          helpOfferer: helper,
          response: CoordinationResponseType.useful,
          at: at.add(const Duration(minutes: 1)),
        ),
      ],
    );

    for (final (label, icon, lightColor, darkColor) in [
      ('help offer', Icons.handshake, 0xFF047857, 0xFF7DDB9E),
      ('useful reply', Icons.reply_rounded, 0xFF006493, 0xFF8DCDFF),
    ]) {
      testWidgets(
        'keep the timeline $label icon stable across scheme changes',
        (
          tester,
        ) async {
          await usePhoneSurface(tester);
          final l10n = lookupL10n(const Locale('ru'));
          final observed = <Color?>[];
          for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
            for (final variant in [theme, withRemappedSemanticColors(theme)]) {
              await pumpSemanticColorSurface(
                tester,
                variant,
                TenturaSheetBody(child: activity),
              );
              expect(
                find.text(l10n.timelineHelpOffered('Олег')),
                findsOneWidget,
              );
              final marker = find.byIcon(icon);
              expect(marker, findsOneWidget);
              observed.add(tester.widget<Icon>(marker).color);
              expect(tester.takeException(), isNull);
            }
          }
          expect(observed, [
            Color(lightColor),
            Color(lightColor),
            Color(darkColor),
            Color(darkColor),
          ]);
          expectNoSemanticColorSentinel(find.byType(BeaconActivityList));
        },
      );
    }
  });
}
