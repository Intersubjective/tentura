import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/attention/attention_policy.dart';

import 'post_availability_sql.dart';

/// U09a step 2 — the one definition of "rows that carry their own ×".
///
/// Owner decision A is a safety property, not a convenience: *Dismiss all*
/// clears exactly the rows that expose an individual `×`, and never anything
/// awaiting a decision from the viewer. Sweeping an unanswered forward would
/// answer a person by not answering them, and no undo window repairs a signal
/// that has already been sent.
///
/// That property survives only if capture, apply re-check and (later) the
/// "is Dismiss all enabled?" eligibility question all ask the *same* question.
/// So the predicate lives here, once, as SQL text, and U09b composes it rather
/// than re-deriving it. It is deliberately **not** in `attention_repository.dart`:
/// that file is the read projection and U10 rewrites it.
///
/// Every fragment takes the viewer's account id as `$1`.
abstract final class AttentionDismissibleSql {
  /// Content readability for a trusted SQL row alias and viewer `$1`.
  /// Tombstone-only access is deliberately a separate policy branch.
  static String contentReadability(String alias) =>
      'public.beacon_can_read_content($alias.beacon_id, \$1)';

  /// Outcome visibility for inbox row `ii` and viewer `$1`, shared by the
  /// Activity feed, Dismiss all and undo (including refusal classification).
  /// Plain text, so that the raw SQL check can read the statements using it.
  static const outcomeReadabilityGuard = r'''
(
      public.beacon_can_read_content(ii.beacon_id, $1)
      OR (
        ii.status IN (3, 4)
        AND public.beacon_can_read_tombstone(ii.beacon_id, $1)
      )
    )''';

  /// #189 — For You carries only what can be skipped (owner rule). A reminder
  /// about the viewer's *own* duty is not skippable, so it never speaks on
  /// For You: not as a card row, not in a card's count, not in the tab's dot
  /// and not in its sweep. It stays in the Request's Timeline and History,
  /// and on My Work for a Request the viewer is responsible for. The key list
  /// is composed from [AttentionPolicy.isOwnDutyReminder], so it cannot drift
  /// from the contract's `ownDutyReminder`.
  static String forYouEligible(String alias) =>
      '($alias.presentation_key IS NULL OR $alias.presentation_key <> ALL '
      '(ARRAY[$_ownDutyReminderKeys]::text[]))';

  static final String _ownDutyReminderKeys =
      (AttentionPolicy.ownDutyReminderPresentationKeys.toList()..sort())
          .map((key) => "'$key'")
          .join(', ');

  /// #189 — the receipt's `personal` flag (AttentionPolicy.isPersonal), as a
  /// SQL boolean. Rows written before the flag existed were backfilled by
  /// m0237; anything still without it reads as not personal.
  static String isPersonal(String alias) =>
      "COALESCE(($alias.presentation_payload ->> 'personal')::boolean, false)";

  /// The card's «вам» zone also includes the actorless thanks addressed to
  /// the winning path's forwarder. It must not compete for the change line.
  static String addressedToViewer(String alias) =>
      '(${isPersonal(alias)} OR '
      "COALESCE(($alias.presentation_payload ->> 'eventType') = 'forwardHelped', false))";

  /// SQL values of the statuses that [BeaconStatus.allowsForward] accepts.
  /// Sorted [BeaconStatus.openFamilyValues], as a named constant a raw SQL
  /// read can interpolate.
  static final forwardableStatusList =
      '${BeaconStatus.open.smallintValue}, '
      '${BeaconStatus.needsMoreHelp.smallintValue}, '
      '${BeaconStatus.enoughHelp.smallintValue}';

