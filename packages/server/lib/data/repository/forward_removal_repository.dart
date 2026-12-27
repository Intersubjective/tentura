import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/contact_outcome.dart';
import 'package:tentura_server/domain/entity/forward_removal.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_inbox_port.dart';
import 'package:tentura_server/domain/port/forward_removal_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/tentura_db.dart';
import 'attention_dismissible_sql.dart';

/// Where the viewer stands with an item, read under its locks.
typedef _Standing = ({
  int status,
  bool isPost,

  /// The item still waits for an answer the viewer may give or take back.
  bool answerable,

  /// The removal nothing newer has overtaken.
  String? currentRemoval,
});

@Injectable(as: ForwardRemovalPort)
final class ForwardRemovalRepository implements ForwardRemovalPort {
  const ForwardRemovalRepository(this._database);

  final TenturaDb _database;

  static const _refused = IdNotFoundException(
    description: 'No forwarded item to remove or restore',
  );

  static final _rejected = AgentInboxStatus.rejected.index;
  static final _removalMarks =
      '${ContactOutcome.removed.code}, ${ContactOutcome.notForMe.code}';

  /// The active ordinary forwards of item `$1` to viewer `$2`, as `e`.
  static const _forwards =
      r'e.beacon_id = $1 AND e.recipient_id = $2 '
      'AND public.contact_edge_is_eligible(e)';

  static final _standingSql =
      '''
SELECT ii.status, b.kind,
  (b.status IN (${AttentionDismissibleSql.forwardableStatusList})
    AND public.beacon_can_read_content(b.id, \$2)
    AND EXISTS (SELECT 1 FROM public.beacon_forward_edge e WHERE $_forwards)
    AND NOT EXISTS (
      SELECT 1 FROM public.beacon_help_offer ho
      WHERE ho.beacon_id = \$1 AND ho.user_id = \$2 AND ho.status = 0)
    AND NOT EXISTS (
      SELECT 1 FROM public.beacon_author_invite bai
      WHERE bai.beacon_id = \$1 AND bai.invitee_id = \$2 AND bai.status = 0)
  ) AS answerable,
  (SELECT r.id FROM public.forward_removal r
   WHERE r.user_id = \$2 AND r.beacon_id = \$1 AND r.state = 'current'
     AND r.decision_revision = COALESCE(ars.decision_revision, 0)
     AND (b.kind = ${BeaconKind.post.value} OR ii.status = \$3)
     AND NOT EXISTS (
       SELECT 1 FROM public.forward_removal_contact c
       JOIN public.beacon_forward_edge e ON e.id = c.forward_edge_id
       WHERE c.removal_id = r.id
         AND COALESCE(e.contact_outcome, 0) NOT IN ($_removalMarks))
  ) AS removal_id
FROM public.inbox_item ii
JOIN public.beacon b ON b.id = ii.beacon_id
LEFT JOIN public.attention_request_state ars
  ON ars.account_id = ii.user_id AND ars.beacon_id = ii.beacon_id
WHERE ii.beacon_id = \$1 AND ii.user_id = \$2
''';

