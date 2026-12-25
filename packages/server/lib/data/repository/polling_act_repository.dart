import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/polling_act_repository_port.dart';

import '../database/tentura_db.dart';

@Injectable(
  as: PollingActRepositoryPort,
  env: [
    Environment.dev,
    Environment.prod,
  ],
  order: 1,
)
class PollingActRepository implements PollingActRepositoryPort {
  const PollingActRepository(this._database);

  final TenturaDb _database;

  @override
  Future<void> upsert({
    required String authorId,
    required String pollingId,
    required List<String> variantIds,
    required String pollType,
    required bool allowRevote,
    int? score,
  }) => _database.withTransaction(() async {
    // Taking a vote back only deletes, which no write guard trigger sees. Lock
    // and check the host Post first, so it cannot close under this vote.
    await _database.customStatement(
      r'''
SELECT public.beacon_post_require_write(h.beacon_id)
FROM (
  SELECT DISTINCT m.beacon_id FROM public.beacon_room_message m
  WHERE m.linked_polling_id = $1 ORDER BY m.beacon_id
) h
''',
      [pollingId],
    );
    // Check the whole selection before replacing or toggling any vote.
    final matched = await _database.managers.pollingVariants
        .filter((v) => v.pollingId.id.equals(pollingId) & v.id.isIn(variantIds))
        .count();
    if (matched != variantIds.length) {
      throw const PollVoteRejected('Expected distinct variants of this poll');
    }
    switch (pollType) {
      case 'single':
        await _handleSingle(
          authorId: authorId,
          pollingId: pollingId,
          variantId: variantIds.first,
          allowRevote: allowRevote,
        );
      case 'multiple':
        for (final id in variantIds) {
          await _handleMultipleVariant(
            authorId: authorId,
            pollingId: pollingId,
            variantId: id,
            allowRevote: allowRevote,
          );
        }
      case 'range':
        for (final id in variantIds) {
          await _handleRangeVariant(
            authorId: authorId,
            pollingId: pollingId,
            variantId: id,
            allowRevote: allowRevote,
            score: score,
          );
        }
    }
  }, actorUserId: authorId);

  Future<void> _handleSingle({
    required String authorId,
    required String pollingId,
    required String variantId,
    required bool allowRevote,
  }) async {
    if (!allowRevote) {
      final existing =
          await (_database.select(_database.pollingActs)..where(
                (a) =>
                    a.pollingId.equals(pollingId) & a.authorId.equals(authorId),
              ))
              .get();
      if (existing.isNotEmpty) return;
    } else {
      await (_database.delete(_database.pollingActs)..where(
            (a) => a.pollingId.equals(pollingId) & a.authorId.equals(authorId),
          ))
          .go();
    }
    await _database
        .into(_database.pollingActs)
        .insert(
          PollingActsCompanion.insert(
            authorId: authorId,
            pollingId: pollingId,
            pollingVariantId: variantId,
          ),
        );
  }

  Future<void> _handleMultipleVariant({
    required String authorId,
    required String pollingId,
    required String variantId,
    required bool allowRevote,
  }) async {
    final existing =
        await (_database.select(_database.pollingActs)..where(
              (a) =>
                  a.pollingId.equals(pollingId) &
                  a.authorId.equals(authorId) &
                  a.pollingVariantId.equals(variantId),
            ))
            .get();

    if (existing.isNotEmpty) {
      if (allowRevote) {
        await (_database.delete(_database.pollingActs)..where(
              (a) =>
                  a.pollingId.equals(pollingId) &
                  a.authorId.equals(authorId) &
                  a.pollingVariantId.equals(variantId),
            ))
            .go();
      }
    } else {
      await _database
          .into(_database.pollingActs)
          .insert(
            PollingActsCompanion.insert(
              authorId: authorId,
              pollingId: pollingId,
              pollingVariantId: variantId,
            ),
          );
    }
  }

  Future<void> _handleRangeVariant({
    required String authorId,
    required String pollingId,
    required String variantId,
    required bool allowRevote,
    required int? score,
  }) async {
    final rating = _database.managers.pollingActs.filter(
      (a) =>
          a.pollingId.id.equals(pollingId) &
          a.authorId.id.equals(authorId) &
          a.pollingVariantId.id.equals(variantId),
    );
    if (score == 0) {
      if (allowRevote) await rating.delete();
      return;
    }
    if (!allowRevote && await rating.count() > 0) return;
    await _database
        .into(_database.pollingActs)
        .insertOnConflictUpdate(
          PollingActsCompanion.insert(
            authorId: authorId,
            pollingId: pollingId,
            pollingVariantId: variantId,
            score: Value(score),
          ),
        );
  }
}