  /// Visibility, responsibility scope and surface — the one definition.
  ///
  /// U09a kept a deliberate copy of this in `AttentionRepository`, on the
  /// grounds that U10 owned and would rewrite that file. U10a is that
  /// settlement: the copy is gone and the read projection composes this
  /// constant, so U10b's move from `seen_at` to active attention changes one
  /// definition rather than two that drift apart. It lives *here* because
  /// this is the authorization-critical side — a sweep that silently changed
  /// meaning because a projection was refactored answers somebody by not
  /// answering them.
  ///
  /// `authorized.tombstone_copy` is projected for the read path; the sweep
  /// never reads it. It is a column, not a row filter, so both consumers see
  /// the same membership.
  static final visibleWithSurface =
      '''
visible_raw AS (
  SELECT (authorized.receipt).*, authorized.tombstone_copy
  FROM public.visible_attention_receipts(\$1) authorized
  WHERE (authorized.receipt).presentation_key IS DISTINCT FROM 'request_forward_offered'
     OR (
       (authorized.receipt).placement = 'primary'
       AND EXISTS (
         SELECT 1
         FROM public.phantom_pending_forward f
         JOIN public.beacon b ON b.id = f.beacon_id
         WHERE f.id = (authorized.receipt).target_entity_id
           AND f.sender_id = (authorized.receipt).account_id
           AND f.beacon_id = (authorized.receipt).beacon_id
           AND f.merge_id = (authorized.receipt).presentation_payload->>'mergeId'
           AND f.state = 'offered'
           AND b.status IN ($forwardableStatusList)
           AND NOT $postUnavailableSql
       )
     )
),
scope AS (
  SELECT base.beacon_id
  FROM public.responsibility_scope_base_beacons(\$1) base
  -- A pending author invite keeps the Request on the invite card in For You
  -- even when the viewer offered first; re-offering accepts it (Arch §5.4).
  WHERE NOT EXISTS (
    SELECT 1
    FROM public.beacon_author_invite bai
    WHERE bai.beacon_id = base.beacon_id
      AND bai.invitee_id = \$1
      AND bai.status = 0
  )
  UNION
  SELECT DISTINCT visible_raw.beacon_id
  FROM visible_raw
  WHERE visible_raw.requires_action
    AND visible_raw.settlement_kind IS NULL
    AND visible_raw.beacon_id IS NOT NULL
),
visible AS (
  SELECT
    visible_raw.*,
    CASE
      WHEN visible_raw.presentation_key = 'request_forward_offered'
      THEN 'activity'
      WHEN visible_raw.beacon_id IS NOT NULL
       AND visible_raw.beacon_id IN (SELECT scope.beacon_id FROM scope)
      THEN 'myWork'
      ELSE 'activity'
    END AS surface
  FROM visible_raw
)''';

  /// The pinned decision zone — readable, unanswered forwards outside scope.
  ///
  /// Also the one definition, and for the same reason: the read path groups
  /// its For-you pins by exactly the rows the sweep must refuse to touch.
  /// Requires [visibleWithSurface] (it reads `scope`) to precede it.
  static const eligiblePinned = r'''
eligible_pinned AS (
  SELECT ii.beacon_id
  FROM public.inbox_item ii
  JOIN public.beacon b ON b.id = ii.beacon_id
  WHERE ii.user_id = $1
    AND b.kind = 0
    AND ii.tombstone_dismissed_at IS NULL
    AND ii.status = 0
    AND public.beacon_can_read_content(ii.beacon_id, $1)
    AND ii.beacon_id NOT IN (SELECT scope.beacon_id FROM scope)
)''';

  /// The part of [eligiblePinned], which must precede it, that normal Activity
  /// shows. The rest is in Quiet: as unanswered and as protected from the
  /// sweep, but outside every normal list, count and dot.
  static final normalPinned =
      '''
normal_pinned AS (
  SELECT ep.beacon_id
  FROM eligible_pinned ep
  WHERE NOT ${quietItem('ep')}
)''';

  /// [ofV], a fragment written for alias `v`, for [alias]. The fragments a raw
  /// SQL read interpolates are named constants, so that the raw SQL check can
  /// read the statement; the others get the same text from here.
  static String _forAlias(String alias, String ofV) =>
      ofV.replaceAll(RegExp(r'\bv\.'), '$alias.');

