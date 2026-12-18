import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';

import '../post_view/post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import 'room_cubit_fakes.dart';
import 'support/post_collage_fixture.dart';
import 'support/room_hint_wire_harness.dart';

const _wireRootId = 'Mtrailroot01';
const _rootBody = 'Five photos from the trail';
const _beaconDescription = 'Older text in the Post summary';
final _postedAt = DateTime.utc(2026, 11, 13, 12);

Map<String, dynamic> _beaconRow() => {
  '__typename': 'beacon',
  'id': postChatHarnessId,
  'kind': BeaconKind.post.value,
  'forward_policy': BeaconForwardPolicyValue.open.value,
  'post_lifetime_hours': 72,
  'title': '',
  'description': _beaconDescription,
  'needs': '',
  'tags': '',
  'status': BeaconStatus.open.smallintValue,
  'created_at': _postedAt.toIso8601String(),
  'updated_at': _postedAt.toIso8601String(),
  'cover_source': 0,
  'is_discoverable': false,
  'can_read_content': true,
  'post_root_message_id': _wireRootId,
  'post_draft_attachments': <Object>[],
  'beacon_images': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'admitted_helpers': <Object>[],
  'author': {
    '__typename': 'user',
    'id': roomHintWireViewerId,
    'display_name': 'Maria',
    'description': '',
    'scores': <Object>[],
  },
  'help_offers_aggregate': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  },
  'unanswered_help_offers': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  },
  'admitted_helpers_aggregate': {
    '__typename': 'beacon_admitted_helper_aggregate',
    'aggregate': null,
  },
};

Map<String, dynamic> _row(String id, String body, int minutes, int photos) => {
  ...roomHintWireMessageRow(
    id: id,
    authorId: roomHintWireViewerId,
    authorTitle: 'Maria',
    createdAt: _postedAt.add(Duration(minutes: minutes)).toIso8601String(),
    body: body,
  ),
  'beaconId': postChatHarnessId,
  'attachmentsJson': jsonEncode([
    for (var index = 0; index < photos; index++)
      {
        'id': '$id-a$index',
        'kind': BeaconRoomMessageAttachmentKind.image,
        'position': index,
        'mime': 'image/jpeg',
        'fileName': 'Trail photo $index.jpg',
        'sizeBytes': 2400,
        'imageId': '$id-photo-$index',
        'imageAuthorId': roomHintWireViewerId,
        'width': 400,
        'height': 300,
      },
  ]),
};

void main() {
  testWidgets(
    'a Post uses the server-designated opening message for its five-photo header',
    (
      tester,
    ) async {
      final server = RoomHintWireServer()
        ..postBeaconRow = _beaconRow()
        ..messageRows = [
          // Neither the first message nor the harness's default root is the
          // published opening message. Their photos must stay out of the header.
          _row(postChatHarnessRootId, 'A different contribution', -1, 1),
          _row(_wireRootId, _rootBody, 0, 5),
        ];
      final wire = (await tester.runAsync(
        () => RoomHintWire.start(server).timeout(const Duration(seconds: 5)),
      ))!;
      addTearDown(() => tester.runAsync(wire.close));
      final beacons = BeaconRepository(wire.remote, wire.realtime);
      addTearDown(beacons.dispose);
      final roomRepository = RoomOverRealHintWireRepository(wire.repository);
      addTearDown(roomRepository.dispose);
      final room = await pumpPostChatScreen(
        tester,
        facts: FakeBeaconFactCardRepository(),
        beaconRepository: beacons,
        roomRepository: roomRepository,
        size: const Size(390, 844),
      );
      await tester.pumpAndSettle();

      expect(
        server.queried,
        containsAll(['BeaconFetchById', 'RoomMessageList']),
      );
      expect(room.state.loadError, isNull);
      final loadedRoot = room.state.messages.singleWhere(
        (message) => message.id == _wireRootId,
      );
      expect(loadedRoot.attachments.map((photo) => photo.imageId), [
        for (var index = 0; index < 5; index++) '$_wireRootId-photo-$index',
      ]);
      final collapsed = find.byKey(const Key('PostRootPinCard.collapsed'));
      if (collapsed.evaluate().isNotEmpty) {
        await tester.tap(collapsed);
        await tester.pumpAndSettle();
      }
      final header = find.byType(PostRootPinCard);
      expect(header, findsOneWidget);
      expect(
        find.descendant(
          of: header,
          matching: find.textContaining(_rootBody, findRichText: true),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: header,
          matching: find.text(_beaconDescription, findRichText: true),
        ),
        findsNothing,
      );
      final collage = photoCollageIn(header);
      expect(collage, findsOneWidget);
      expect(photoCollageTiles(collage), findsNWidgets(3));
      expect(
        find.descendant(of: collage, matching: find.text('+2')),
        findsOneWidget,
      );
    },
  );
}
