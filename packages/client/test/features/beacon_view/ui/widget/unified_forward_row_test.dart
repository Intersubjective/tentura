import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/semantic_color_test_theme.dart';

void main() {
  group('Semantic colors', () {
    testWidgets('keep an outgoing forward’s help-offered icon green', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const sender = Profile(id: 'sender', displayName: 'Анна');
      const recipient = Profile(id: 'recipient', displayName: 'Олег');
      final row = UnifiedForwardRow.outgoing(
        edge: ForwardEdge(
          id: 'forward',
          beaconId: 'request',
          sender: sender,
          recipient: recipient,
          note: '',
          createdAt: DateTime.utc(2026, 6, 30, 12),
        ),
        viewerUserId: sender.id,
        helpOffered: {recipient.id},
        watching: const {},
        onward: const {},
      );

      final label = lookupL10n(const Locale('ru')).forwardReactionHelpOffered;
      final observed = <Color?>[];
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        for (final variant in [theme, withRemappedSemanticColors(theme)]) {
          await pumpSemanticColorSurface(tester, variant, row);
          expect(find.text(label), findsOneWidget);
          final avatars = tester.widgetList<TenturaAvatar>(
            find.byType(TenturaAvatar),
          );
          expect(
            avatars.where((avatar) => avatar.isSelf).map((a) => a.profile),
            [
              sender,
            ],
          );
          final marker = find.byIcon(Icons.check_circle_outline);
          expect(marker, findsOneWidget);
          observed.add(tester.widget<Icon>(marker).color);
          expect(tester.takeException(), isNull);
        }
      }
      expect(observed, const [
        Color(0xFF047857),
        Color(0xFF047857),
        Color(0xFF7DDB9E),
        Color(0xFF7DDB9E),
      ]);
      expectNoSemanticColorSentinel(find.byType(UnifiedForwardRow));
    });
  });
}
