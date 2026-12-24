import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:drift_postgres/drift_postgres.dart' show PgDateTime;
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/port/feedback_prompt_repository_port.dart'
    show feedbackPromptLifetime;

import '../database/tentura_db.dart';
import 'person_visibility_repository.dart';
import 'statement_revision_projection.dart';

Variable<PgDateTime> feedbackPromptCutoff(DateTime now) =>
    statementTime(now.subtract(feedbackPromptLifetime));

// All prompt queries that check expiry bind the cutoff as $3.
const feedbackPromptIsLive = r'p.created_at > $3::timestamptz';

// Every query here reads a prompt `p` and binds the visibility context as $2.

/// Whom the viewer of `p` may write about right now, as `s.subject_id` and the
/// account `u`: the others on the finalized roster who still share the Request
/// with the viewer, while both see each other.
const feedbackPeers =
    '''
FROM public.beacon b
JOIN public.beacon_closure closure
  ON closure.beacon_id = b.id AND closure.epoch = p.epoch
 AND closure.status = 1 -- finalized
CROSS JOIN LATERAL (
  SELECT p.account_id AS author_id, b.user_id AS subject_id
  UNION
  SELECT p.account_id, m.user_id FROM public.beacon_closure_member m
  WHERE m.beacon_id = b.id AND m.epoch = p.epoch
) s
JOIN public."user" u ON u.id = s.subject_id
WHERE b.id = p.beacon_id AND s.subject_id <> s.author_id
  AND $sharedRequestPredicate
  AND (
    SELECT ${PersonVisibilityRepository.mutualPeer}
    FROM (SELECT s.author_id AS ego, s.subject_id AS peer,
                 \$2::text AS context) pair
  )
''';

/// Any statement linked to the Request counts, whatever became of it: neither
/// its review nor its withdrawal asks the viewer again.
const _submitted = '''
EXISTS (
  SELECT 1 FROM public.attributed_statement written
  JOIN public.statement_revision r ON r.statement_id = written.id
  WHERE written.author_id = p.account_id
    AND written.subject_id = s.subject_id AND r.request_id = p.beacon_id
)''';

/// Someone is left to write about.
const feedbackPending = 'EXISTS (SELECT 1 $feedbackPeers AND NOT $_submitted)';

/// The viewer has put the card away: until a time (Later) or for good
/// (Dismiss). Binds the current time as $4.
const feedbackPutAway = r'''
EXISTS (
  SELECT 1 FROM public.feedback_prompt_action action
  WHERE action.prompt_id = p.id AND action.undone_at IS NULL
    AND (action.snoozed_until IS NULL OR action.snoozed_until > $4::timestamptz)
)''';

/// The prompts of [accountIds] whose card differs from what they should see:
/// no receipt yet, no live prompt, or the wrong visibility. The background
/// pass only projects first cards and retires receipts without a live prompt.
/// Keep expired prompt rows so replay cannot reset their creation time.
Future<List<QueryRow>> feedbackCardChanges(
  TenturaDb db,
  List<String>? accountIds,
) {
  final now = clock.now().toUtc();
  return db
      .customSelect(
        '''
WITH live_prompt AS NOT MATERIALIZED (
  SELECT p.* FROM public.feedback_prompt p
  WHERE $feedbackPromptIsLive
), prompt AS (
  SELECT p.* FROM live_prompt p
  WHERE p.account_id = ANY(\$1::text[]) OR (\$1::text[] IS NULL AND NOT EXISTS (
    SELECT 1 FROM public.notification_outbox n
    WHERE n.account_id = p.account_id AND n.target_entity_id = p.id
      AND n.presentation_key = '$kFeedbackPromptPresentationKey'
  ))
), card AS (
  SELECT id, target_entity_id AS prompt_id, withheld
  FROM public.notification_outbox n
  WHERE n.presentation_key = '$kFeedbackPromptPresentationKey'
    AND (n.account_id = ANY(\$1::text[]) OR (\$1::text[] IS NULL AND NOT EXISTS (
      SELECT 1 FROM live_prompt p WHERE p.id = n.target_entity_id
    )))
), wanted AS (
  SELECT card.id AS receipt_id, card.withheld, p.id AS prompt_id, p.account_id,
         CASE WHEN p.id IS NULL OR $feedbackPutAway THEN false
              ELSE $feedbackPending END AS visible
  FROM prompt p FULL JOIN card ON card.prompt_id = p.id
)
SELECT receipt_id, prompt_id, account_id, visible FROM wanted
WHERE prompt_id IS NULL
   OR (receipt_id IS NULL AND visible)
   OR withheld = visible
ORDER BY account_id, prompt_id, receipt_id
''',
        variables: [
          Variable(TypedValue(Type.textArray, accountIds)),
          Variable.withString(kConstellationContext),
          feedbackPromptCutoff(now),
          statementTime(now),
        ],
      )
      .get();
}

/// Fills the feedback cards among [items] with their Request and the people to
/// write about. The receipt itself stores neither. A card that has lost its
/// last person or expired since it was selected is left out.
Future<List<AttentionReceipt>> attachFeedbackPeers(
  TenturaDb db,
  List<AttentionReceipt> items,
) async {
  final promptIds = [
    for (final item in items)
      if (item.presentationKey == kFeedbackPromptPresentationKey)
        item.targetEntityId!,
  ];
  if (promptIds.isEmpty) return items;
  final rows = await db
      .customSelect(
        '''
SELECT p.id, p.beacon_id, p.epoch, peers.list::text AS collaborators
FROM public.feedback_prompt p
CROSS JOIN LATERAL (
  SELECT jsonb_agg(jsonb_build_object(
    'userId', u.id, 'displayName', u.display_name,
    'imageId', u.image_id::text, 'submitted', $_submitted
  ) ORDER BY u.display_name, u.id) AS list
  $feedbackPeers
) peers
WHERE p.id = ANY(\$1::text[]) AND $feedbackPromptIsLive
  AND peers.list IS NOT NULL
''',
        variables: [
          Variable(TypedValue(Type.textArray, promptIds)),
          Variable.withString(kConstellationContext),
          feedbackPromptCutoff(clock.now().toUtc()),
        ],
      )
      .get();
  final facts = {
    for (final row in rows)
      row.read<String>('id'): {
        'relatedBeaconId': row.read<String>('beacon_id'),
        'epoch': row.read<int>('epoch'),
        'collaborators': jsonDecode(row.read<String>('collaborators')),
      },
  };
  return [
    for (final item in items)
      if (item.presentationKey != kFeedbackPromptPresentationKey)
        item
      else if (facts[item.targetEntityId] case final card?)
        item.copyWith(
          presentationPayload: {...item.presentationPayload, ...card},
        ),
  ];
}
