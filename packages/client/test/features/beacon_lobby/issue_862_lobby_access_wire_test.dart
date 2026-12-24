// #862 real-path: lobby access refresh maps readOnlyReason from the wire.
// Open, ban and unban run through the same repository and wire harness.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_lobby/data/repository/beacon_lobby_repository.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';

import '../../support/remote_wire_harness.dart';

const _beaconId = 'B862';

Map<String, Map<String, Object?>> _openWire({
  required bool isAuthor,
  required bool canPost,
  String? readOnlyReason,
  List<Map<String, Object?>> banned = const [],
}) => {
  'BeaconLobby': {
    '__typename': 'query_root',
    'BeaconLobby': {
      '__typename': 'BeaconLobby',
      'beaconId': _beaconId,
      'lobbyId': 'Llobby',
      'isAuthor': isAuthor,
      'isHelper': false,
      'takesOffers': true,
      'authorId': 'Uauthor',
      'canPost': canPost,
      'readOnlyReason': readOnlyReason,
      'banned': banned,
    },
  },
};

void main() {
  test('BeaconLobbyAccess maps readOnlyReason cantHelp from GraphQL', () async {
    final sent = <WireSent>[];
    await withRemoteWire(
      {
        'BeaconLobbyAccess': {
          '__typename': 'query_root',
          'BeaconLobbyAccess': {
            '__typename': 'BeaconLobbyAccess',
            'beaconId': 'B862',
            'canRead': true,
            'canPost': false,
            'messageCount': 2,
            'unreadCount': 0,
            'readOnlyReason': 'cant_help',
            'isHelper': true,
            'takesOffers': true,
          },
        },
      },
      sent,
      (remote) async {
        final access = await BeaconLobbyRepository(remote).access('B862');
        expect(access.canPost, isFalse);
        expect(access.limitReason, BeaconLobbyLimitReason.cantHelp);
        expect(sent.single.operationName, 'BeaconLobbyAccess');
        expect(sent.single.variables['beaconId'], 'B862');
      },
    );
  });

  for (final (label, isAuthor, canPost, reason, banned) in [
    (
      'author may post',
      true,
      true,
      null,
      <Map<String, Object?>>[],
    ),
    (
      'helper read-only declined',
      false,
      false,
      'declined',
      <Map<String, Object?>>[],
    ),
    (
      'author with one removal',
      true,
      true,
      null,
      [
        {'userId': 'Unina', 'title': 'Nina'},
      ],
    ),
  ]) {
    test('BeaconLobby open maps $label from GraphQL', () async {
      final sent = <WireSent>[];
      await withRemoteWire(
        _openWire(
          isAuthor: isAuthor,
          canPost: canPost,
          readOnlyReason: reason,
          banned: banned,
        ),
        sent,
        (remote) async {
          final info = await BeaconLobbyRepository(remote).open(_beaconId);
          expect(sent.single.operationName, 'BeaconLobby');
          expect(sent.single.variables['beaconId'], _beaconId);
          expect(info.isAuthor, isAuthor);
          expect(info.canPost, canPost);
          expect(info.readOnlyReason, BeaconLobbyLimitReason.fromWire(reason));
          expect(info.authorId, 'Uauthor');
          expect(info.lobbyId, 'Llobby');
          if (banned.isEmpty) {
            expect(info.banned, isEmpty);
          } else {
            expect(info.banned.single.userId, 'Unina');
            expect(info.banned.single.name, 'Nina');
          }
        },
      );
    });
  }

  for (final op in ['BeaconLobbyBan', 'BeaconLobbyUnban']) {
    test('$op sends beacon and user ids on the wire', () async {
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          op: {'__typename': 'mutation_root', op: true},
        },
        sent,
        (remote) async {
          final repo = BeaconLobbyRepository(remote);
          if (op == 'BeaconLobbyBan') {
            await repo.ban(beaconId: _beaconId, userId: 'Unina');
          } else {
            await repo.unban(beaconId: _beaconId, userId: 'Unina');
          }
          expect(sent.single.operationName, op);
          expect(sent.single.variables['beaconId'], _beaconId);
          expect(sent.single.variables['userId'], 'Unina');
        },
      );
    });
  }
}
