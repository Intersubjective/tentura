import 'dart:async';

import 'package:test/test.dart';

import 'package:tentura_server/domain/port/beacon_room_co_participant_lookup_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../../support/in_memory_presence_repository.dart';
import 'presence_watch_socket.dart';

Future<List<String>> filterPresenceWatchPeers({
  required VoteUserFriendshipLookupPort friendshipLookup,
  required BeaconRoomCoParticipantLookupPort coParticipantLookup,
  required String viewerId,
  required List<String> requested,
}) async {
  final socket = await PresenceSocket.open(
    viewerId,
    InMemoryPresenceRepository(),
    friendshipLookup,
    coParticipantLookup,
  );
  final events = await socket.watch(requested);
  return events.map((e) => e.$1).toList();
}

void main() {
  const viewerId = 'Ua00000000001';

  test(
    'the watch limit keeps the first 1000 distinct peers and drops overflow from live delivery',
    () async {
      // Reverse order so sorting before truncation would drop the wrong id.
      final ids = List.generate(
        1001,
        (i) => 'Ub${(1001 - i).toRadixString(16).padLeft(11, '0')}',
      );
      final presence = InMemoryPresenceRepository();
      final expected = <PresenceEvent>[];
      for (final (index, id) in ids.indexed) {
        final status = index.isEven
            ? UserPresenceStatus.online
            : UserPresenceStatus.offline;
        final seen = DateTime.utc(2026, 12).add(Duration(seconds: index));
        await presence.update(id, status: status, lastSeenAt: seen);
        if (index < 1000) expected.add((id, status.name, seen));
      }
      final socket = await PresenceSocket.open(
        viewerId,
        presence,
        _FakeFriendshipLookup(ids.toSet()),
        _FakeCoParticipantLookup(ids.toSet()),
      );
      final first = ids.take(1000).toList();
      final atLimit = await socket.watch(first);
      expect(atLimit, unorderedEquals(expected));
      final over = await socket.watch(ids);
      final live = await socket.goOffline(ids.last);
      final repeated = await socket.watch([ids.first, ids.first, ...ids]);
      expect(over.length, 1000);
      expect(over, unorderedEquals(expected));
      expect(live, isEmpty);
      expect(repeated, unorderedEquals(expected));
    },
  );

  test(
    'a late refusal does not end a subscription made while it was read',
    () async {
      const peer = 'Ub00000000001';
      final presence = InMemoryPresenceRepository();
      final socket = await PresenceSocket.open(
        viewerId,
        presence,
        _FakeFriendshipLookup({peer}),
        _FakeCoParticipantLookup({}),
      );
      await socket.watch([peer]);
      final refusal = presence.refusal = Completer();
      final change = socket.goOffline(peer);
      await pumpEventQueue();
      // Access is back, and the viewer subscribes again.
      presence.refusal = null;
      await socket.watch([peer]);
      refusal.complete({(viewerId, peer)});
      expect((await change).map((e) => e.$1), [peer]);
      expect((await socket.goOffline(peer)).map((e) => e.$1), [peer]);

      // Without a new subscription the same refusal still ends the watch.
      presence.refusal = Completer()..complete({(viewerId, peer)});
      expect(await socket.goOffline(peer), isEmpty);
    },
  );

  group('presence watch peer filter', () {
    test('allows union of friends and co-participants', () async {
      final friendship = _FakeFriendshipLookup({'Ufriend'});
      final coParticipant = _FakeCoParticipantLookup({'Uroommate'});
      final requested = ['Ufriend', 'Uroommate', 'Ustranger'];

      final allowed = await filterPresenceWatchPeers(
        friendshipLookup: friendship,
        coParticipantLookup: coParticipant,
        viewerId: viewerId,
        requested: requested,
      );

      expect(allowed, ['Ufriend', 'Uroommate']);
    });

    test('deduplicates when peer is both friend and co-participant', () async {
      final friendship = _FakeFriendshipLookup({'Uboth'});
      final coParticipant = _FakeCoParticipantLookup({'Uboth'});
      final requested = ['Uboth'];

      final allowed = await filterPresenceWatchPeers(
        friendshipLookup: friendship,
        coParticipantLookup: coParticipant,
        viewerId: viewerId,
        requested: requested,
      );

      expect(allowed, ['Uboth']);
    });

    test('returns empty when neither gate allows anyone', () async {
      final allowed = await filterPresenceWatchPeers(
        friendshipLookup: _FakeFriendshipLookup({}),
        coParticipantLookup: _FakeCoParticipantLookup({}),
        viewerId: viewerId,
        requested: ['Ustranger'],
      );

      expect(allowed, isEmpty);
    });
  });
}

final class _FakeFriendshipLookup implements VoteUserFriendshipLookupPort {
  _FakeFriendshipLookup(this._allowed);

  final Set<String> _allowed;

  @override
  Future<({Set<String> viewerTrusts, Set<String> trustsViewer})>
  directionalPositiveTrustPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) async => (
    viewerTrusts: _allowed.intersection(peerIds.toSet()),
    trustsViewer: _allowed.intersection(peerIds.toSet()),
  );

  @override
  Future<Set<String>> reciprocalPositivePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) async => _allowed.intersection(peerIds.toSet());

  @override
  Future<bool> isReciprocalSubscribe({
    required String viewerId,
    required String peerId,
  }) async => _allowed.contains(peerId);

  @override
  Future<bool> isSubscribedTo({
    required String viewerId,
    required String peerId,
  }) async => _allowed.contains(peerId);
}

final class _FakeCoParticipantLookup
    implements BeaconRoomCoParticipantLookupPort {
  _FakeCoParticipantLookup(this._allowed);

  final Set<String> _allowed;

  @override
  Future<Set<String>> coParticipantPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) async => _allowed.intersection(peerIds.toSet());

  @override
  Future<Set<String>> roomMemberUserIds({required String beaconId}) async => {};
}
