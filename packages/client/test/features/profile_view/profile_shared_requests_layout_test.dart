import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/profile_shared_requests_wire.dart';
import '../../support/profile_view_fixture.dart';

const _note =
    'Лестница находится рядом с боковым входом. Позвоните заранее, '
    'если понадобится помощь с доставкой.';
const _locale = Locale('ru');

void main() {
  for (final size in [
    kPhoneSurface,
    const Size(390, 844),
    const Size(1440, 900),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'the complete Russian shared Requests and network layout fits '
        '${size.width.toInt()}×${size.height.toInt()} in ${brightness.name}',
        (tester) async {
          await pumpOtherProfile(
            tester,
            size: size,
            brightness: brightness,
            locale: _locale,
            textScale: 1.3,
            withSharedRequests: true,
            note: _note,
          );
          final l10n = lookupL10n(_locale);
          expect(find.text(l10n.availabilityLimitedTitle), findsOneWidget);
          final mutual = find.byType(MutualFriendsButton);
          final network = find.byType(ProfileViewNetworkGroup);
          final names = find.descendant(
            of: mutual,
            matching: find.byWidgetPredicate((widget) {
              if (widget is! Text) return false;
              final copy = widget.data ?? widget.textSpan?.toPlainText() ?? '';
              return mutualTrustNames.every(copy.contains);
            }),
          );
          final namesToSee = <String, Finder>{
            'working together': find.text(sharedTogetherTitle),
            'forwarded Request': find.text(sharedForwardedTitle),
            'forward note': find.text(_note),
            'mutual trust names': names,
            'Network group': network,
          };
          double? mutualY;
          double? networkY;
          // Build all parts of the real screen, even lazy slivers below the
          // viewport or in the separate desktop supporting pane.
          final panes = tester
              .stateList<ScrollableState>(
                find.descendant(
                  of: find.byType(TenturaSupportingPaneLayout),
                  matching: find.byType(Scrollable),
                ),
              )
              .toList();
          expect(panes, isNotEmpty);
          for (final pane in panes) {
            for (var step = 0; step < 20; step++) {
              expect(tester.takeException(), isNull);
              namesToSee.removeWhere(
                (_, finder) => finder.evaluate().isNotEmpty,
              );
              if (size.width < 600) {
                if (mutualY == null && mutual.evaluate().isNotEmpty) {
                  mutualY = tester.getTopLeft(mutual).dy + pane.position.pixels;
                }
                if (networkY == null && network.evaluate().isNotEmpty) {
                  networkY =
                      tester.getTopLeft(network).dy + pane.position.pixels;
                }
                expect(
                  find.descendant(of: network, matching: mutual),
                  findsNothing,
                );
              }
              final position = pane.position;
              if (position.pixels >= position.maxScrollExtent) break;
              position.jumpTo(
                (position.pixels + size.height / 2)
                    .clamp(0, position.maxScrollExtent)
                    .toDouble(),
              );
              await tester.pumpAndSettle();
            }
          }
          expect(
            namesToSee.keys,
            isEmpty,
            reason: 'exercise the populated cards, not an empty profile',
          );
          if (size.width < 600) {
            expect(mutualY, isNotNull);
            expect(networkY, isNotNull);
            expect(mutualY, lessThan(networkY!));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
