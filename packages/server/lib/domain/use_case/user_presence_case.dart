import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/domain/entity/user_presence_entity.dart';
import 'package:tentura_server/domain/port/user_presence_repository_port.dart';

import '_use_case_base.dart';

export 'package:tentura_root/domain/enums.dart';

@Injectable(order: 2)
final class UserPresenceCase extends UseCaseBase {
  UserPresenceCase(
    this._userPresenceRepository, {
    required super.env,
    required super.logger,
  });

  final UserPresenceRepositoryPort _userPresenceRepository;

  Future<UserPresenceEntity?> get(String userId) =>
      _userPresenceRepository.get(userId);

  UserPresenceBatchPort get _batches {
    final repository = _userPresenceRepository;
    if (repository is UserPresenceBatchPort) return repository;
    throw UnsupportedError('Presence watches require a batch repository');
  }

  Future<List<String>> watchablePeerIds({
    required String viewerId,
    required Set<String> requested,
    required Set<String> friendsAndParticipants,
  }) async {
    final allowed = await _batches.watchablePeerIds(
      viewerId: viewerId,
      requested: requested,
      friendsAndParticipants: friendsAndParticipants,
    );
    return requested.where(allowed.contains).toList();
  }

  Future<Set<(String, String)>> hiddenWatches(Set<(String, String)> watches) =>
      _batches.hiddenWatches(watches);

  Future<Map<String, UserPresenceEntity>> getMany(List<String> userIds) =>
      _batches.getMany(userIds);

  Future<void> touch({
    required String userId,
  }) => _userPresenceRepository.update(
    userId,
    lastSeenAt: DateTime.timestamp(),
  );

  Future<void> setStatus({
    required String userId,
    required UserPresenceStatus status,
  }) => _userPresenceRepository.update(
    userId,
    status: status,
    lastSeenAt: DateTime.timestamp(),
  );
}
