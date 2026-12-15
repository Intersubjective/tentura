import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_view_screen_harness.dart';
import 'help_offer_tile_anatomy_test_support.dart';
import 'request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, withRequestOfferWire;

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('an offer loaded from the server has a decision card in People', (
    tester,
  ) async {
    const offerer = 'Uofferer00001';
    final wire = RequestOfferWire();
    await withRequestOfferWire(tester, wire, (cubit, _) async {
      final peopleTab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
      await tester.ensureVisible(peopleTab);
      await tester.tap(peopleTab);
      await tester.pumpAndSettle();
      final people = find.byType(BeaconPeopleTabBody);
      final accept = inside(
        people,
        find.byKey(TestIds.key(TestIds.helpOfferAccept(offerer))),
      );
      final decline = inside(
        people,
        find.byKey(TestIds.key(TestIds.helpOfferDecline(offerer))),
      );
      final offer = find.ancestor(
        of: accept,
        matching: find.byType(HelpOfferTile),
      );
      final message = inside(
        offer,
        find.text('I can bring a ladder.', findRichText: true),
      );
      expect(
        inside(offer, find.text('Mila Chen', findRichText: true)),
        findsOneWidget,
      );
      expect(message, findsOneWidget);
      expect(inside(accept, find.text('Accept')), findsOneWidget);
      expect(inside(decline, find.text('Decline')), findsOneWidget);
      expect(tester.widget(accept), isA<FilledButton>());
      expect(tester.takeException(), isNull);
      expect(
        {
          'role field': inside(offer, find.text('Role')).evaluate().length,
          'empty role': inside(
            offer,
            find.text('No role yet'),
          ).evaluate().length,
          'message inset': find
              .ancestor(
                of: message,
                matching: inside(offer, find.byType(TenturaInsetBox)),
              )
              .evaluate()
              .length,
          'Accept colours': filledButtonColors(tester, accept),
          'outlined Decline': tester.widget(decline) is OutlinedButton,
        },
        {
          'role field': 0,
          'empty role': 0,
          'message inset': 1,
          'Accept colours': attentionButtonColors(tester.element(accept)),
          'outlined Decline': true,
        },
      );
    });
  });
}