  @override
  Future<ForwardRemoval> remove({
    required String userId,
    required String beaconId,
    required ContactOutcome reason,
    String? privateNote,
  }) => _database.withMutatingUser(userId, () async {
    final standing = await _lock(userId, beaconId);
    final current = standing.currentRemoval;
    if (standing.answerable && current != null) {
      if (reason == ContactOutcome.notForMe) await _upgrade(current);
      if (privateNote != null) {
        await _database.customUpdate(
          r'UPDATE public.inbox_item SET private_note = $3 '
          r'WHERE beacon_id = $1 AND user_id = $2',
          variables: [
            Variable(beaconId),
            Variable(userId),
            Variable(privateNote),
          ],
        );
      }
      return _removal(current, userId, beaconId);
    }
    if (!standing.answerable || standing.status >= _rejected) throw _refused;

    await _supersede(userId, beaconId);
    final id = generateId('D');
    // An unanswered card is never dismissed (`guard_unanswered_dismissal`).
    await _database.customUpdate(
      r'''
INSERT INTO public.forward_removal (id, user_id, beacon_id, decision_revision,
  prior_status, prior_dismissed_at, prior_note, written_note)
SELECT $3, ii.user_id, ii.beacon_id, 0, ii.status,
  CASE WHEN ii.status <> 0 THEN ii.tombstone_dismissed_at END,
  ii.private_note, COALESCE($4::text, ii.private_note)
FROM public.inbox_item ii WHERE ii.beacon_id = $1 AND ii.user_id = $2
''',
      variables: [
        Variable(beaconId),
        Variable(userId),
        Variable(id),
        Variable(privateNote),
      ],
    );
    // Before the inbox status: its trigger leaves a recorded outcome alone.
    await _database.customUpdate(
      '''
WITH prior AS (
  SELECT e.id, e.contact_outcome, e.contact_resolved_at
  FROM public.beacon_forward_edge e
  WHERE $_forwards
    AND (e.contact_resolved_at IS NULL OR e.contact_outcome BETWEEN 3 AND 8)
  ORDER BY e.id
  FOR UPDATE
), kept AS (
  INSERT INTO public.forward_removal_contact
    (removal_id, forward_edge_id, prior_outcome, prior_resolved_at)
  SELECT \$3, id, contact_outcome, contact_resolved_at FROM prior
)
UPDATE public.beacon_forward_edge e
SET contact_outcome = \$4::smallint, contact_resolved_at = now()
FROM prior WHERE e.id = prior.id
''',
      variables: [
        Variable(beaconId),
        Variable(userId),
        Variable(id),
        Variable(reason.code),
      ],
    );
    if (standing.isPost) {
      await _hideArrival(id, userId, beaconId);
    } else {
      await _database.customUpdate(
        r'''
UPDATE public.inbox_item
SET status = $3, rejection_message = '', tombstone_dismissed_at = now(),
    private_note = COALESCE($4::text, private_note)
WHERE beacon_id = $1 AND user_id = $2
''',
        variables: [
          Variable(beaconId),
          Variable(userId),
          Variable(_rejected),
          Variable(privateNote),
        ],
      );
    }
    await _database.customUpdate(
      r'''
UPDATE public.forward_removal r SET decision_revision = ars.decision_revision
FROM public.attention_request_state ars
WHERE r.id = $1 AND ars.account_id = r.user_id AND ars.beacon_id = r.beacon_id
''',
      variables: [Variable(id)],
    );
    return _removal(id, userId, beaconId);
  });

  @override
  Future<ForwardRemoval?> markNotForMe({
    required String userId,
    required String decisionId,
  }) => _database.withMutatingUser(userId, () async {
    final beaconId = await _beaconOf(userId, decisionId);
    if (!_isCurrent(await _lock(userId, beaconId), decisionId)) return null;
    await _upgrade(decisionId);
    return _removal(decisionId, userId, beaconId);
  });

  @override
  Future<bool> undo({
    required String userId,
    required String decisionId,
  }) => _database.withMutatingUser(userId, () async {
    final beaconId = await _beaconOf(userId, decisionId);
    final standing = await _lock(userId, beaconId);
    if (!_isCurrent(standing, decisionId)) {
      return (await _database
              .customSelect(
                'SELECT 1 FROM public.forward_removal '
                r"WHERE id = $1 AND state = 'undone'",
                variables: [Variable(decisionId)],
              )
              .get())
          .isNotEmpty;
    }
    await _withdrawMarks(decisionId);
    if (standing.isPost) {
      await _database.customUpdate(
        r'''
UPDATE public.notification_outbox o SET cleared_at = NULL, clear_reason = NULL
FROM public.forward_removal r
WHERE r.id = $1 AND o.id = ANY(r.cleared_receipt_ids)
  AND o.cleared_at = r.removed_at AND o.cleared_by_operation_id IS NULL
''',
        variables: [Variable(decisionId)],
      );
    } else {
      // A note edited since the removal is newer text and stays.
      await _database.customUpdate(
        r'''
UPDATE public.inbox_item ii
SET status = r.prior_status, rejection_message = '',
    tombstone_dismissed_at = r.prior_dismissed_at,
    private_note = CASE WHEN ii.private_note = r.written_note
      THEN r.prior_note ELSE ii.private_note END
FROM public.forward_removal r
WHERE r.id = $1 AND ii.user_id = r.user_id AND ii.beacon_id = r.beacon_id
''',
        variables: [Variable(decisionId)],
      );
    }
    await _database.customUpdate(
      r"UPDATE public.forward_removal SET state = 'undone' WHERE id = $1",
      variables: [Variable(decisionId)],
    );
    return true;
  });

  @override
  Future<bool> returnToInbox({
    required String userId,
    required String beaconId,
  }) => _database.withMutatingUser(userId, () async {
    final standing = await _lock(userId, beaconId);
    // A dismissed Post was left; `postReturn` re-admits the viewer.
    if (standing.isPost) throw _refused;
    if (standing.status != _rejected) return false;
    final current = standing.currentRemoval;
    if (standing.answerable && current != null) await _withdrawMarks(current);
    await _supersede(userId, beaconId);
    await _database.customUpdate(
      r'''
UPDATE public.inbox_item
SET status = $3, rejection_message = '', tombstone_dismissed_at = NULL
WHERE beacon_id = $1 AND user_id = $2
''',
      variables: [
        Variable(beaconId),
        Variable(userId),
        Variable(AgentInboxStatus.needsMe.index),
      ],
    );
    return true;
  });