  /// The forwards of beacon `v.beacon_id` that decide where it stands for the
  /// viewer, as `e`: active, ordinary (no author invitation) and by nobody
  /// blocked.
  static const countedForwardsV =
      'public.beacon_forward_edge e '
      r'WHERE e.beacon_id = v.beacon_id AND e.recipient_id = $1 '
      'AND public.contact_edge_is_eligible(e) '
      r'AND NOT public.block_hides(e.sender_id, $1)';

  /// Whether the beacon of [alias] reached the viewer by quiet forwards alone.
  /// One usual forward makes it normal, whichever came first, and a pending
  /// invitation shows it as the invite card.
  static String quietItem(String alias) => _forAlias(alias, quietItemV);

  /// [quietItem] for alias `v`.
  static const quietItemV =
      '((SELECT bool_and(e.quiet_delivery) '
      'FROM $countedForwardsV) IS TRUE '
      'AND NOT EXISTS (SELECT 1 FROM public.beacon_author_invite bai '
      r'WHERE bai.beacon_id = v.beacon_id AND bai.invitee_id = $1 '
      'AND bai.status = 0))';

  /// The arrival receipt of a forward, for a Request or a Post.
  static String forwardArrival(String alias) =>
      _forAlias(alias, forwardArrivalV);

  /// [forwardArrival] for alias `v`.
  static const forwardArrivalV =
      "(v.presentation_key = 'relay_received') IS TRUE";

  /// The arrival of a forward that was delivered quietly. It never counts,
  /// not even once that forward is cancelled or another one is usual.
  static String quietReceipt(String alias) =>
      '(${forwardArrival(alias)} AND EXISTS ( '
      'SELECT 1 FROM public.beacon_forward_edge e '
      'WHERE e.beacon_id = $alias.beacon_id '
      'AND e.sender_id = $alias.actor_user_id '
      'AND e.recipient_id = $alias.account_id AND e.quiet_delivery '
      "AND $alias.source_event_key = 'forward_batch:' || e.batch_id))";

  /// An arrival with no place in normal Activity: a [quietReceipt], or any
  /// arrival of an item that is in Quiet by now.
  static String quietArrival(String alias) =>
      '(${quietReceipt(alias)} OR (${forwardArrival(alias)} '
      'AND ${quietItem(alias)}))';

  /// What the sweep needs before either dismissible set: visibility, scope,
  /// surface, and the pinned zone it must never sweep.
  static final prelude =
      '$visibleWithSurface,\n$eligiblePinned,\n$normalPinned';

  /// U10b — the active-attention axis, as one function (D02, D09, §6 M1).
  ///
  /// Three axes, not one (D02): reading is `seen_at`, the optional axis is
  /// `cleared_at`, the obligation axis is `settlement_kind`. Until U10b every
  /// dot, count and summary asked the *reading* question, so U08's clear and
  /// U09's sweep wrote state nothing displayed.
  ///
  /// These are functions rather than constants for one reason: M1. The rule
  /// deciding what a list shows by default and the rule behind its indicator
  /// must be the same rule, so both call this with their own alias instead of
  /// spelling it out. `attention_active_attention_axis_pg_test.dart` asserts
  /// structurally that no caller writes `cleared_at IS NULL` by hand, and
  /// behaviourally that loosening this moves the number and the list together.
  static String activeOptional(String alias) => alias == 'v'
      ? activeOptionalV
      : 'NOT $alias.requires_action AND $alias.cleared_at IS NULL';

  /// [activeOptional] for alias `v`, as a named constant a raw SQL read can
  /// interpolate.
  static const activeOptionalV =
      'NOT v.requires_action AND v.cleared_at IS NULL';

  /// An obligation still owed: `requires_action` and not yet settled (D02).
  static String liveObligation(String alias) => alias == 'v'
      ? liveObligationV
      : '$alias.requires_action AND $alias.settlement_kind IS NULL';

  /// [liveObligation] for alias `v`, as a named constant a raw SQL read can
  /// interpolate.
  static const liveObligationV =
      'v.requires_action AND v.settlement_kind IS NULL';

