import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_pinned_fact_visibility_mark.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';

import '../../support/remote_wire_harness.dart';
import 'beacon_view_screen_harness.dart';
import 'pinned_facts_carousel_fixtures.dart';
import 'request_offer_attention_panel_wire_test.dart'
    show RequestOfferWire, withRequestOfferWire;

const _operation = 'BeaconFactCardList';
const _fileFact = 'The gate plan is attached';
const _imageFact = 'This photo shows the entrance';

class _GateFactsWire extends RequestOfferWire {
  _GateFactsWire() : super(hasOffer: false);

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    if (request.operationName != _operation) return super.respond(request);
    return {
      '__typename': 'query_root',
      _operation: [
        for (final (index, text) in [_fileFact, _imageFact].indexed)
          {
            '__typename': 'v2_BeaconFactCardRow',
            'id': 'Fgate000000$index',
            'beaconId': request.variables['beaconId'],
            'factText': text,
            'visibility': index == 0
                ? BeaconFactCardVisibilityBits.public
                : BeaconFactCardVisibilityBits.room,
            'status': BeaconFactCardStatusBits.active,
            'pinnedBy': author.id,
            'pinnedByTitle': author.displayName,
            'createdAt': DateTime.utc(2026, 8, 14 - index).toIso8601String(),
            'revisionSeq': 1,
            'otherEditorCount': 0,
            'historyTruncated': false,
            'savedByMe': false,
            'attachmentsJson': jsonEncode([
              {
                'id': 'Agate000000$index',
                'position': 0,
                'sizeBytes': 4096,
                'kind': index == 0
                    ? BeaconRoomMessageAttachmentKind.file
                    : BeaconRoomMessageAttachmentKind.image,
                'mime': index == 0 ? 'application/pdf' : 'image/png',
                if (index == 0) 'fileName': 'gate-plan.pdf',
                if (index == 1) ...{
                  'imageId': 'Igate0000001',
                  'imageAuthorId': author.id,
                  'width': 640,
                  'height': 480,
                },
              },
            ]),
          },
      ],
    };
  }
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'server facts display their own text, visibility and attachments on Overview',
    (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = carouselDesktop;
      addTearDown(tester.view.reset);
      final wire = _GateFactsWire();
      await withRequestOfferWire(
        tester,
        wire,
        size: carouselDesktop,
        readFactsFromWire: true,
        (cubit, _) async {
          expect(wire.requestsFor(_operation), isNotEmpty);
          expect(cubit.state.factCards.map((fact) => fact.factText), [
            _fileFact,
            _imageFact,
          ]);
          expect(
            cubit.state.factCards.map((fact) => fact.attachments.single.mime),
            [
              'application/pdf',
              'image/png',
            ],
          );
          expect(tester.takeException(), isNull);
          await revealCarousel(tester);
          expect(carouselCards, findsNWidgets(2));
          final overview = find.byType(BeaconNowSurface);
          final file = factCardWithText(overview, _fileFact);
          final photo = factCardWithText(overview, _imageFact);
          for (final (card, text, label, attachment) in [
            (
              file,
              _fileFact,
              factL10n.beaconRoomFactCardVisibilityPublic,
              find.byIcon(Icons.insert_drive_file_outlined),
            ),
            (
              photo,
              _imageFact,
              factL10n.beaconRoomFactCardVisibilityChat,
              find.byType(TenturaPhoto),
            ),
          ]) {
            expect(card.hitTestable(), findsOneWidget);
            expect(
              insideFactSurface(card, find.text(text, findRichText: true)),
              findsOneWidget,
            );
            final mark = insideFactSurface(
              card,
              find.byType(RoomPinnedFactVisibilityMark),
            );
            expect(
              insideFactSurface(mark, find.text(label, findRichText: true)),
              findsOneWidget,
            );
            expect(insideFactSurface(card, attachment), findsOneWidget);
          }
          await tester.tap(photo);
          await tester.pumpAndSettle();
          expectCardInFactsSheet(tester, _imageFact);
        },
      );
    },
  );
}
