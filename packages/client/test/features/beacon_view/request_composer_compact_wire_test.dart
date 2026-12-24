import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/typography_expectations.dart';
import '../beacon_threads/support/compact_composer.dart';
import 'beacon_view_screen_harness.dart';
import 'request_composer_surface_expectations.dart';
import 'request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, pumpUntilRequestWireReady, withRequestOfferWire;
import 'request_phone_fixtures.dart';

// Reuse the wire harness's message-list transport, serving an ordinary
// discussion message rather than the offer scenario's baton.
class _PhotoRequestWire extends RequestOfferWire {
  _PhotoRequestWire() : super(hasOffer: false, baton: true);

  static const body = 'Встречаемся в пять';

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    final data = await super.respond(request);
    if (request.operationName == 'BeaconFetchById') {
      final beacon = data['beacon_by_pk'] as Map<String, dynamic>;
      beacon['beacon_images'] = [
        {
          '__typename': 'beacon_image',
          'image': {
            '__typename': 'image',
            'id': kRequestPhoto.id,
            'author_id': author.id,
            'hash': '',
            'width': 800,
            'height': 600,
            'created_at': beacon['created_at'],
          },
        },
      ];
    } else if (request.operationName == 'RoomMessageList') {
      ((data['RoomMessageList'] as List).single as Map<String, dynamic>)
        ..remove('batonDataJson')
        ..remove('semanticMarker')
        ..['body'] = body;
    }
    return data;
  }
}

void main() {
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);
  testWidgets(
    'a fetched photo Request leaves 70% for messages and one compact Russian input',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final wire = _PhotoRequestWire();
      await withRequestOfferWire(
        tester,
        wire,
        (cubit, _) async {
          expect(cubit.state.beacon.displayImages.single.id, kRequestPhoto.id);
          await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabRoom)));
          final message = find.descendant(
            of: find.byType(RoomMessageTile),
            matching: find.text(_PhotoRequestWire.body, findRichText: true),
          );
          await pumpUntilRequestWireReady(
            tester,
            () => message.evaluate().isNotEmpty,
            reason: 'The fetched discussion message reaches the chat',
          );
          await tester.pumpAndSettle();
          expect(wire.requestsFor('RoomMessageList'), isNotEmpty);
          expect(message, findsOneWidget);
          expectPhoneMessageSpace(tester);
          expectRequestHint(tester, locale);
          expectCompactBar(tester);
        },
        locale: locale,
        size: kPhoneSurface,
      );
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'the fetched Discussion composer blends into its ${brightness.name} pane card',
      (tester) async {
        final wire = _PhotoRequestWire();
        await withRequestOfferWire(
          tester,
          wire,
          (_, _) async {
            final message = find.descendant(
              of: find.byType(RoomMessageTile),
              matching: find.text(_PhotoRequestWire.body, findRichText: true),
            );
            final composer = find.byType(BeaconRoomComposer);
            await pumpUntilRequestWireReady(
              tester,
              () =>
                  message.evaluate().isNotEmpty &&
                  composer.evaluate().isNotEmpty,
              reason: 'The fetched message and the composer are in Discussion',
            );
            await tester.pumpAndSettle();
            expect(wire.requestsFor('RoomMessageList'), isNotEmpty);
            expect(message, findsOneWidget);
            final card = tester.element(
              find
                  .ancestor(
                    of: composer,
                    matching: find.byType(TenturaTechCard),
                  )
                  .first,
            );
            expect(Theme.of(card).brightness, brightness);
            expectComposerBackground(
              tester,
              host: card,
              background: card.tt.card,
              requireMatchingMaterial: true,
            );
          },
          size: kBeaconViewHarnessExpanded,
          brightness: brightness,
        );
      },
    );
  }
}