  /// Active attention — what the **default list** on a surface shows.
  ///
  /// The union is deliberate: a default list that dropped live obligations
  /// would take rows off it that the viewer still owes an answer to — the
  /// "silently disappears" failure.
  ///
  /// It is **not** a §6 indicator, and since U15R-d nothing claims it is.
  /// §6 gives each indicator its own rule — `my desk.dot` is optional events
  /// and outcomes only, `my desk.count` is obligations only, `for you.dot`
  /// is Set R ∪ Set O ∪ the pinned zone — and `surfaceSummary` composes those
  /// as `my_desk_dot` / `for_you_dot`. Until U18c the summary also returned
  /// three legacy totals built from this union (`activity_unread_total`,
  /// `my_work_unread_total`, `needs_you_total`); they are retired, and this
  /// predicate also spells the `unread` view of History, which §3 keeps.
  static String activeAttention(String alias) =>
      '((${activeOptional(alias)}) OR (${liveObligation(alias)}))';

  /// A saved forward has its own decision card even when its Request is pinned.
  static String linkedPersonForwardOffer(String alias) =>
      "($alias.presentation_key = 'request_forward_offered') IS TRUE";

  /// A feedback card waits for its own Later or Dismiss. A generic clear, *Read
  /// all* or *Dismiss all* never answers it.
  static String pendingPrompt(String alias) =>
      "($alias.presentation_key = '$kFeedbackPromptPresentationKey') IS TRUE";

  /// Private link notices are presented on the Field.
  static String fieldPersonLink(String alias) =>
      "($alias.presentation_key IN ('person_link_merged', 'person_link_joined')) IS TRUE";

  /// The History unread view, also used by its account-wide summary.
  static String historyAttention(String alias) =>
      '(${activeAttention(alias)} AND ${postLifecycleExcluded(alias)} '
      'AND NOT ${fieldPersonLink(alias)} AND NOT ${quietArrival(alias)})';

  /// U11 / D16 — the *placement* filter: does this receipt speak on a primary
  /// surface at all?
  ///
  /// Orthogonal to the three axes above, and deliberately a separate predicate
  /// rather than a clause folded into [activeOptional]. `activeOptional` is
  /// also what the sweep composes, and placement is not a sweep question: a
  /// `timeline_only` receipt is an ordinary optional receipt that happens to
  /// have nothing to show, so nothing changes about whether it can be cleared.
  /// What changes is only what a dot, a count and a position may count.
  ///
  /// Every indicator in the read projection is wrapped in this. A grouped
  /// row's `MIN`/`MAX(created_at)` are wrapped too — those are its position
  /// and its freshness, and R7 says child activity moves neither.
  ///
  /// The column is written by the producer (`AttentionPolicy.placement`,
  /// m0189) and defaults to `'primary'`, so this narrows nothing for any
  /// receipt written before U11.
  static String primaryPlacement(String alias) =>
      alias == 'v' ? primaryPlacementV : "$alias.placement = 'primary'";

  /// [primaryPlacement] for alias `v`, as a named constant a raw SQL read can
  /// interpolate.
  static const primaryPlacementV = "v.placement = 'primary'";

  /// A Post the receipt's account has muted in-app (`notification_beacon_mute`
  /// row, indefinite or not yet expired) hides its receipts, except
  /// `roomMention`. Requests are not affected. Hidden rows are not cleared by
  /// *Dismiss all*, and come back once the mute ends.
  static String postMuteExcluded(String alias) =>
      _forAlias(alias, postMuteExcludedV);

  /// [postMuteExcluded] for alias `v`.
  static const postMuteExcludedV =
      'NOT EXISTS (SELECT 1 FROM public.notification_beacon_mute nm '
      'JOIN public.beacon mb ON mb.id = nm.beacon_id '
      'WHERE nm.account_id = v.account_id '
      'AND nm.beacon_id = v.beacon_id AND mb.kind = 1 '
      'AND (nm.muted_until IS NULL OR nm.muted_until > now()) '
      "AND v.kind IS DISTINCT FROM 'roomMention')";

