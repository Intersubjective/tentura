import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/domain/entity/jwt_entity.dart';

import '../session/websocket_session_handler_base.dart';

base mixin WebsocketPathUserPresence on WebsocketSessionHandlerBase {
  static const maxPresenceWatchPeers = 1000;

  Future<void> onUserPresence(
    JwtEntity jwt,
    Map<String, dynamic> payload,
  ) async {
    final intent = payload['intent'];
    return switch (intent) {
      'set_status' => _onSetStatus(jwt, payload),
      _ => throw UnsupportedError('$intent is not supported!'),
    };
  }

  Future<void> _onSetStatus(JwtEntity jwt, Map<String, dynamic> payload) async {
    final rawStatus = payload['status'] as String?;
    final status = UserPresenceStatus.values.firstWhere(
      (e) => e.name == rawStatus,
      orElse: () =>
          throw FormatException('Unknown presence status: $rawStatus'),
    );
    await userPresenceCase.setStatus(
      userId: jwt.sub,
      status: status,
    );
    await broadcastPresenceForUser(jwt.sub);
  }

  /// One-time snapshot + watch list for peer presence; live updates via NOTIFY
  /// fan-out from [broadcastPresenceForUser].
  Future<void> onUserPresenceSubscription(
    WebSocketSession session,
    Map<String, dynamic> payload,
  ) async {
    switch (payload['intent']) {
      case 'watch_updates':
        final params = payload['params'];
        if (params is! Map<String, dynamic>) {
          throw const FormatException('Invalid params');
        }
        final raw = params['peer_ids'];
        final viewerId = getJwtBySession(session).sub;
        final requested = <String>{};
        if (raw is List) {
          for (final id in raw.whereType<String>()) {
            if (id.isEmpty) continue;
            requested.add(id);
            if (requested.length == maxPresenceWatchPeers) break;
          }
        }
        requested.remove(viewerId);
        final friends = await friendshipLookup.reciprocalPositivePeerIds(
          viewerId: viewerId,
          peerIds: requested,
        );
        final coParticipants = await coParticipantLookup.coParticipantPeerIds(
          viewerId: viewerId,
          peerIds: requested,
        );
        final peerIds = await userPresenceCase.watchablePeerIds(
          viewerId: viewerId,
          requested: requested,
          friendsAndParticipants: {...friends, ...coParticipants},
        );
        await sendPresenceSnapshotForPeers(session, peerIds);

      default:
        throw UnsupportedError(
          '${payload['intent']} is not supported!',
        );
    }
  }
}
