import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_participant_status_bits.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';

import '../database/tentura_db.dart';

enum DevParticipantBlockedResult {
  blocked,
  requestNotFound,
  notAuthor,
  requestNotOpen,
  participantNotFound,
}

/// Developer fixture only. Do not expose this write through the live room API.
final class DevParticipantBlockedRepository {
  const DevParticipantBlockedRepository(this._database);

  final TenturaDb _database;

  Future<DevParticipantBlockedResult> block({
    required String requestId,
    required String authorId,
    required String userId,
  }) => _database.withMutatingUser(authorId, () async {
    // Take the participant trigger's advisory lock before either row lock.
    await _database.customStatement(
      'SELECT public.beacon_hierarchy_acquire_mutation_lock()',
    );
    // Keep ownership and lifecycle stable through the participant update.
    final request = await _database
        .customSelect(
          r'SELECT user_id, status FROM public.beacon WHERE id = $1 AND kind = $2 FOR SHARE',
          variables: [Variable(requestId), Variable(BeaconKind.request.value)],
        )
        .getSingleOrNull();
    if (request == null) return DevParticipantBlockedResult.requestNotFound;
    if (request.read<String>('user_id') != authorId) {
      return DevParticipantBlockedResult.notAuthor;
    }
    if (request.read<int>('status') != BeaconStatus.open.smallintValue) {
      return DevParticipantBlockedResult.requestNotOpen;
    }

    final participant = await _database
        .customSelect(
          r'''
SELECT id, status FROM public.beacon_participant
WHERE beacon_id = $1 AND user_id = $2 FOR UPDATE
''',
          variables: [Variable(requestId), Variable(userId)],
        )
        .getSingleOrNull();
    if (participant == null) {
      return DevParticipantBlockedResult.participantNotFound;
    }
    const blocked = BeaconParticipantStatusBits.blocked;
    if (participant.read<int>('status') != blocked) {
      await _database.managers.beaconParticipants
          .filter((row) => row.id.equals(participant.read<String>('id')))
          .update((row) => row(status: const Value(blocked)));
    }
    return DevParticipantBlockedResult.blocked;
  });
}