  /// Post attention leaves primary surfaces at expiry, without waiting for a
  /// closing sweep. Requests and beacon-less receipts keep their eligibility.
  /// History reads do not apply this predicate.
  static String postLifecycleExcluded(String alias) =>
      _forAlias(alias, postLifecycleExcludedV);

  /// [postLifecycleExcluded] for alias `v`.
  static const postLifecycleExcludedV =
      'NOT EXISTS (SELECT 1 FROM public.beacon lb '
      'WHERE lb.id = v.beacon_id AND lb.kind = 1 '
      'AND (lb.status = 0 AND lb.expires_at > now()) IS NOT TRUE)';

  /// Kind-aware eligibility of a receipt for grouping, previews, counts and
  /// sweeps. A Request's `relay_received` row is the synthetic forward shell
  /// and is excluded; a Post's (`kind = 1`) is its arrival and counts like any
  /// other child, unless it is a [quietArrival]. Muted and archived Post
  /// receipts are excluded by [postMuteExcluded] and [postLifecycleExcluded].
  static String relayShellExcluded(String alias) =>
      "(($alias.presentation_key IS DISTINCT FROM 'relay_received' OR "
      'EXISTS (SELECT 1 FROM public.beacon pk WHERE pk.id = $alias.beacon_id '
      'AND pk.kind = 1)) '
      'AND NOT ${quietArrival(alias)} '
      'AND ${postMuteExcluded(alias)} '
      'AND ${postLifecycleExcluded(alias)})';

  /// Plan C6 — an `authorInviteReceived` receipt whose invite is still
  /// pending. On the invitee's pinned For-you row for the same Request the
  /// receipt *is* the invite card, so the read projection folds it into that
  /// row instead of counting or previewing it as one of the row's events (no
  /// duplicate card). It stays an ordinary optional receipt everywhere else:
  /// the dot, the sweep and its clearing are untouched.
  static String pendingInviteReceipt(String alias) =>
      "($alias.kind = 'authorInviteReceived' AND EXISTS ( "
      'SELECT 1 FROM public.beacon_author_invite bai '
      'WHERE bai.beacon_id = $alias.beacon_id '
      'AND bai.invitee_id = $alias.account_id AND bai.status = 0))';

  /// [pendingInviteReceipt] on a Request in the pinned zone: the receipt
  /// folded into its invite card. Requires [eligiblePinned] to precede it.
  static String foldedInviteReceipt(String alias) =>
      '(${pendingInviteReceipt(alias)} '
      'AND $alias.beacon_id IN (SELECT beacon_id FROM eligible_pinned))';

  /// Owner rule D12 (plan §4.7): For You never carries anything the viewer
  /// is obliged or nudged to do about a Request plan. The five types are
  /// part of [AttentionPolicy.isOwnDutyReminder], so [forYouEligible] already
  /// excludes them from every For You list, dot and sweep set. This stand-alone
  /// form guards the pinned row's `unseen` flag, which [forYouEligible] does
  /// not touch — the `planAssignee` scope branch already keeps most of them on
  /// My Work; this covers a closed Request and a reassigned step.
  static String planObligationExcluded(String alias) =>
      "COALESCE($alias.presentation_key, '') NOT IN "
      "('plan_step_due', 'plan_step_turn', 'plan_change_pending', "
      "'plan_step_reminder', 'plan_step_overdue')";

  /// Set R — dismissible optional receipts, the `notification_outbox` axis.
  ///
  /// The exclusions are the point:
  ///
  /// * `NOT requires_action` keeps every obligation out — live or settled.
  ///   An obligation has no `×` and is never swept (D06, D07).
  /// * `cleared_at IS NULL` keeps an already-cleared receipt out, so a sweep
  ///   never re-stamps and undo has one operation to unwind.
  /// * `surface = 'activity'` keeps My Desk work out: a Request the viewer is
  ///   responsible for is not dismissible from For You.
  /// * `relay_received` rows are the synthetic forward shell, not real
  ///   receipts; the forward itself is decided, never dismissed.
  static String get dismissibleReceipts =>
      '''
activity_optional_dismissible AS (
  SELECT v.id AS receipt_id, v.beacon_id
  FROM visible v
  WHERE v.surface = 'activity'
    AND ${activeOptional('v')}
    AND ${relayShellExcluded('v')}
    AND ${forYouEligible('v')}
    AND NOT ${pendingPrompt('v')}
)''';

