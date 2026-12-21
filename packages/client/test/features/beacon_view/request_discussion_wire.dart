import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../beacon_threads/support/room_hint_wire_harness.dart';
import 'beacon_view_screen_harness.dart';
import 'request_offer_attention_panel_wire_test.dart' as detail;
import 'request_phone_fixtures.dart';
import 'request_reading_finders.dart';

const challengeTitle = 'Челлендж: стартап за 15 минут';

/// Use the existing Request reads, but serve the full room snapshot too.
/// The test never supplies a RoomMessage or seeds a list in the client.
class DiscussionWire extends detail.RequestOfferWire {
  DiscussionWire() : super(hasOffer: false);

  late String _id;
  late TestRealtimeSyncPort realtime;
  int _count = 24;
  final _ownMessages = <int, String>{};
  String get newest => 'Mchallenge$_count';
  String get oldest => 'Mchallenge1';

  void postWhileHidden() {
    _count++;
    realtime.emitChange(
      RealtimeEntityChange(
        kind: RealtimeEntityKind.roomMessage,
        aggregateId: _id,
        childId: newest,
        operation: RealtimeOperation.insert,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> respond(WireSent request) async {
    final op = request.operationName;
    switch (op) {
      case 'BeaconFetchById':
        final data = await super.respond(request);
        final beacon = data['beacon_by_pk'] as Map<String, dynamic>;
        _id = beacon['id'] as String;
        beacon['title'] = challengeTitle;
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
        return data;
      case 'RoomMessageCreate':
        _ownMessages[++_count] = request.variables['body'] as String;
        return {
          '__typename': 'mutation_root',
          op: {'__typename': 'v2_RoomMessageCreatePayload', 'id': newest},
        };
      case 'RoomMessageList':
        return {
          '__typename': 'query_root',
          op: [
            for (var i = 1; i <= _count; i++)
              roomHintWireMessageRow(
                id: 'Mchallenge$i',
                authorId: _ownMessages.containsKey(i)
                    ? viewer.id
                    : 'Uhelper000001',
                authorTitle: _ownMessages.containsKey(i)
                    ? viewer.displayName
                    : 'Мария',
                body: _ownMessages[i] ?? 'Идея проекта $i',
                // The initial history is read. Only the hidden arrival is new.
                createdAt: kBeaconViewHarnessSeenAt
                    .add(Duration(minutes: i - 24))
                    .toIso8601String(),
              )..['beaconId'] = _id,
          ],
        };
      case 'BeaconParticipantList':
      case 'BeaconRoomReadWatermarks':
        return {'__typename': 'query_root', op: <Object>[]};
      case 'BeaconRoomStateGet':
        return {
          '__typename': 'query_root',
          op: {
            '__typename': 'v2_BeaconRoomStateRow',
            'beaconId': _id,
            'currentLine': '',
            'currentLineRevision': 0,
            'updatedBy': author.id,
            'updatedAt': kBeaconViewHarnessSeenAt.toIso8601String(),
          },
        };
      case 'MarkThreadSeen':
        return {
          '__typename': 'mutation_root',
          op: {
            '__typename': 'v2_BeaconRoomSeenResult',
            'beaconId': _id,
            'seenAt': request.variables['readThroughAt'],
          },
        };
      default:
        return super.respond(request);
    }
  }
}

Future<void> withPhotoDiscussion(
  WidgetTester tester,
  Size size,
  Locale locale,
  Future<void> Function(DiscussionWire wire) check,
) async {
  final wire = DiscussionWire();
  try {
    await detail.withRequestOfferWire(
      tester,
      wire,
      (cubit, _) async {
        expect(cubit.state.beacon.images.single.id, kRequestPhoto.id);
        expect(cubit.state.beacon.title, challengeTitle);
        // An idle frame on Chrome need not mean that Ferry has finished
        // loading the room. Wait for the gate, not for a particular scroll
        // position or a successful visibility assertion.
        await detail.pumpUntilRequestWireReady(
          tester,
          () => discussion.evaluate().isNotEmpty,
          reason:
              'The Request must reveal Discussion after its first read. '
              'Reads: ${wire.sent.map((row) => row.operationName).join(', ')}; '
              'visible: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).take(10)}',
        );
        await tester.pumpAndSettle();
        expect(
          wire.requestsFor('RoomMessageList').first.variables['beaconId'],
          wire._id,
        );
        expect(discussion, findsOneWidget);
        await check(wire);
      },
      size: size,
      locale: locale,
      discussionOnOpen: (port) => wire.realtime = port,
    );
  } finally {
    // Ferry schedules a zero-delay controller cleanup when the link closes.
    await tester.pump(Duration.zero);
  }
}
