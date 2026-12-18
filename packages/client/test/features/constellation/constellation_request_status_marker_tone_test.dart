import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_request_status_marker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

void main() {
  for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
    testWidgets(
      'Request statuses keep their own tones in ${theme.brightness.name}',
      (
        tester,
      ) async {
        // The stock palettes alias info to primary. Separate the roles so the
        // wrapping-up marker cannot accidentally use an unrelated info tone.
        final tt = theme.extension<TenturaTokens>()!;
        final scheme = theme.colorScheme;
        const statuses = BeaconStatus.values;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.copyWith(
              extensions: [
                ...theme.extensions.values.where((e) => e is! TenturaTokens),
                tt.copyWith(info: tt.attention),
              ],
            ),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => Column(
                  children: [
                    for (final status in statuses)
                      Row(
                        key: ValueKey(status),
                        children: [
                          ConstellationRequestStatusMarker(
                            rawStatus: status.smallintValue,
                            isPinned: false,
                          ),
                          ConstellationMarkerBadge.status(
                            rawStatus: status.smallintValue,
                            l10n: L10n.of(context)!,
                            tt: context.tt,
                            scheme: Theme.of(context).colorScheme,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        final iconColors = <BeaconStatus, List<Color?>>{};
        final badgeColors = <Color?>[];
        for (final status in statuses) {
          final row = find.byKey(ValueKey(status));
          final icons = find.descendant(of: row, matching: find.byType(Icon));
          final decorations = find.descendant(
            of: row,
            matching: find.byType(DecoratedBox),
          );
          expect(row, findsOneWidget);
          if (status == BeaconStatus.deleted) {
            expect(icons, findsNothing, reason: 'Deleted has no status glyph');
            expect(
              decorations,
              findsNothing,
              reason: 'Deleted has no map badge',
            );
            continue;
          }
          expect(icons, findsNWidgets(2), reason: 'Both markers for $status');
          iconColors[status] = tester
              .widgetList<Icon>(icons)
              .map((icon) => icon.color)
              .toList();
          for (final box in tester.widgetList<DecoratedBox>(decorations)) {
            final decoration = box.decoration as BoxDecoration;
            badgeColors
              ..add(decoration.color)
              ..add((decoration.border as Border?)?.top.color);
          }
        }
        expect(
          {
            'warn': iconColors[BeaconStatus.needsMoreHelp],
            'good': iconColors[BeaconStatus.enoughHelp],
            'wrapping up': iconColors[BeaconStatus.reviewOpen],
            'attention used': [
              ...iconColors.values.expand((colors) => colors),
              ...badgeColors,
            ].contains(tt.attention),
          },
          {
            'warn': [tt.warn, tt.warn],
            'good': [tt.good, tt.good],
            'wrapping up': [scheme.primary, scheme.primary],
            'attention used': false,
          },
        );
      },
    );
  }
}