  /// §6 `my desk.dot` — "any owned Request has a dot", where
  /// `request.dot = has at least one uncleared optional event or uncleared
  /// outcome". Obligations are absent on purpose: they are the *number*, and
  /// D09 keeps dot and number independent.
  ///
  /// A boolean expression over [cte]. It lives here, not inline in the
  /// repository, because U15R-d's verify pass caught the M1 test composing
  /// its own slightly looser copy — the Set R leg without the placement
  /// filter — which is a guard that cannot catch the drift it exists for.
  /// One definition, both callers.
  static String get myDeskDotExpression =>
      '''
EXISTS (
  SELECT 1
  FROM visible v
  WHERE v.surface = 'myWork'
    AND NOT public.field_item_hidden(\$1, 0, v.beacon_id)
    AND NOT ${quietReceipt('v')}
    AND ${activeOptional('v')}
    AND ${primaryPlacement('v')}
)
OR EXISTS (
  SELECT 1
  FROM activity_outcome_dismissible o
  WHERE o.beacon_id IN (SELECT scope.beacon_id FROM scope)
    AND NOT public.field_item_hidden(\$1, 0, o.beacon_id)
)''';

  /// §6 `my desk.count` — "sum of request.count", where
  /// `request.count = number of live obligations on it`.
  ///
  /// An integer expression over [cte], beside [myDeskDotExpression] for the
  /// same reason: one definition, every caller. Uncleared optional events are
  /// absent on purpose — they are the *dot*, and D09 keeps the two
  /// independent, so neither may be derived from the other.
  ///
  /// The `surface = 'myWork'` leg is what U15R-d could not write. It was
  /// blocked because a Request-less live obligation was storable and
  /// [visibleWithSurface] labels every beacon-less row `activity`, so scoping
  /// would have made such a row invisible on every §6 indicator. m0191
  /// (`notification_outbox__obligation_beacon_chk`) makes that shape
  /// unstorable, stating the rule `AttentionPolicy.logicalTaskKey` already
  /// enforces. With it in place the leg drops nothing — a live obligation
  /// always names a Request, and the `scope` UNION absorbs any Request a live
  /// obligation names — so it is written because §6 states the rule that way,
  /// not to change the population.
  ///
  /// U18c retired the three legacy totals this was deliberately not a
  /// re-scoping of; §6's rule is now the only one the summary states.
  static String get myDeskCountExpression =>
      '''
SELECT COUNT(*) FILTER (
  WHERE v.surface = 'myWork'
    AND NOT public.field_item_hidden(\$1, 0, v.beacon_id)
    AND ${liveObligation('v')}
    AND ${primaryPlacement('v')}
)::int AS value
FROM visible v''';

  /// §6 `for you.dot` — "any dismissible attention, pending forward or pending
  /// prompt". Each of the three is a term of its own, composed from the sets
  /// the For-You lists and the sweep already compose (M1).
  ///
  /// The Set R leg carries [primaryPlacement] deliberately: a non-primary
  /// dismissible row is sweepable but is not on the list, and a tab that
  /// lights with nothing to act on is the failure §6's "One predicate"
  /// paragraph exists to prevent.
  static String get forYouDotExpression =>
      '''
EXISTS (
  SELECT 1
  FROM activity_optional_dismissible r
  JOIN visible v ON v.id = r.receipt_id
  WHERE ${primaryPlacement('v')}
)
OR EXISTS (SELECT 1 FROM activity_outcome_dismissible)
OR EXISTS (SELECT 1 FROM normal_pinned)
OR EXISTS (
  SELECT 1 FROM visible v
  WHERE ${pendingPrompt('v')} AND ${activeOptional('v')}
)''';

