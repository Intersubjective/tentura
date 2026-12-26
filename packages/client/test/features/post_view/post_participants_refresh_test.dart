import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';

import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/room_hint_wire_harness.dart';
import 'post_chat_without_facts_strip_test.dart'
    show postChatHarnessId, postChatHarnessRootId, pumpPostChatScreen;
import 'support/post_details_harness.dart';

const _author = Profile(id: roomHintWireViewerId, displayName: 'Alex');
const _recipient = Profile(id: 'Urecipient01', displayName: 'Dana');
const _otherRecipient = Profile(id: 'Urecipient02', displayName: 'Rita');
const _createdAt = '2026-11-13T10:00:00.000Z';

Map<String, dynamic> _wireParticipants({required bool opened}) {
  Map<String, Object?> row(Profile profile, int role, bool opened) => {
    'id': 'P${profile.id}',
    'beaconId': postChatHarnessId,
    'userId': profile.id,
    'userTitle': profile.displayName,
    'userHasPicture': false,
    'userPicHeight': 0,
    'userPicWidth': 0,
    'userBlurHash': '',
    'userImageId': '',
    'role': role,
    'status': 0,
    'roomAccess': RoomAccessBits.admitted,
    'opened': opened,
    'lastSeenRoomAt': opened ? _createdAt : null,
    'createdAt': _createdAt,
    'updatedAt': _createdAt,
  };
  return {
    'data': {
      'BeaconParticipantList': [
        row(_author, BeaconParticipantRoleBits.author, true),
        row(_recipient, BeaconParticipantRoleBits.addressee, opened),
        row(_otherRecipient, BeaconParticipantRoleBits.addressee, false),
      ],
    },
  };
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 80 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(AppBar),
      matching: find.byIcon(Icons.more_vert),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Post details'));
  await tester.pumpAndSettle();
  expect(find.byType(PostInfoSheet), findsOneWidget);
}

void main() {
  testWidgets(
    'Post Details: first-open updates a recipient in place and reopening uses the refreshed participants',
    (tester) async {
      final server = RoomHintWireServer()
        ..participantListResponse = _wireParticipants(opened: false)
        ..messageRows = [
          {
            ...roomHintWireMessageRow(
              id: postChatHarnessRootId,
              authorId: _author.id,
              authorTitle: _author.displayName,
              body: 'Tools for Saturday',
              createdAt: _createdAt,
            ),
            'beaconId': postChatHarnessId,
          },
        ];
      final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
      addTearDown(() => tester.runAsync(wire.close));
      final repository = RoomOverRealHintWireRepository(
        wire.repository,
        participantsOverWire: true,
      );
      addTearDown(repository.dispose);
      final room = await pumpPostChatScreen(
        tester,
        facts: FakeBeaconFactCardRepository(),
        roomRepository: repository,
        viewer: _author,
        size: const Size(390, 844),
      );
      await _pumpUntil(tester, () => room.state.participants.length == 3);
      expect(room.state.participants, hasLength(3));
      int reads() =>
          server.queried.where((q) => q == 'BeaconParticipantList').length;
      final beforeDetails = reads();
      await _open(tester);
      final sheet = tester.element(find.byType(PostInfoSheet));
      final bothUnopened = inPostDetails(find.text('Not opened yet · 2'));
      final oneUnopened = inPostDetails(find.text('Not opened yet · 1'));
      final inPost = inPostDetails(find.text('In the post · 2'));
      final recipient = inPostDetails(find.text(_recipient.displayName));
      final other = inPostDetails(find.text(_otherRecipient.displayName));
      expect(bothUnopened, findsOneWidget);
      expect(
        tester.getTopLeft(recipient).dy,
        greaterThan(tester.getBottomLeft(bothUnopened).dy),
      );
      expect(
        tester.getTopLeft(other).dy,
        greaterThan(tester.getBottomLeft(bothUnopened).dy),
      );

      void expectRefreshedGroups() {
        expect(bothUnopened, findsNothing);
        expect(oneUnopened, findsOneWidget);
        expect(inPost, findsOneWidget);
        expect(
          tester.getTopLeft(recipient).dy,
          greaterThan(tester.getBottomLeft(inPost).dy),
        );
        expect(
          tester.getBottomLeft(recipient).dy,
          lessThanOrEqualTo(tester.getTopLeft(oneUnopened).dy),
        );
        expect(
          tester.getTopLeft(other).dy,
          greaterThan(tester.getBottomLeft(oneUnopened).dy),
        );
      }

      await _pumpUntil(tester, () => reads() > beforeDetails);
      final refreshedOnOpen = reads() > beforeDetails;

      final delivered = <BeaconRoomInvalidation>[];
      final subscription = wire.repository.beaconRoomInvalidations.listen(
        delivered.add,
      );
      addTearDown(subscription.cancel);
      final readsBeforeHint = reads();
      server.participantListResponse = _wireParticipants(opened: true);
      await tester.runAsync(() async {
        // Same entity change the server emits on the recipient's first room read.
        wire.socket.frames.add(
          jsonEncode({
            'type': 'subscription',
            'path': 'entity_changes',
            'payload': {
              'entity': 'participant',
              'id': postChatHarnessId,
              'event': 'update',
              'actor_user_id': _recipient.id,
            },
          }),
        );
      });
      await _pumpUntil(tester, () => oneUnopened.evaluate().isNotEmpty);
      expect(
        delivered.where(
          (event) =>
              event.beaconId == postChatHarnessId &&
              event.entityType == BeaconRoomEntityType.participant,
        ),
        isNotEmpty,
      );
      expect(tester.element(find.byType(PostInfoSheet)), same(sheet));
      expect(
        reads(),
        greaterThan(readsBeforeHint),
        reason: 'first-open invalidation rereads the participant projection',
      );
      expectRefreshedGroups();
      expect(
        room.state.participants
            .singleWhere((p) => p.userId == _recipient.id)
            .opened,
        isTrue,
      );

      // Pop the current route rather than depending on the new Close control;
      // this case is about the participants shown the next time it opens.
      Navigator.of(sheet).pop();
      await tester.pumpAndSettle();
      await _open(tester);
      expect(tester.element(find.byType(PostInfoSheet)), isNot(same(sheet)));
      expectRefreshedGroups();
      expect(
        refreshedOnOpen,
        isTrue,
        reason:
            'opening Details fetches the latest participants, not only the room-load snapshot',
      );
    },
  );
}
