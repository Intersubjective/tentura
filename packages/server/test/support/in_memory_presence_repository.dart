import 'dart:async';

import 'package:tentura_root/domain/enums.dart';
import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';

import 'presence_batch.dart';

final class InMemoryPresenceRepository
    with RecordingPresenceBatches
    implements UserPresenceRepositoryPort {
  InMemoryPresenceRepository() : statuses = {}, _lastSeen = {};

  /// A different worker sees the same rows but records its own read calls.
  InMemoryPresenceRepository.sharing(InMemoryPresenceRepository other)
    : statuses = other.statuses,
      _lastSeen = other._lastSeen;

  final Map<String, UserPresenceStatus> statuses;
  final Map<String, DateTime> _lastSeen;

  /// Writes started but not yet landed, see [holdNextWrite].
  int heldWrites = 0;
  UserPresenceStatus? _holdStatus;
  Completer<void>? _hold;

  /// Delays the next write of [status] until the returned completer
  /// completes, like a pooled DB write that lands after a later one.
  Completer<void> holdNextWrite(UserPresenceStatus status) {
    _holdStatus = status;
    return _hold = Completer<void>();
  }

  /// When set, a visibility read answers with these hidden pairs, once they
  /// are known.
  Completer<Set<(String, String)>>? refusal;

  @override
  Future<Set<(String, String)>> hiddenWatches(
    Set<(String, String)> watches,
  ) async => await refusal?.future ?? const {};

  final singleReads = <String>[];
  int get readCount => singleReads.length + batches.length;

  void resetReads() {
    singleReads.clear();
    batches.clear();
  }

  @override
  Future<UserPresenceEntity?> get(String userId) async {
    singleReads.add(userId);
    return stored(userId);
  }

  @override
  UserPresenceEntity? stored(String userId) {
    final status = statuses[userId];
    if (status == null) return null;
    return UserPresenceEntity(
      userId: userId,
      status: status,
      lastSeenAt: _lastSeen[userId]!,
      lastNotifiedAt: DateTime.fromMillisecondsSinceEpoch(0),
      offlineAfterDelay: const Duration(seconds: 30),
    );
  }

  @override
  Future<void> update(
    String userId, {
    DateTime? lastSeenAt,
    DateTime? lastNotifiedAt,
    UserPresenceStatus? status,
  }) async {
    final hold = _hold;
    if (hold != null && status == _holdStatus) {
      _hold = null;
      _holdStatus = null;
      heldWrites++;
      await hold.future;
      heldWrites--;
    }
    if (status != null) statuses[userId] = status;
    _lastSeen[userId] = lastSeenAt ?? _lastSeen[userId] ?? DateTime.timestamp();
  }
}