  /// U16c-1 — "would *Dismiss all* actually clear anything?"
  ///
  /// The enablement rule for the For You header control, and deliberately the
  /// **capture set itself** rather than a third spelling of the membership:
  /// [AttentionSweepRepository.captureSql] selects from exactly these two
  /// CTEs, so the flag is true precisely when that statement returns a row.
  /// `attention_sweep_eligibility_pg_test.dart` asserts that iff against the
  /// live capture SQL — U15R-d's verify pass caught a guard that carried its
  /// own slightly looser copy of the predicate it existed to protect.
  ///
  /// It is **not** [forYouDotExpression]: that carries `normal_pinned`, so
  /// gating the button on it would light a control when only an unanswered
  /// forward remains, and tapping it would do nothing. Owner decision A keeps
  /// the pin out of the sweep; this keeps it out of the sweep's *affordance*
  /// too, which is the same promise stated once more where the user can see
  /// it.
  ///
  /// It is also **not** the Set R leg of [forYouDotExpression]: that leg
  /// carries [primaryPlacement] because a dot must not light for a row no
  /// list shows, whereas the sweep clears non-primary dismissible rows as
  /// well. Enablement follows the *action*, so it must not narrow what the
  /// action does — a disabled button beside rows the sweep would still clear
  /// is a surface that cannot reach zero (§7).
  static String get forYouSweepEligibleExpression => '''
EXISTS (SELECT 1 FROM activity_optional_dismissible)
OR EXISTS (SELECT 1 FROM activity_outcome_dismissible)''';

  /// [forYouSweepEligibleExpression] without Set O: the enablement of a sweep
  /// that leaves outcome rows alone (`includeOutcomes: false`).
  static const forYouReceiptSweepEligibleExpression =
      'EXISTS (SELECT 1 FROM activity_optional_dismissible)';

  /// Set O — dismissible outcome rows, the `inbox_item` axis.
  ///
  /// `NOT IN eligible_pinned` is the load-bearing exclusion and the entire
  /// margin of owner decision A: an unanswered forward — `status = 0`,
  /// readable, outside the responsibility scope — is awaiting a decision and
  /// must never be a member. Do not "simplify" it away. (For rows that pass
  /// the readability clause below it is equivalent to the projection's
  /// `status <> 0 OR beacon_id IN scope`; stating it as the pinned-zone
  /// exclusion is what makes the intent, and its test, legible.)
  ///
  /// "Awaits a decision" is expressed as three exclusions: unanswered
  /// forwards (here), obligations and pending prompts (Set R).
  static const dismissibleOutcomes =
      '''
activity_outcome_dismissible AS (
  SELECT
    ii.beacon_id,
    COALESCE(ars.outcome_generation, 0) AS outcome_generation,
    COALESCE(ars.decision_revision, 0) AS decision_revision
  FROM public.inbox_item ii
  JOIN public.beacon b ON b.id = ii.beacon_id
  LEFT JOIN public.attention_request_state ars
    ON ars.account_id = ii.user_id AND ars.beacon_id = ii.beacon_id
  WHERE ii.user_id = \$1
    AND b.kind = 0
    -- #412: the author's own Request has no Activity outcome row (see
    -- `eligible_forward`), so it must not be a sweep member either.
    AND b.user_id <> \$1
    AND ii.tombstone_dismissed_at IS NULL
    AND ii.beacon_id NOT IN (SELECT beacon_id FROM eligible_pinned)
    -- #400: an answered Request's tombstone has no outcome row (see
    -- `eligible_forward`), so it must not be a sweep member either.
    AND NOT (
      ii.status = 3
      AND ii.beacon_id NOT IN (SELECT scope.beacon_id FROM scope)
      AND EXISTS (
        SELECT 1
        FROM public.beacon_help_offer ho
        WHERE ho.beacon_id = ii.beacon_id
          AND ho.user_id = \$1
      )
    )
    AND $outcomeReadabilityGuard
)''';

  /// Everything above, ready to follow a `WITH`.
  static String get cte =>
      '$prelude,\n$dismissibleReceipts,\n$dismissibleOutcomes';
}
