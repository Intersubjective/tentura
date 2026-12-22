import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/domain/entity/user_presence_entity.dart';

abstract class UserPresenceRepositoryPort {
  Future<UserPresenceEntity?> get(String userId);

  Future<void> update(
    String userId, {
    DateTime? lastSeenAt,
    DateTime? lastNotifiedAt,
    UserPresenceStatus? status,
  });
}

/// Set reads used by presence watchers, separate from the single-user
/// lifecycle and notification operations.
abstract interface class UserPresenceBatchPort
    implements UserPresenceRepositoryPort {
  /// Add Field content peers to the friend/chat grants and apply hiding
  /// to every grant, including peers without a stored presence row.
  Future<Set<String>> watchablePeerIds({
    required String viewerId,
    required Set<String> requested,
    required Set<String> friendsAndParticipants,
  });

  /// The (viewer, peer) pairs among [watches] that a block now hides, in
  /// either direction.
  Future<Set<(String, String)>> hiddenWatches(Set<(String, String)> watches);

  Future<Map<String, UserPresenceEntity>> getMany(List<String> userIds);
}
