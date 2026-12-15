import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_view_screen_harness.dart';
import 'request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, pumpUntilRequestWireReady, withRequestOfferWire;

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);
  group('Personal Overview hints and People counts', () {
    Finder inside(Finder parent, Finder child) =>
        find.descendant(of: parent, matching: child);
    Finder getPeopleBadge() => inside(
      find.byKey(TestIds.key(TestIds.beaconTabPeople)),
      find.byType(TenturaCountBadge),
    );
    Finder youLine(L10n l10n) => find.byWidgetPredicate(
      (widget) =>
          widget is TenturaListRow &&
          widget.semanticsLabel == l10n.beaconHudYouLabel,
      description: 'the reader’s YOU row',
    );
    for (final (locale, copy) in [
      (const Locale('en'), RegExp(r'\b1 backup offer\b')),
      (
        const Locale('ru'),
        RegExp(r'\b1[ \u00a0]+(?:запасной|резервный) отклик(?![а-я])'),
      ),
    ]) {
      testWidgets(
        'one eligible backup offer is named in YOU and counted in People (${locale.languageCode})',
        (tester) async {
          final wire = RequestOfferWire(backup: true);
          await withRequestOfferWire(tester, wire, (cubit, _) async {
            final offer = cubit.state.helpOffers.single;
            expect(offer.isBackup, isTrue);
            expect(cubit.state.pendingBackupOfferers, {offer.user.id});
            expect(tester.takeException(), isNull);
            expect(
              {
                'YOU hint': inside(
                  youLine(lookupL10n(locale)),
                  find.textContaining(copy, findRichText: true),
                ).evaluate().length,
                'People badge': inside(
                  getPeopleBadge(),
                  find.text('1'),
                ).evaluate().length,
              },
              {'YOU hint': 1, 'People badge': 1},
            );
          }, locale: locale);
        },
      );
    }

    testWidgets(
      'an unanswered baton addressed to the reader adds a YOU hint but no obligation or badge',
      (tester) async {
        final wire = RequestOfferWire(asSteward: true, baton: true);
        await withRequestOfferWire(
          tester,
          wire,
          (cubit, _) async {
            List<String?> badgeLabels() => tester
                .widgetList<Text>(
                  inside(getPeopleBadge(), find.byType(Text)),
                )
                .map((text) => text.data)
                .toList();
            final before = badgeLabels();
            expect(before, isEmpty);
            expect(wire.requestsFor('RoomMessageList'), isEmpty);
            await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabRoom)));
            await pumpUntilRequestWireReady(
              tester,
              () => find
                  .text('Can you collect the ladder?')
                  .evaluate()
                  .isNotEmpty,
              reason: 'The reader received the outstanding baton in Discussion',
            );
            expect(
              wire
                  .requestsFor('RoomMessageList')
                  .map((read) => read.variables['beaconId']),
              contains(cubit.state.beacon.id),
            );
            final baton = tester
                .widget<RoomBatonCard>(find.byType(RoomBatonCard))
                .baton;
            expect(
              baton,
              isA<RoomBatonCandidateData>().having(
                (ask) => ask.myResponse,
                'the reader’s response',
                RoomBatonResponse.waiting,
              ),
            );
            await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabNow)));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            final overview = find.byType(BeaconNowSurface);
            expect(overview, findsOneWidget);
            expect(
              inside(overview, find.textContaining(RegExp(r'^(Done|Got it)$'))),
              findsNothing,
            );
            expect(badgeLabels(), before);
            expect(
              inside(
                youLine(lookupL10n(const Locale('en'))),
                find.textContaining(
                  '1 ask in the discussion',
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
          },
        );
      },
    );
  });
}
