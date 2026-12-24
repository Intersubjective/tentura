import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/port/agent_inbox_port.dart';

import '../database/tentura_db.dart';
import 'attention_dismissible_sql.dart';
import 'constellation_field_repository.dart' show readCustomSelectTimestamptz;

/// The app reads and writes these rows through Hasura; the conditions here
/// mirror the `inbox_item` permissions and the app's own mutations.
final class AgentInboxRepository implements AgentInboxPort {
  const AgentInboxRepository(this._db);

  final TenturaDb _db;

  static const _own = '''
FROM public.inbox_item ii
JOIN public.beacon b ON b.id = ii.beacon_id
WHERE ii.user_id = \$1 AND b.kind = 0
  AND ${AttentionDismissibleSql.outcomeReadabilityGuard}''';

  static const _listed =
      '''
$_own
  AND NOT EXISTS (
    SELECT 1 FROM public.beacon_help_offer ho
    WHERE ho.beacon_id = ii.beacon_id AND ho.user_id = \$1 AND ho.status = 0
  )''';

  static const _columns =
      'ii.beacon_id, ii.status, ii.latest_forward_at, ii.private_note, '
      'ii.tombstone_dismissed_at';

  static AgentInboxItem _item(QueryRow row) => (
    requestId: row.read<String>('beacon_id'),
    status: AgentInboxStatus.values[row.read<int>('status')],
    latestForwardAt:
        readCustomSelectTimestamptz(row.data['latest_forward_at']) ??
        (throw StateError('Missing forward time')),
    privateNote: row.read<String>('private_note'),
    tombstoneDismissedAt: readCustomSelectTimestamptz(
      row.data['tombstone_dismissed_at'],
    ),
  );

  @override
  Future<List<AgentInboxItem>> list({
    required String userId,
    required AgentInboxStatus status,
    required AttentionCursor? after,
    required int limit,
  }) async {
    final rows = await _db
        .customSelect(
          // The app's Watching list leaves out the person's own Requests.
          '''
SELECT $_columns
$_listed
  AND ii.status = \$2
  AND (ii.status <> \$6 OR b.user_id <> \$1)
  AND (\$3::text IS NULL OR (ii.latest_forward_at, ii.beacon_id)
    < (\$3::text::timestamptz, \$4::text))
ORDER BY ii.latest_forward_at DESC, ii.beacon_id DESC
LIMIT \$5
''',
          variables: [
            Variable<String>(userId),
            Variable<int>(status.index),
            Variable<String>(after?.createdAt.toUtc().toIso8601String()),
            Variable<String>(after?.id),
            Variable<int>(limit),
            Variable<int>(AgentInboxStatus.watching.index),
          ],
        )
        .get();
    return rows.map(_item).toList();
  }

  @override
  Future<AgentInboxItem?> read({
    required String userId,
    required String requestId,
  }) async {
    final row = await _db
        .customSelect(
          'SELECT $_columns $_listed AND ii.beacon_id = \$2',
          variables: [Variable<String>(userId), Variable<String>(requestId)],
        )
        .getSingleOrNull();
    return row == null ? null : _item(row);
  }

  @override
  Future<bool> watch({required String userId, required String requestId}) =>
      _decide(userId, requestId, AgentInboxStatus.watching);

  @override
  Future<bool> returnToNeedsMe({
    required String userId,
    required String requestId,
  }) => _decide(userId, requestId, AgentInboxStatus.needsMe);

  @override
  Future<bool> rejectQuietly({
    required String userId,
    required String requestId,
    required String privateNote,
  }) => _decide(
    userId,
    requestId,
    AgentInboxStatus.rejected,
    privateNote: privateNote,
  );

  /// The shared rejection message is emptied, as the app's quiet decisions do;
  /// a decision without a note leaves the stored one alone.
  Future<bool> _decide(
    String userId,
    String requestId,
    AgentInboxStatus status, {
    String? privateNote,
  }) => _db.withMutatingUser(userId, () async {
    final changed = await _db.customUpdate(
      '''
UPDATE public.inbox_item target
SET status = \$3, rejection_message = '',
    private_note = COALESCE(\$4::text, target.private_note)
WHERE target.user_id = \$1
  AND target.beacon_id IN (
    SELECT ii.beacon_id $_listed
      AND ii.beacon_id = \$2
      AND ii.status <= \$5
  )
''',
      variables: [
        Variable<String>(userId),
        Variable<String>(requestId),
        Variable<int>(status.index),
        Variable<String>(privateNote),
        Variable<int>(AgentInboxStatus.rejected.index),
      ],
      updateKind: UpdateKind.update,
    );
    return changed > 0;
  });

  @override
  Future<bool> dismissCard({
    required String userId,
    required String requestId,
  }) => _db.withMutatingUser(userId, () async {
    // The card of a Request the person is helping on is answered too.
    final row = await _db
        .customSelect(
          '''
WITH card AS (
  SELECT ii.beacon_id $_own
    AND ii.beacon_id = \$2
    AND (ii.status <> \$3 OR ii.beacon_id IN (
      SELECT beacon_id FROM public.responsibility_scope_base_beacons(\$1)
    ))
), dismissed AS (
  UPDATE public.inbox_item target SET tombstone_dismissed_at = now()
  FROM card
  WHERE target.user_id = \$1 AND target.beacon_id = card.beacon_id
    AND target.tombstone_dismissed_at IS NULL
)
SELECT beacon_id FROM card
''',
          variables: [
            Variable<String>(userId),
            Variable<String>(requestId),
            Variable<int>(AgentInboxStatus.needsMe.index),
          ],
        )
        .getSingleOrNull();
    return row != null;
  });
}