  static bool _isCurrent(_Standing standing, String decisionId) =>
      standing.answerable && standing.currentRemoval == decisionId;

  /// The item's row first, as its closing and deletion take them.
  Future<_Standing> _lock(String userId, String beaconId) async {
    await _database
        .customSelect(
          r'SELECT 1 FROM public.beacon WHERE id = $1 FOR SHARE',
          variables: [Variable(beaconId)],
        )
        .get();
    await _database
        .customSelect(
          'SELECT 1 FROM public.inbox_item '
          r'WHERE beacon_id = $1 AND user_id = $2 FOR UPDATE',
          variables: [Variable(beaconId), Variable(userId)],
        )
        .get();
    final row =
        (await _database
                .customSelect(
                  _standingSql,
                  variables: [
                    Variable(beaconId),
                    Variable(userId),
                    Variable(_rejected),
                  ],
                )
                .get())
            .singleOrNull;
    if (row == null) throw _refused;
    return (
      status: row.read<int>('status'),
      isPost: row.read<int>('kind') == BeaconKind.post.value,
      answerable: row.read<bool>('answerable'),
      currentRemoval: row.readNullable<String>('removal_id'),
    );
  }

  Future<String> _beaconOf(String userId, String decisionId) async {
    final row =
        (await _database
                .customSelect(
                  'SELECT beacon_id FROM public.forward_removal '
                  r'WHERE id = $1 AND user_id = $2',
                  variables: [Variable(decisionId), Variable(userId)],
                )
                .get())
            .singleOrNull;
    return row?.read<String>('beacon_id') ?? (throw _refused);
  }

  /// Takes only the forward's own arrival out of Activity. Nothing else about
  /// a Post records the decision, so its revision is moved on here.
  Future<void> _hideArrival(String id, String userId, String beaconId) async {
    await _database.customUpdate(
      '''
WITH hidden AS (
  UPDATE public.notification_outbox v
  SET cleared_at = now(), clear_reason = 'explicit'
  WHERE v.account_id = \$1 AND v.beacon_id = \$2
    AND v.presentation_key = 'relay_received'
    AND ${AttentionDismissibleSql.activeOptionalV}
  RETURNING v.id
)
UPDATE public.forward_removal
SET cleared_receipt_ids = ARRAY(SELECT id FROM hidden) WHERE id = \$3
''',
      variables: [Variable(userId), Variable(beaconId), Variable(id)],
    );
    await _database.customUpdate(
      r'''
INSERT INTO public.attention_request_state AS ars
  (account_id, beacon_id, first_entry_at, outcome_generation, decision_revision)
VALUES ($1, $2, now(), 0, 1)
ON CONFLICT (account_id, beacon_id) DO UPDATE
SET decision_revision = ars.decision_revision + 1
''',
      variables: [Variable(userId), Variable(beaconId)],
    );
  }

  Future<void> _upgrade(String id) => _database.customUpdate(
    '''
UPDATE public.beacon_forward_edge e
SET contact_outcome = ${ContactOutcome.notForMe.code}
FROM public.forward_removal_contact c
WHERE c.removal_id = \$1 AND e.id = c.forward_edge_id
  AND e.contact_outcome = ${ContactOutcome.removed.code}
''',
    variables: [Variable(id)],
  );

  Future<void> _withdrawMarks(String id) => _database.customUpdate(
    '''
UPDATE public.beacon_forward_edge e
SET contact_outcome = c.prior_outcome, contact_resolved_at = c.prior_resolved_at
FROM public.forward_removal_contact c
WHERE c.removal_id = \$1 AND e.id = c.forward_edge_id
  AND e.contact_outcome IN ($_removalMarks)
''',
    variables: [Variable(id)],
  );

  Future<void> _supersede(String userId, String beaconId) =>
      _database.customUpdate(
        r'''
UPDATE public.forward_removal SET state = 'superseded'
WHERE beacon_id = $1 AND user_id = $2 AND state = 'current'
''',
        variables: [Variable(beaconId), Variable(userId)],
      );

  Future<ForwardRemoval> _removal(
    String id,
    String userId,
    String beaconId,
  ) async => (
    decisionId: id,
    forwarders: [
      for (final row
          in await _database
              .customSelect(
                '''
SELECT u.id, u.display_name FROM public."user" u
WHERE EXISTS (
    SELECT 1 FROM public.beacon_forward_edge e
    WHERE $_forwards AND e.sender_id = u.id)
  AND NOT public.block_hides(u.id, \$2)
ORDER BY u.id
''',
                variables: [Variable(beaconId), Variable(userId)],
              )
              .get())
        (
          id: row.read<String>('id'),
          displayName: row.read<String>('display_name'),
        ),
    ],
  );
}
