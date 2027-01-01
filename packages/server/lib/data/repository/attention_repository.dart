import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/coordination/filter_beacon_notifications.dart';
import 'package:tentura_server/domain/entity/author_invite.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/notification_category.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/notification_priority.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/attention_settlement_port.dart';

import '../database/query_row_timestamp.dart';
import '../database/sql/help_offer_settlement_sql.dart';
import '../database/tentura_db.dart';
import 'attention_dismissible_sql.dart';
import 'feedback_prompt_projection.dart';
import 'field_open_sql.dart';
import 'statement_review_delivery_repository.dart';

// The shared PostgreSQL projection still serves the Hasura computed field.
// Strip historical reason evidence from both senders and the pinned note
// before the V2 receipt crosses the repository boundary.
String? _forwardProvenance(String? json) {
  if (json == null) return null;
  return jsonEncode(
    jsonDecode(
      json,
      reviver: (key, value) {
        if (value is Map<String, dynamic>) value.remove('reasonSlugs');
        return value;
      },
    ),
  );
}

@Singleton(as: AttentionQueryPort)
class AttentionRepository implements AttentionQueryPort {
  const AttentionRepository(this._database);

  final TenturaDb _database;

  static const _authorizedReceiptJoin = '''
FROM public.visible_attention_receipts(\$1) visible
JOIN public.notification_outbox receipt ON receipt.id = visible.receipt_id''';

  /// Settles the author's help-offer obligations the offer no longer backs
  /// (already admitted, withdrawn or gone) before they are counted, so a
  /// stale row never reaches My Work or the summary. Idempotent.
  Future<void> _settleStaleHelpOfferObligations(String accountId) =>
      _database.customUpdate(
        HelpOfferSettlementSql.settleStale(
          accountScope: r'outbox.account_id = $1',
        ),
        variables: [Variable<String>(accountId)],
        updateKind: UpdateKind.update,
      );

  @override
  Future<Set<String>> unreadForBeacons({
    required String accountId,
    required Set<String> beaconIds,
  }) async {
    if (beaconIds.isEmpty) return const {};
    final ids = beaconIds.toList(growable: false);
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(',');
    final rows = await _database
        .customSelect(
          '''SELECT DISTINCT receipt.beacon_id
$_authorizedReceiptJoin
WHERE ${AttentionDismissibleSql.activeAttention('receipt')}
  AND ${AttentionDismissibleSql.primaryPlacement('receipt')}
  AND ${AttentionDismissibleSql.postLifecycleExcluded('receipt')}
  AND NOT ${AttentionDismissibleSql.quietArrival('receipt')}
  AND receipt.beacon_id IN ($placeholders)''',
          variables: [
            Variable<String>(accountId),
            ...ids.map(Variable<String>.new),
          ],
        )
        .get();
    return {for (final row in rows) row.read<String>('beacon_id')};
  }

  @override
  Future<Set<String>> liveObligationBeacons({
    required String accountId,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT DISTINCT (visible.receipt).beacon_id AS beacon_id
FROM public.visible_attention_receipts($1, true) visible''',
          variables: [Variable<String>(accountId)],
        )
        .get();
    return {for (final row in rows) row.read<String>('beacon_id')};
  }

  @override
  Future<List<MyWorkBeaconAttention>> myWorkAttention({
    required String accountId,
    required Set<String> beaconIds,
  }) async {
    if (beaconIds.isEmpty) {
      return const [];
    }
    await _settleStaleHelpOfferObligations(accountId);
    final ids = beaconIds.toList(growable: false);
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(',');
    final rows = await _database
        .customSelect(
          '''
WITH $_visibleWithSurfaceCte,
scoped_beacons AS (
  SELECT scope.beacon_id
  FROM scope
  WHERE scope.beacon_id IN ($placeholders)
    AND NOT public.field_item_hidden(\$1, 0, scope.beacon_id)
),
scoped_receipts AS (
  SELECT v.*
  FROM visible v
  INNER JOIN scoped_beacons sb ON sb.beacon_id = v.beacon_id
  WHERE v.surface = 'myWork'
    -- U11/D16: a propagated hierarchy notice is in the Request's log, not on
    -- My Desk. Excluding it here removes it from the count, from
    -- `latestUnseen`, from `needsYouAt` and from the `firstEntryAt` fallback
    -- in one place — every My Desk key this projection produces.
    AND ${AttentionDismissibleSql.primaryPlacement('v')}
    -- Nor does a forward delivered quietly say anything there.
    AND NOT ${AttentionDismissibleSql.quietReceipt('v')}
)
SELECT
  scoped_receipts.*,
  state.first_entry_at AS first_entry_at
FROM scoped_receipts
LEFT JOIN public.attention_request_state state
  ON state.account_id = \$1
 AND state.beacon_id = scoped_receipts.beacon_id
ORDER BY beacon_id, created_at DESC, id DESC
''',
          variables: [
            Variable<String>(accountId),
            ...ids.map(Variable<String>.new),
          ],
        )
        .get();

    final byBeacon = <String, List<AttentionReceipt>>{};
    final anchorByBeacon = <String, DateTime>{};
    // One access-gated lookup names every receipt's Request (title, kind,
    // Post excerpt) — the same gate the feed uses.
    final mapped = await _attachBeaconTitles(
      accountId: accountId,
      items: [for (final row in rows) _mapRow(row)],
    );
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final receipt = mapped[i];
      final beaconId = receipt.beaconId;
      if (beaconId == null) {
        continue;
      }
      byBeacon.putIfAbsent(beaconId, () => []).add(receipt);
      final anchor = readRowTimestamp(row, 'first_entry_at');
      if (anchor != null) {
        anchorByBeacon[beaconId] = anchor;
      }
    }

    final results = <MyWorkBeaconAttention>[];
    for (final entry in byBeacon.entries) {
      final receipts = entry.value;
      // U10b: the count is active optional attention, not unread receipts.
      // Reading a Request no longer empties My Desk (D02); clearing does.
      final unseenCount = receipts
          .where((receipt) => receipt.isActiveOptional)
          .length;
      final liveObligations = [
        for (final receipt in receipts)
          if (receipt.isLiveObligation) receipt,
      ];
      // U15R-a / R8 — a Request with nothing left to say still keeps its
      // place. `firstEntryAt` is My Desk's stable ordering key; dropping the
      // projection when active attention runs out made the client fall back
      // to `Beacon.createdAt`, so clearing the last event moved the card and
      // the next event moved it back — the bump section 6 forbids, caused by
      // the gesture meant to quieten it. The row is emitted quiet: no count,
      // no preview, no obligations, and the anchor it entered with.
      AttentionReceipt? latestUnseen;
      for (final receipt in receipts) {
        if (receipt.isActiveOptional) {
          latestUnseen = receipt;
          break;
        }
      }
      // U10c, D08 #1 — `Needs you` orders by latest live-obligation
      // creation. An obligation receipt is immutable, so this key only moves
      // when a *new* obligation arrives: the one promotion the contract
      // allows.
      DateTime? needsYouAt;
      for (final obligation in liveObligations) {
        if (needsYouAt == null || obligation.createdAt.isAfter(needsYouAt)) {
          needsYouAt = obligation.createdAt;
        }
      }
      // The stable anchor behind it. `attention_request_state` only has a row
      // where an `inbox_item` does, and an owned Request the viewer was never
      // forwarded has neither — so the documented fallback is the earliest
      // receipt that put the Request on the desk, which is equally immutable.
      final firstEntryAt =
          anchorByBeacon[entry.key] ??
          receipts
              .map((receipt) => receipt.createdAt)
              .reduce((a, b) => a.isBefore(b) ? a : b);
      results.add(
        MyWorkBeaconAttention(
          beaconId: entry.key,
          unseenCount: unseenCount,
          latestUnseen: latestUnseen,
          liveObligations: liveObligations,
          needsYouAt: needsYouAt,
          firstEntryAt: firstEntryAt,
        ),
      );
    }
    results.sort(_compareMyWorkAttention);
    return results;
  }

  /// U10c — the `Needs you` sort key, stated once (D08 #1).
  ///
  /// Latest live obligation first; a Request with none sorts below every
  /// Request that has one, however loud its optional events are. Ties fall
  /// back to first entry and then to the Request id, so the order is total
  /// and does not depend on the row order the database happened to return.
  static int _compareMyWorkAttention(
    MyWorkBeaconAttention a,
    MyWorkBeaconAttention b,
  ) {
    final aNeeds = a.needsYouAt;
    final bNeeds = b.needsYouAt;
    if (aNeeds != null || bNeeds != null) {
      if (aNeeds == null) return 1;
      if (bNeeds == null) return -1;
      final byObligation = bNeeds.compareTo(aNeeds);
      if (byObligation != 0) return byObligation;
    }
    final aEntry = a.firstEntryAt;
    final bEntry = b.firstEntryAt;
    if (aEntry != null && bEntry != null) {
      final byEntry = bEntry.compareTo(aEntry);
      if (byEntry != 0) return byEntry;
    }
    return a.beaconId.compareTo(b.beaconId);
  }

  /// U10a — one predicate source.
  ///
  /// This used to be a second, hand-maintained copy of
  /// `AttentionDismissibleSql.visibleWithSurface`. The two agreed (proved in
  /// `attention_predicate_unification_pg_test.dart`), but only by hand: U10b
  /// moves this definition from `seen_at` to active attention, and a sweep
  /// that kept the old meaning because the projection was edited alone is
  /// exactly the drift the U09a note warned about. Change it there, once.
  static final _visibleWithSurfaceCte =
      AttentionDismissibleSql.visibleWithSurface;

  @override
  Future<AttentionSurfaceSummary> surfaceSummary({
    required String accountId,
  }) async {
    await StatementReviewDeliveryRepository(_database).reconcile([accountId]);
    await _settleStaleHelpOfferObligations(accountId);
    final row = await _database
        .customSelect(
          '''
WITH ${AttentionDismissibleSql.cte},
$_requestEntryCte,
${_forwardCandidateCte(historyClosesOnly: true)}
SELECT
  (COUNT(*) FILTER (WHERE ${AttentionDismissibleSql.historyAttention('v')}) + (
    SELECT COUNT(*) FROM forward_candidate ii
    WHERE ii.outcome_unseen
      AND ${AttentionDismissibleSql.outcomeReadabilityGuard}
  ))::int AS unread_total,
  COUNT(*) FILTER (WHERE ${AttentionDismissibleSql.liveObligation('v')})::int AS needs_you_total,
  (${AttentionDismissibleSql.myDeskDotExpression}) AS my_desk_dot,
  (${AttentionDismissibleSql.forYouDotExpression}) AS for_you_dot,
  (${AttentionDismissibleSql.myDeskCountExpression}) AS my_desk_count,
  (${AttentionDismissibleSql.forYouSweepEligibleExpression}) AS for_you_sweep_eligible,
  (${AttentionDismissibleSql.forYouReceiptSweepEligibleExpression}) AS for_you_receipt_sweep_eligible
FROM visible v
''',
          variables: [Variable<String>(accountId)],
        )
        .getSingle();
    return AttentionSurfaceSummary(
      historySummary: AttentionSummary(
        unreadTotal: row.read<int>('unread_total'),
        needsYouTotal: row.read<int>('needs_you_total'),
      ),
      myDeskDot: row.read<bool>('my_desk_dot'),
      myDeskCount: row.read<int>('my_desk_count'),
      forYouDot: row.read<bool>('for_you_dot'),
      forYouSweepEligible: row.read<bool>('for_you_sweep_eligible'),
      forYouReceiptSweepEligible: row.read<bool>(
        'for_you_receipt_sweep_eligible',
      ),
    );
  }

  static String get _visibleStreamColumns =>
      '''
    v.id,
    v.account_id,
    v.category,
    v.kind,
    v.priority,
    v.title,
    v.body,
    v.action_url,
    v.created_at,
    v.collapsed_count,
    v.beacon_id,
    v.coordination_item_id,
    v.actor_user_id,
    v.seen_at,
    v.source_event_key,
    v.destination_kind,
    v.target_entity_id,
    v.presentation_key,
    v.presentation_payload,
    v.in_app_preference_class,
    v.suppression_class,
    v.access_policy,
    v.requires_action,
    v.attention_thread_key,
    v.settlement_kind,
    v.settled_at,
    v.settled_by_user_id,
    v.settled_by_occurrence_id,
    v.tombstone_copy,
    v.cleared_at,
    v.clear_reason,
    v.surface,
    (
      ${AttentionDismissibleSql.activeAttention('v')}
      AND ${AttentionDismissibleSql.primaryPlacement('v')}
    ) AS is_active_attention''';

  static String get _receiptStreamColumns =>
      '''
    $_visibleStreamColumns,
    'receipt'::text AS item_kind,
    NULL::text AS forward_outcome,
    NULL::int AS forward_count,
    NULL::int AS digest_count,
    NULL::int AS event_total,
    NULL::int AS event_unseen_count''';

  // Today's grouping rule, in three lines:
  // 1. Receipts on the activity surface group per beacon into one synthetic
  //    `requestActivity` row, unless the beacon is pinned or a forward row.
  // 2. `relay_received` receipts never count as children; position is
  //    `MIN(created_at)` of the group.
  // 3. Post (kind = 1) differs: `relay_received` counts, position is `MAX`,
  //    and it is never pinned or an outcome row.
  /// Eligible inbox representatives + child Activity stats shared by the stream.
  ///
  /// Beacon-scoped Activity receipts coalesce onto a pinned For-you card, a
  /// stream forward row, or a synthetic `requestActivity` row — never as
  /// standalone feed tiles.
  /// The pinned zone is shared with the sweep — see [_visibleWithSurfaceCte].
  ///
  /// U10b — grouping eligibility is *active attention*, not "any receipt".
  /// `event_total` and `event_unseen_count` count only rows that still ask for
  /// something, so a `requestActivity` group whose children have all been
  /// cleared retires (gated below on `event_total > 0`) instead of lingering
  /// as an empty card.
  ///
  /// U10c — two keys, not one. `min_created_at` is the **position** key of a
  /// synthetic group (when it entered the surface); `max_created_at` is its
  /// **latest-event** key (what the preview is about). Both stay over *every*
  /// child rather than over the active ones: they are ordering inputs, and
  /// narrowing them would make clearing or receiving an optional event
  /// silently reshuffle the zone — the defect this unit inherited.
  static const _requestEntryCte = r'''
request_entry AS (
  SELECT state.beacon_id, state.first_entry_at
  FROM public.attention_request_state state
  WHERE state.account_id = $1
)''';

  static String _historyCloseRelayExists(String beaconId, String createdAt) =>
      '''
EXISTS (
      SELECT 1 FROM visible relay
      WHERE relay.beacon_id = $beaconId
        AND relay.presentation_key = 'relay_received'
        AND relay.seen_at < $createdAt
        AND relay.cleared_at < $createdAt
    )''';

  static String _forwardCandidateCte({bool historyClosesOnly = false}) {
    // History's unread count only needs close candidates whose earlier relay
    // was cleared. Restrict them before checking readability or building rows.
    const closePosition =
        'GREATEST(COALESCE(re.first_entry_at, ii.latest_forward_at), ii.outcome_changed_at)';
    final historyFilter = historyClosesOnly
        ? '''
AND ii.status = 3
    AND (ii.beacon_id IN (SELECT scope.beacon_id FROM scope)) IS NOT TRUE
    AND ${_historyCloseRelayExists('ii.beacon_id', closePosition)}'''
        : '';
    return '''
-- #747: every condition that needs no visibility check, materialized before
-- the readability guard below. Inlined, the guard (it reads only inbox
-- columns) ran on each of the viewer's inbox rows before the join dropped
-- their own Requests and Posts — two visibility calls per discarded row.
forward_candidate AS MATERIALIZED (
  SELECT
    ii.beacon_id,
    ii.status,
    ii.forward_count,
    ii.latest_forward_at,
    -- #1669: a helper who opened the Request by link has the epoch in
    -- `latest_forward_at`, so the row never sorts as a fresh forward (#601),
    -- and the inbox trigger copies it into `first_entry_at`. Their entry is
    -- the offer itself.
    COALESCE(
      NULLIF(
        COALESCE(re.first_entry_at, ii.latest_forward_at),
        'epoch'::timestamptz
      ),
      (
        SELECT ho.created_at
        FROM public.beacon_help_offer ho
        WHERE ho.beacon_id = ii.beacon_id
          AND ho.user_id = \$1
      ),
      ii.latest_forward_at
    ) AS entry_at,
    -- #601-a: the outcome tick. Somebody other than the viewer relabelled
    -- the row (a NULL actor is a system change, not the viewer) after the
    -- viewer last marked it seen.
    ii.outcome_changed_at,
    (
      ii.outcome_changed_at > COALESCE(ii.outcome_seen_at, '-infinity')
      AND ii.outcome_changed_by IS DISTINCT FROM \$1
    ) AS outcome_unseen,
    ii.tombstone_dismissed_at,
    b.title AS beacon_title,
    b.status AS beacon_status
  FROM public.inbox_item ii
  JOIN public.beacon b ON b.id = ii.beacon_id
  LEFT JOIN request_entry re ON re.beacon_id = ii.beacon_id
  WHERE ii.user_id = \$1
    $historyFilter
    AND b.kind = 0
    -- #412: the author's own Request is never an outcome of theirs ("You
    -- offered help"); it lives on My Work. Mirrored in Set O
    -- (AttentionDismissibleSql.dismissibleOutcomes) so dismissible == visible.
    AND b.user_id <> \$1
    AND ii.tombstone_dismissed_at IS NULL
    -- #400: a status-3 tombstone of a Request the viewer answered (an offer
    -- that was later withdrawn or removed by a block) is not "closed before
    -- you answered"; the viewer did answer, so there is no outcome row.
    -- Mirrored in Set O (AttentionDismissibleSql.dismissibleOutcomes).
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
    AND (
      ii.status <> 0
      OR ii.beacon_id IN (SELECT scope.beacon_id FROM scope)
    )
)''';
  }

  static String get _forwardRowsCtes =>
      '''
${_forwardCandidateCte()},
eligible_forward AS (
  SELECT
    ii.*,
    public.beacon_can_read_content(ii.beacon_id, \$1) AS can_read_content,
    public.beacon_can_read_tombstone(ii.beacon_id, \$1) AS can_read_tombstone
  FROM forward_candidate ii
  WHERE ${AttentionDismissibleSql.outcomeReadabilityGuard}
),
forward_rows AS (
  $_forwardSelect
)''';

  static String get _activityGroupingCtes =>
      '''
${AttentionDismissibleSql.eligiblePinned},
${AttentionDismissibleSql.normalPinned},
$_requestEntryCte,
-- U15R-a / R1 — *representative* now means "an attention object that owns
-- this Request's children", and only the pinned zone is one. An outcome row
-- is a dated memory of the viewer's own act (contract section 7, owner
-- decision B): it carries no dot and no sub-cards, so it cannot be the thing
-- a live optional event hangs from. Before this, being answered — or having
-- the answer's trace dismissed — silently vetoed the Request's live
-- attention while that attention kept feeding the tab total: a lit tab over
-- a surface with nothing on it.
eligible_representative AS (
  SELECT beacon_id FROM normal_pinned
),
activity_child_receipts AS (
  SELECT v.*
  FROM visible v
  WHERE v.surface = 'activity'
    AND v.beacon_id IS NOT NULL
    AND NOT ${AttentionDismissibleSql.linkedPersonForwardOffer('v')}
    AND ${AttentionDismissibleSql.relayShellExcluded('v')}
    -- U11/D16, the load-bearing one. Everything a grouped For You row says
    -- about itself comes from here: `event_total` (the count),
    -- `event_unseen_count` (the dot), `MIN(created_at)` (its position) and
    -- `MAX(created_at)` (its freshness). A hierarchy notice propagated from a
    -- child is in the parent's log and in none of those — and because
    -- `event_total` is also the gate on the synthetic `requestActivity` row, a
    -- Request whose only receipt is such a notice grows no card at all.
    AND ${AttentionDismissibleSql.primaryPlacement('v')}
    -- #189: For You carries only what can be skipped — no reminder about the
    -- viewer's own duty reaches a card, its count or its dot.
    AND ${AttentionDismissibleSql.forYouEligible('v')}
    -- Plan C6: a pinned row with a pending invite is the invite card; its
    -- `authorInviteReceived` receipt is the card, not one of its events.
    AND NOT ${AttentionDismissibleSql.foldedInviteReceipt('v')}
),
beacon_activity_stats AS (
  SELECT
    beacon_id,
    MAX(created_at) AS max_created_at,
    MIN(created_at) AS min_created_at,
    -- #189: optional events only. `activeAttention` also admits live
    -- obligations, and For You never carries anything the viewer owes; an
    -- obligation lives on My Work (its Request is in scope by construction,
    -- so this is a guard on the rule rather than a change in membership).
    COUNT(*) FILTER (
      WHERE ${AttentionDismissibleSql.activeOptional('child')}
    )::int AS event_total,
    COUNT(*) FILTER (
      WHERE ${AttentionDismissibleSql.activeOptional('child')}
    )::int AS event_unseen_count
  FROM activity_child_receipts child
  GROUP BY beacon_id
)''';

  static String get _forwardSelect =>
      '''
  SELECT
    ('inbox:' || ef.beacon_id) AS id,
    \$1::text AS account_id,
    'coordination'::text AS category,
    'newRelay'::text AS kind,
    'normal'::text AS priority,
    CASE
      WHEN ef.can_read_content THEN COALESCE(ef.beacon_title, '')
      ELSE ''::text
    END AS title,
    ''::text AS body,
    ('/#/view?id=' || ef.beacon_id) AS action_url,
    -- U10c: the *position* key. A forward row sits where the Request
    -- entered, not where its newest child event is (see the contract's
    -- section 6). The latest-event key stays available via the stats.
    -- #601-a: a relabel to an outcome moves it up (GREATEST skips NULL).
    GREATEST(ef.entry_at, ef.outcome_changed_at) AS created_at,
    0 AS collapsed_count,
    ef.beacon_id,
    NULL::text AS coordination_item_id,
    NULL::text AS actor_user_id,
    -- U15R-a / R1: an outcome row carries no dot (owner decision B,
    -- contract section 7); its Request's live attention lights the
    -- `requestActivity` row instead. #601-a: its one read marker is the
    -- outcome tick — unseen only after somebody else relabelled it.
    CASE
      WHEN ef.outcome_unseen THEN NULL::timestamptz
      ELSE ef.latest_forward_at
    END AS seen_at,
    NULL::text AS source_event_key,
    'beacon'::text AS destination_kind,
    ef.beacon_id AS target_entity_id,
    'relay_received'::text AS presentation_key,
    -- #367: the stage of an accepted helper rides the payload; the outcome
    -- word stays 'helping' so shipped clients keep their sentence.
    jsonb_strip_nulls(jsonb_build_object(
      'helperStage', hs.helper_stage,
      'roleLabel', CASE
        WHEN hs.helper_stage IS NOT NULL THEN NULLIF(btrim(hs.role_label), '')
      END,
      -- #507: who accepted the offer (the author or a steward).
      'actorUserId', CASE
        WHEN hs.helper_stage = 'accepted' THEN hs.acceptor_id
      END,
      -- #665: the helper was admitted by accepting the author's invitation
      -- (a bud invite), not by having an offer accepted.
      'acceptedInvite', CASE
        WHEN hs.helper_stage = 'accepted'
          AND hs.accepted_invite_inviter_id IS NOT NULL THEN true
      END,
      'inviterId', CASE
        WHEN hs.helper_stage = 'accepted' THEN hs.accepted_invite_inviter_id
      END,
      -- #725: a 'notInterested' row that is the viewer's answer to an
      -- author invitation ("Can't make it"), not a dismissed forward: the
      -- viewer's latest invite to this Request was declined.
      'declinedInvite', CASE
        WHEN ef.status = 2
          AND ef.beacon_id NOT IN (SELECT scope.beacon_id FROM scope)
          AND (
            SELECT ai.status
            FROM public.beacon_author_invite ai
            WHERE ai.beacon_id = ef.beacon_id
              AND ai.invitee_id = \$1
            ORDER BY ai.created_at DESC, ai.id DESC
            LIMIT 1
          ) = ${AuthorInviteStatus.declined.code} THEN true
      END
    )) AS presentation_payload,
    NULL::text AS in_app_preference_class,
    'standard'::text AS suppression_class,
    'beacon_content'::text AS access_policy,
    false AS requires_action,
    NULL::text AS attention_thread_key,
    NULL::text AS settlement_kind,
    NULL::timestamptz AS settled_at,
    NULL::text AS settled_by_user_id,
    NULL::text AS settled_by_occurrence_id,
    (
      NOT ef.can_read_content
      AND NOT (
        ef.status IN (3, 4)
        AND ef.can_read_tombstone
      )
    ) AS tombstone_copy,
    NULL::timestamptz AS cleared_at,
    NULL::text AS clear_reason,
    'activity'::text AS surface,
    -- U15R-a / R1: an outcome row is dismissible, but it is not a second
    -- attention object and it never carries the dot — the children it used
    -- to borrow one from now own their own row.
    false AS is_active_attention,
    'forward'::text AS item_kind,
    CASE
      WHEN ef.beacon_id IN (SELECT scope.beacon_id FROM scope) THEN 'helping'
      WHEN ef.status = 1 THEN 'watching'
      WHEN ef.status = 2 THEN 'notInterested'
      WHEN ef.status = 3 THEN 'closedBeforeResponse'
      WHEN ef.status = 4 THEN 'deletedBeforeResponse'
      ELSE NULL::text
    END AS forward_outcome,
    ef.forward_count AS forward_count,
    NULL::int AS digest_count,
    -- U15R-a / R1: "no sub-cards" for every outcome, not only the helping
    -- one. The counts stay reachable — on the Request's own row.
    0 AS event_total,
    0 AS event_unseen_count
  FROM eligible_forward ef
  -- #367: an accepted helper — in scope, with a live offer, admitted to the
  -- Request's room — is told so ('accepted'), and again when the Request
  -- enters Wrapping up ('wrappingUp'). Closed and cancelled Requests carry
  -- no stage and read as plain 'helping'.
  LEFT JOIN LATERAL (
    SELECT
      CASE
        WHEN ef.beacon_status = 5 THEN 'wrappingUp'
        WHEN ef.beacon_status NOT IN (1, 6) THEN 'accepted'
      END AS helper_stage,
      ho.role_label,
      -- #507: the actor of the helper's latest acknowledgement (kind 1).
      (
        SELECT ce.actor_user_id
        FROM public.beacon_commitment_event ce
        WHERE ce.beacon_id = ef.beacon_id
          AND ce.user_id = \$1
          AND ce.kind = 1
        ORDER BY ce.seq DESC
        LIMIT 1
      ) AS acceptor_id,
      -- #665: the latest acknowledgement came from the viewer accepting an
      -- author invite: the invite was accepted in (or after) the same
      -- transaction that recorded it. A later ordinary accept is newer.
      -- The inviter rides along so the client names them, not the author.
      (
        SELECT ai.inviter_id
        FROM public.beacon_author_invite ai
        WHERE ai.beacon_id = ef.beacon_id
          AND ai.invitee_id = \$1
          AND ai.status = 1
          AND ai.resolved_at >= (
            SELECT ce.created_at
            FROM public.beacon_commitment_event ce
            WHERE ce.beacon_id = ef.beacon_id
              AND ce.user_id = \$1
              AND ce.kind = 1
            ORDER BY ce.seq DESC
            LIMIT 1
          )
        ORDER BY ai.resolved_at DESC
        LIMIT 1
      ) AS accepted_invite_inviter_id
    FROM public.beacon_help_offer ho
    WHERE ho.beacon_id = ef.beacon_id
      AND ho.user_id = \$1
      AND ho.status = 0
      AND ef.beacon_id IN (SELECT scope.beacon_id FROM scope)
      AND EXISTS (
        SELECT 1
        FROM public.beacon_participant bp
        WHERE bp.beacon_id = ef.beacon_id
          AND bp.user_id = \$1
          AND bp.room_access = 3
      )
    LIMIT 1
  ) hs ON true''';

  static String get _historyRowsCte =>
      '''
history_rows AS (
  SELECT
    v.*,
    'receipt'::text AS item_kind,
    NULL::text AS forward_outcome,
    NULL::int AS forward_count,
    ${AttentionDismissibleSql.postLifecycleExcluded('v')} AS history_lifecycle_eligible,
    ${AttentionDismissibleSql.historyAttention('v')} AS history_unread
  FROM visible v

  UNION ALL

  -- A close can light the forward's outcome tick after Read all took its
  -- relay receipt out of History Unread. A seen but uncleared receipt is
  -- already counted there.
  -- Use the outbox row type so ordinary receipts retain every stored column.
  SELECT receipt.*, f.tombstone_copy, f.surface,
    f.item_kind, f.forward_outcome, f.forward_count, true, f.seen_at IS NULL
  FROM forward_rows f
  CROSS JOIN LATERAL jsonb_populate_record(
    NULL::public.notification_outbox, to_jsonb(f)
  ) receipt
  WHERE f.forward_outcome = 'closedBeforeResponse'
    AND ${_historyCloseRelayExists('f.beacon_id', 'f.created_at')}
)''';

  static String get _activityPageStreamCte =>
      '''
page_stream AS (
  SELECT $_receiptStreamColumns
  FROM visible v
  WHERE v.surface = 'activity'
    AND (v.beacon_id IS NULL OR ${AttentionDismissibleSql.linkedPersonForwardOffer('v')})
    AND NOT ${AttentionDismissibleSql.fieldPersonLink('v')}

  UNION ALL

  SELECT * FROM forward_rows

  UNION ALL

  SELECT
    ('activity-beacon:' || stats.beacon_id) AS id,
    \$1::text AS account_id,
    'coordination'::text AS category,
    'roomActivityLowPriority'::text AS kind,
    'normal'::text AS priority,
    CASE
      WHEN public.beacon_can_read_content(stats.beacon_id, \$1)
      THEN COALESCE(b.title, '')
      ELSE ''::text
    END AS title,
    ''::text AS body,
    ('/#/view?id=' || stats.beacon_id) AS action_url,
    -- U10c: a synthetic group has no inbox row and therefore no
    -- `first_entry_at`; its entry is the first child that put it on the
    -- surface, which is immutable and does not move when a second arrives.
    -- Post (kind = 1): position is the newest child instead.
    CASE WHEN b.kind = 1 THEN stats.max_created_at
      ELSE stats.min_created_at END AS created_at,
    0 AS collapsed_count,
    stats.beacon_id,
    NULL::text AS coordination_item_id,
    NULL::text AS actor_user_id,
    CASE
      WHEN stats.event_unseen_count > 0 THEN NULL::timestamptz
      ELSE stats.max_created_at
    END AS seen_at,
    NULL::text AS source_event_key,
    'beacon'::text AS destination_kind,
    stats.beacon_id AS target_entity_id,
    'request_status_changed'::text AS presentation_key,
    '{}'::jsonb AS presentation_payload,
    NULL::text AS in_app_preference_class,
    'standard'::text AS suppression_class,
    'beacon_content'::text AS access_policy,
    false AS requires_action,
    NULL::text AS attention_thread_key,
    NULL::text AS settlement_kind,
    NULL::timestamptz AS settled_at,
    NULL::text AS settled_by_user_id,
    NULL::text AS settled_by_occurrence_id,
    NOT public.beacon_can_read_content(stats.beacon_id, \$1) AS tombstone_copy,
    NULL::timestamptz AS cleared_at,
    NULL::text AS clear_reason,
    'activity'::text AS surface,
    (stats.event_unseen_count > 0) AS is_active_attention,
    'requestActivity'::text AS item_kind,
    NULL::text AS forward_outcome,
    NULL::int AS forward_count,
    NULL::int AS digest_count,
    stats.event_total,
    stats.event_unseen_count
  FROM beacon_activity_stats stats
  JOIN public.beacon b ON b.id = stats.beacon_id
  WHERE stats.event_total > 0
    AND stats.beacon_id NOT IN (SELECT beacon_id FROM eligible_representative)
    -- U15R-a / R1: deliberately *not* gated on `tombstone_dismissed_at`.
    -- Putting the memory away is not a decision about what the Request does
    -- next. The tombstone itself stays gone — `eligible_forward` still
    -- excludes it — so nothing is resurrected here; only live attention that
    -- the tab is already counting becomes reachable again.
    AND stats.beacon_id NOT IN (SELECT scope.beacon_id FROM scope)

  UNION ALL

  SELECT
    'watching-digest'::text AS id,
    \$1::text AS account_id,
    'ambient'::text AS category,
    'roomActivityLowPriority'::text AS kind,
    'low'::text AS priority,
    ''::text AS title,
    ''::text AS body,
    ''::text AS action_url,
    digest.max_created_at AS created_at,
    0 AS collapsed_count,
    NULL::text AS beacon_id,
    NULL::text AS coordination_item_id,
    NULL::text AS actor_user_id,
    NULL::timestamptz AS seen_at,
    NULL::text AS source_event_key,
    NULL::text AS destination_kind,
    NULL::text AS target_entity_id,
    'request_status_changed'::text AS presentation_key,
    '{}'::jsonb AS presentation_payload,
    NULL::text AS in_app_preference_class,
    'standard'::text AS suppression_class,
    'legacy'::text AS access_policy,
    false AS requires_action,
    NULL::text AS attention_thread_key,
    NULL::text AS settlement_kind,
    NULL::timestamptz AS settled_at,
    NULL::text AS settled_by_user_id,
    NULL::text AS settled_by_occurrence_id,
    false AS tombstone_copy,
    NULL::timestamptz AS cleared_at,
    NULL::text AS clear_reason,
    'activity'::text AS surface,
    true AS is_active_attention,
    'watchingDigest'::text AS item_kind,
    NULL::text AS forward_outcome,
    NULL::int AS forward_count,
    digest.beacon_count AS digest_count,
    NULL::int AS event_total,
    NULL::int AS event_unseen_count
  FROM (
    SELECT
      MAX(v.created_at) AS max_created_at,
      COUNT(DISTINCT ii.beacon_id)::int AS beacon_count
    FROM public.inbox_item ii
    INNER JOIN visible v
      ON v.beacon_id = ii.beacon_id
     AND ${AttentionDismissibleSql.activeOptional('v')}
     AND ${AttentionDismissibleSql.primaryPlacement('v')}
     AND ${AttentionDismissibleSql.postLifecycleExcluded('v')}
     AND v.created_at > ii.latest_forward_at
    WHERE ii.user_id = \$1
      AND ii.status = 1
      AND ii.beacon_id NOT IN (SELECT scope.beacon_id FROM scope)
  ) digest
  WHERE digest.beacon_count > 0
)''';

  @override
  Future<AttentionFeed> attentionFeed({
    required String accountId,
    required AttentionFeedView view,
    AttentionCursor? cursor,
    String? search,
    AttentionSurface? surface,
    int limit = 50,
    String? receiptId,
  }) async {
    await StatementReviewDeliveryRepository(_database).reconcile([accountId]);
    final boundedLimit = limit.clamp(1, 100);
    final variables = <Variable>[
      Variable<String>(accountId),
      Variable<String>(view.name),
      Variable<String>(search),
      Variable<String>(surface?.name),
    ];
    final cursorClause = StringBuffer();
    final streamAlias = surface == AttentionSurface.activity
        ? 'stream'
        : 'history';
    final actorNameMatch =
        '''
EXISTS (
      SELECT 1 FROM public."user" actor
      WHERE actor.id = $streamAlias.actor_user_id
        AND strpos(lower(actor.display_name), lower(\$3)) > 0
    )''';
    if (cursor != null) {
      variables
        ..add(Variable<String>(cursor.createdAt.toUtc().toIso8601String()))
        ..add(Variable<String>(cursor.id));
      cursorClause.write(
        '''
AND (
  $streamAlias.created_at < \$5::timestamptz
  OR ($streamAlias.created_at = \$5::timestamptz AND $streamAlias.id < \$6)
)''',
      );
    }
    if (receiptId != null) {
      variables.add(Variable<String>(receiptId));
      cursorClause.write('AND $streamAlias.id = \$${variables.length}');
    }
    variables.add(Variable<int>(boundedLimit + 1));
    final limitParameter = '\$${variables.length}';

    final pageCte = surface == AttentionSurface.activity
        ? '''
$_activityPageStreamCte,
page AS (
  SELECT stream.*
  FROM page_stream stream
  WHERE (
    \$2 = 'all'
    OR (\$2 = 'unread' AND stream.is_active_attention)
    OR (\$2 = 'needsYou' AND ${AttentionDismissibleSql.liveObligation('stream')})
  )
  AND (
    \$3::text IS NULL
    OR to_tsvector(
      'simple',
      coalesce(stream.presentation_payload ->> 'eventType', '') || ' ' ||
      coalesce(stream.presentation_payload ->> 'beaconId', '') || ' ' ||
      coalesce(stream.presentation_payload ->> 'coordinationItemId', '') || ' ' ||
      coalesce(stream.presentation_payload ->> 'targetEntityId', '') || ' ' ||
      coalesce(stream.presentation_payload ->> 'messageId', '')
    ) @@ websearch_to_tsquery('simple', \$3)
    OR $actorNameMatch
  )
  $cursorClause
  ORDER BY stream.created_at DESC, stream.id DESC
  LIMIT $limitParameter
)'''
        : '''
page AS (
  SELECT history.*
  FROM history_rows history
  WHERE (
    \$2 = 'all'
    OR (\$2 = 'unread' AND history.history_unread)
    OR (\$2 = 'needsYou' AND ${AttentionDismissibleSql.liveObligation('history')})
  )
  AND (
    \$3::text IS NULL
    OR to_tsvector(
      'simple',
      coalesce(history.presentation_payload ->> 'eventType', '') || ' ' ||
      coalesce(history.presentation_payload ->> 'beaconId', '') || ' ' ||
      coalesce(history.presentation_payload ->> 'coordinationItemId', '') || ' ' ||
      coalesce(history.presentation_payload ->> 'targetEntityId', '') || ' ' ||
      coalesce(history.presentation_payload ->> 'messageId', '')
    ) @@ websearch_to_tsquery('simple', \$3)
    OR $actorNameMatch
  )
  AND CASE WHEN \$4::text = 'fieldPersonLinks'
    THEN ${AttentionDismissibleSql.fieldPersonLink('history')}
    ELSE NOT ${AttentionDismissibleSql.fieldPersonLink('history')}
      AND (\$4::text IS NULL OR history.surface = \$4)
  END
    $cursorClause
  ORDER BY history.created_at DESC, history.id DESC
  LIMIT $limitParameter
)''';

    final rows = await _database.customSelect(
      '''
WITH $_visibleWithSurfaceCte,
${surface == AttentionSurface.activity ? _activityGroupingCtes : _requestEntryCte},
$_forwardRowsCtes,
$_historyRowsCte,
summary AS (
  SELECT COUNT(*) FILTER (
    WHERE v.history_unread
      AND (\$4::text IS NULL OR v.surface = \$4)
  )::int AS unread_total,
  COUNT(*) FILTER (
    WHERE ${AttentionDismissibleSql.liveObligation('v')}
  )::int AS needs_you_total
  FROM history_rows v
),
$pageCte
SELECT summary.unread_total, summary.needs_you_total, page.*
FROM summary
LEFT JOIN LATERAL (SELECT * FROM page) page ON true
ORDER BY page.created_at DESC NULLS LAST, page.id DESC NULLS LAST
''',
      variables: variables,
    ).get();

    final unreadTotal = rows.isEmpty ? 0 : rows.first.read<int>('unread_total');
    final needsYouTotal = rows.isEmpty
        ? 0
        : rows.first.read<int>('needs_you_total');
    var items = <AttentionReceipt>[
      for (final row in rows)
        if (row.data['id'] != null) _mapRow(row),
    ];
    final hasMore = items.length > boundedLimit;
    if (hasMore) {
      items = items.sublist(0, boundedLimit);
    }
    if (surface == AttentionSurface.activity) {
      items = await _attachActivityEventPreviews(
        accountId: accountId,
        items: items,
      );
      items = await _attachGroupedProvenance(
        accountId: accountId,
        items: items,
      );
    }
    items = await attachFeedbackPeers(_database, items);
    items = await _attachBeaconTitles(accountId: accountId, items: items);
    final nextCursor = hasMore && items.isNotEmpty
        ? AttentionCursor(
            createdAt: items.last.createdAt,
            id: items.last.id,
          )
        : null;

    return AttentionFeed(
      summary: AttentionSummary(
        unreadTotal: unreadTotal,
        needsYouTotal: needsYouTotal,
      ),
      page: AttentionPage(items: items, nextCursor: nextCursor),
    );
  }

  /// One listed feedback card, exactly as the feed shows it.
  Future<AttentionReceipt?> feedbackCard({
    required String accountId,
    required String receiptId,
  }) async {
    final feed = await attentionFeed(
      accountId: accountId,
      view: AttentionFeedView.all,
      surface: AttentionSurface.activity,
      receiptId: receiptId,
    );
    return feed.page.items
        .where((i) => i.presentationKey == kFeedbackPromptPresentationKey)
        .singleOrNull;
  }

  AttentionReceipt _mapRow(QueryRow row) {
    final tombstoneCopy = row.read<bool>('tombstone_copy');
    final destinationName = row.readNullable<String>('destination_kind');
    final preferenceName = row.readNullable<String>(
      'in_app_preference_class',
    );
    final historyLifecycleEligible =
        row.data.containsKey('history_lifecycle_eligible')
        ? row.read<bool>('history_lifecycle_eligible')
        : null;
    final forwardOutcome = row.readNullable<String>('forward_outcome');
    final historyClosure =
        historyLifecycleEligible == true &&
        forwardOutcome == 'closedBeforeResponse';
    final presentationPayload = _readJsonObject(row, 'presentation_payload');
    return AttentionReceipt(
      id: row.read<String>('id'),
      accountId: row.read<String>('account_id'),
      category:
          notificationCategoryFromName(row.read<String>('category')) ??
          NotificationCategory.coordination,
      kind: _kindFromName(row.read<String>('kind')),
      priority: _priorityFromName(row.read<String>('priority')),
      title: tombstoneCopy
          ? kBeaconUnavailableNotificationTitle
          : row.read<String>('title'),
      body: tombstoneCopy
          ? kBeaconUnavailableNotificationBody
          : row.read<String>('body'),
      actionUrl: row.read<String>('action_url'),
      createdAt: readRowTimestamp(row, 'created_at')!,
      collapsedCount: row.read<int>('collapsed_count'),
      beaconId: row.readNullable<String>('beacon_id'),
      coordinationItemId: row.readNullable<String>('coordination_item_id'),
      actorUserId: row.readNullable<String>('actor_user_id'),
      seenAt: readRowTimestamp(row, 'seen_at'),
      sourceEventKey: row.readNullable<String>('source_event_key'),
      destinationKind: destinationName == null
          ? null
          : _destinationFromName(destinationName),
      targetEntityId: row.readNullable<String>('target_entity_id'),
      presentationKey: historyClosure
          ? 'request_status_changed'
          : row.readNullable<String>('presentation_key'),
      presentationPayload: historyClosure
          ? {...presentationPayload, 'toStatus': BeaconStatus.closed.name}
          : presentationPayload,
      inAppPreferenceClass: preferenceName == null
          ? null
          : _preferenceFromName(preferenceName),
      suppressionClass: AttentionSuppressionClass.values.firstWhere(
        (value) => value.name == row.read<String>('suppression_class'),
        orElse: () => AttentionSuppressionClass.standard,
      ),
      accessPolicy: attentionAccessPolicyFromWireName(
        row.read<String>('access_policy'),
      ),
      requiresAction: row.read<bool>('requires_action'),
      attentionThreadKey: row.readNullable<String>('attention_thread_key'),
      settlementKind: row.readNullable<String>('settlement_kind') == null
          ? null
          : attentionSettlementKindFromWireName(
              row.read<String>('settlement_kind'),
            ),
      settledAt: readRowTimestamp(row, 'settled_at'),
      settledByUserId: row.readNullable<String>('settled_by_user_id'),
      settledByOccurrenceId: row.readNullable<String>(
        'settled_by_occurrence_id',
      ),
      clearedAt: readRowTimestamp(row, 'cleared_at'),
      clearReason: row.data.containsKey('clear_reason')
          ? row.readNullable<String>('clear_reason')
          : null,
      historyLifecycleEligible: historyLifecycleEligible,
      surface: attentionSurfaceFromWireName(row.read<String>('surface')),
      itemKind: row.data['item_kind'] == null
          ? AttentionItemKind.receipt
          : attentionItemKindFromWireName(row.read<String>('item_kind')),
      forwardOutcome: forwardOutcome,
      forwardCount: row.readNullable<int>('forward_count'),
      digestCount: row.readNullable<int>('digest_count'),
      eventTotal: row.data['event_total'] == null
          ? null
          : row.readNullable<int>('event_total'),
      eventUnseenCount: row.data['event_unseen_count'] == null
          ? null
          : row.readNullable<int>('event_unseen_count'),
    );
  }

  Future<List<AttentionReceipt>> _attachActivityEventPreviews({
    required String accountId,
    required List<AttentionReceipt> items,
  }) async {
    final beaconIds = <String>{
      for (final item in items)
        // U15R-a / R1: only the Request's own row. An outcome row carries no
        // sub-cards at all (owner decision B), helping or not, so it is not a
        // preview destination — previously every non-helping outcome got one.
        if (item.beaconId != null &&
            item.itemKind == AttentionItemKind.requestActivity &&
            (item.eventTotal ?? 0) > 0)
          item.beaconId!,
    };
    if (beaconIds.isEmpty) {
      return items;
    }
    final byBeacon = await _loadActivityChildReceipts(
      accountId: accountId,
      beaconIds: beaconIds,
      limitPerBeacon: kActivityEventPreviewCap,
      cardPreview: true,
    );
    return [
      for (final item in items)
        // U15R-a / R1: keyed on the *item*, not merely on its Request — an
        // outcome row shares a `beaconId` with the Request's own row and must
        // not inherit its sub-cards.
        if (item.itemKind == AttentionItemKind.requestActivity &&
            item.beaconId != null &&
            byBeacon.containsKey(item.beaconId))
          item.copyWith(eventsPreview: byBeacon[item.beaconId]!)
        else
          item,
    ];
  }

  /// [AttentionReceipt.beaconTitle] for every row on this page that names a
  /// Request, including the event previews of grouped rows, plus the Post
  /// fields ([AttentionReceipt.beaconKind], [AttentionReceipt.postRootExcerpt],
  /// [AttentionReceipt.postRootImageId]).
  ///
  /// Attached after paging for the same reason the provenance is: one query
  /// for the page, not a join inside the stream projection. Gated on
  /// `beacon_can_read_content`, the predicate that already decides
  /// [AttentionReceipt.title]; an unreadable Request yields no title and no
  /// root excerpt or image. A Post has no title: its description is its root
  /// message, cut at 140 characters, and the first image attached to it.
  static String? _relatedBeaconId(AttentionReceipt item) {
    final id = item.presentationPayload['relatedBeaconId'];
    return id is String && id.isNotEmpty ? id : null;
  }

  Future<List<AttentionReceipt>> _attachBeaconTitles({
    required String accountId,
    required List<AttentionReceipt> items,
  }) async {
    final beaconIds = <String>{
      for (final item in items) ...[
        if (item.beaconId != null) item.beaconId!,
        for (final event in item.eventsPreview)
          if (event.beaconId != null) event.beaconId!,
        ?_relatedBeaconId(item),
        for (final event in item.eventsPreview) ?_relatedBeaconId(event),
      ],
    };
    if (beaconIds.isEmpty) {
      return items;
    }
    final ids = beaconIds.toList(growable: false);
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(',');
    final rows = await _database
        .customSelect(
          '''
SELECT
  b.id AS beacon_id,
  CASE
    WHEN public.beacon_can_read_content(b.id, \$1)
    THEN nullif(trim(b.title), '')
  END AS beacon_title,
  b.kind AS beacon_kind,
  CASE
    WHEN public.beacon_can_read_content(b.id, \$1)
    THEN left(root.body, 140)
  END AS post_root_excerpt,
  CASE
    WHEN public.beacon_can_read_content(b.id, \$1)
    THEN (
      SELECT a.image_id::text
      FROM public.beacon_room_message_attachment a
      WHERE a.message_id = root.id
        AND a.kind = 1
        AND a.image_id IS NOT NULL
      ORDER BY a."position", a.id
      LIMIT 1
    )
  END AS post_root_image_id
FROM public.beacon b
LEFT JOIN public.beacon_room_message root
  ON root.id = b.post_root_message_id
WHERE b.id IN ($placeholders)
''',
          variables: [
            Variable<String>(accountId),
            ...ids.map(Variable<String>.new),
          ],
        )
        .get();
    final byId = {for (final row in rows) row.read<String>('beacon_id'): row};
    AttentionReceipt withTitle(AttentionReceipt item) {
      final relatedId = _relatedBeaconId(item);
      final relatedTitle = relatedId == null
          ? null
          : byId[relatedId]?.readNullable<String>('beacon_title');
      final row = item.beaconId == null ? null : byId[item.beaconId];
      if (row == null) return item.copyWith(relatedBeaconTitle: relatedTitle);
      return item.copyWith(
        relatedBeaconTitle: relatedTitle,
        beaconTitle: row.readNullable<String>('beacon_title'),
        beaconKind: BeaconKind.fromValue(row.read<int>('beacon_kind')),
        postRootExcerpt: row.readNullable<String>('post_root_excerpt'),
        postRootImageId: row.readNullable<String>('post_root_image_id'),
      );
    }

    return [
      for (final item in items)
        withTitle(item).copyWith(
          eventsPreview: [
            for (final event in item.eventsPreview) withTitle(event),
          ],
        ),
    ];
  }

  /// U10d — §0.1a provenance for the grouped `beacon:` rows on this page.
  ///
  /// Attached after paging rather than projected inside `page_stream`, for the
  /// same reason [_attachActivityEventPreviews] is: the provenance body walks
  /// the forward edges and the MR scores per Request, and doing that for every
  /// eligible Request before the `LIMIT` would pay for rows nobody asked for.
  ///
  /// **Authorization.** Everything here hangs off one call to the existing
  /// content wall, `beacon_can_read_content` — the same predicate the
  /// projection already uses to decide [AttentionReceipt.title] and the
  /// tombstone copy. A Request the viewer cannot read yields no senders, no
  /// count, no header identity and no forward affordance. Blocked forwarders
  /// are dropped a level deeper, inside `attention_provenance_data`, so they
  /// leave the count as well as the list — a number that reveals a hidden
  /// person is still a leak.
  Future<List<AttentionReceipt>> _attachGroupedProvenance({
    required String accountId,
    required List<AttentionReceipt> items,
  }) async {
    final beaconIds = <String>{
      for (final item in items)
        if (item.beaconId != null &&
            (item.itemKind == AttentionItemKind.forward ||
                item.itemKind == AttentionItemKind.requestActivity))
          item.beaconId!,
    };
    if (beaconIds.isEmpty) {
      return items;
    }
    final ids = beaconIds.toList(growable: false);
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(',');
    final rows = await _database
        .customSelect(
          '''
WITH readable AS (
  SELECT
    b.id AS beacon_id,
    b.user_id AS author_id,
    b.title AS beacon_title,
    b.end_at AS beacon_end_at,
    b.status AS beacon_status,
    ii.context AS inbox_context,
    public.beacon_can_read_content(b.id, \$1) AS can_read_content
  FROM public.beacon b
  LEFT JOIN public.inbox_item ii
    ON ii.beacon_id = b.id AND ii.user_id = \$1
  WHERE b.id IN ($placeholders)
)
SELECT
  readable.beacon_id,
  CASE
    -- The author's own beacon has no forwarders to show; skipping it also
    -- spares the MR score walk for every Post notice the author receives.
    WHEN readable.can_read_content
      AND readable.author_id IS DISTINCT FROM \$1
    THEN public.attention_provenance_data(
      readable.beacon_id,
      \$1,
      \$1,
      readable.inbox_context,
      true
    )::text
  END AS provenance_json,
  CASE WHEN readable.can_read_content THEN readable.author_id END
    AS beacon_author_id,
  CASE
    WHEN readable.can_read_content
    THEN coalesce(nullif(trim(author.display_name), ''), '')
  END AS beacon_author_name,
  CASE WHEN readable.can_read_content THEN author.image_id::text END
    AS beacon_author_image_id,
  CASE
    WHEN readable.can_read_content
    THEN coalesce(
      b.cover_image_id,
      (
        SELECT bi.image_id
        FROM public.beacon_image bi
        WHERE bi.beacon_id = readable.beacon_id
        ORDER BY bi.position ASC, bi.image_id ASC
        LIMIT 1
      )
    )::text
  END AS beacon_image_id,
  CASE WHEN readable.can_read_content THEN readable.beacon_end_at END
    AS beacon_end_at,
  (
    readable.can_read_content
    AND readable.beacon_status IN (${AttentionDismissibleSql.forwardableStatusList})
  ) AS allows_forward
FROM readable
JOIN public.beacon b ON b.id = readable.beacon_id
JOIN public."user" author ON author.id = readable.author_id
''',
          variables: [
            Variable<String>(accountId),
            ...ids.map(Variable<String>.new),
          ],
        )
        .get();

    final byBeacon = {
      for (final row in rows)
        row.read<String>('beacon_id'): (
          provenanceJson: _forwardProvenance(
            row.readNullable<String>('provenance_json'),
          ),
          beaconAuthorId: row.readNullable<String>('beacon_author_id'),
          beaconAuthorName: row.readNullable<String>('beacon_author_name'),
          beaconAuthorImageId: row.readNullable<String>(
            'beacon_author_image_id',
          ),
          beaconImageId: row.readNullable<String>('beacon_image_id'),
          beaconEndAt: readRowTimestamp(row, 'beacon_end_at'),
          allowsForward: row.read<bool>('allows_forward'),
        ),
    };

    return [
      for (final item in items)
        if (byBeacon[item.beaconId] case final provenance?
            when item.itemKind == AttentionItemKind.forward ||
                item.itemKind == AttentionItemKind.requestActivity)
          item.copyWith(
            provenanceJson: provenance.provenanceJson,
            beaconAuthorId: provenance.beaconAuthorId,
            beaconAuthorName: provenance.beaconAuthorName,
            beaconAuthorImageId: provenance.beaconAuthorImageId,
            beaconImageId: provenance.beaconImageId,
            beaconEndAt: provenance.beaconEndAt,
            allowsForward: provenance.allowsForward,
          )
        else
          item,
    ];
  }

  /// [cardPreview] — #189 rev 2, the For You card's zones. Instead of the
  /// newest [limitPerBeacon] events overall, a Request gets up to
  /// [kActivityPersonalPreviewCap] *personal* events (its «вам» zone, grouped
  /// per sender by the card) plus its single newest *general* event (the
  /// card's one change line). A deadline change never makes the change line:
  /// it only recolours the header deadline.
  Future<Map<String, List<AttentionReceipt>>> _loadActivityChildReceipts({
    required String accountId,
    required Set<String> beaconIds,
    required int limitPerBeacon,
    AttentionCursor? cursor,
    bool cardPreview = false,
  }) async {
    if (beaconIds.isEmpty) {
      return const {};
    }
    final ids = beaconIds.toList(growable: false);
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(',');
    final variables = <Variable>[
      Variable<String>(accountId),
      ...ids.map(Variable<String>.new),
    ];
    final cursorClause = StringBuffer();
    if (cursor != null && beaconIds.length == 1) {
      variables
        ..add(Variable<String>(cursor.createdAt.toUtc().toIso8601String()))
        ..add(Variable<String>(cursor.id));
      final createdAtParam = '\$${variables.length - 1}';
      final idParam = '\$${variables.length}';
      cursorClause.write(
        '''
AND (
  v.created_at < $createdAtParam::timestamptz
  OR (v.created_at = $createdAtParam::timestamptz AND v.id < $idParam)
)''',
      );
    }
    // The card preview selects by zone instead of by count, so it binds no
    // limit: an unused parameter is an error, not a no-op.
    if (!cardPreview) variables.add(Variable<int>(limitPerBeacon));
    final limitParam = '\$${variables.length}';
    const isForwardHelped =
        "COALESCE((v.presentation_payload ->> 'eventType') = 'forwardHelped', false)";
    final rows = await _database.customSelect(
      '''
WITH $_visibleWithSurfaceCte,
${AttentionDismissibleSql.eligiblePinned},
ranked AS (
  SELECT
    $_visibleStreamColumns,
    'receipt'::text AS item_kind,
    NULL::text AS forward_outcome,
    NULL::int AS forward_count,
    NULL::int AS digest_count,
    NULL::int AS event_total,
    NULL::int AS event_unseen_count,
    ${AttentionDismissibleSql.addressedToViewer('v')} AS is_personal,
    $isForwardHelped AS is_forward_helped,
    ROW_NUMBER() OVER (
      PARTITION BY v.beacon_id
      ORDER BY v.created_at DESC, v.id DESC
    ) AS rn,
    ROW_NUMBER() OVER (
      -- Forwarding thanks have their own slot, outside the personal cap.
      PARTITION BY v.beacon_id, ${AttentionDismissibleSql.addressedToViewer('v')},
        $isForwardHelped
      ORDER BY v.created_at DESC, v.id DESC
    ) AS zone_rn,
    ROW_NUMBER() OVER (
      PARTITION BY v.beacon_id, ${AttentionDismissibleSql.addressedToViewer('v')},
        (v.presentation_key = 'deadline_changed')
      ORDER BY v.created_at DESC, v.id DESC
    ) AS change_rn
  FROM visible v
  WHERE v.surface = 'activity'
    AND v.beacon_id IN ($placeholders)
    AND ${AttentionDismissibleSql.relayShellExcluded('v')}
    -- #189: optional events only — For You never carries an obligation.
    AND ${AttentionDismissibleSql.activeOptional('v')}
    AND ${AttentionDismissibleSql.forYouEligible('v')}
    -- The preview is the expansion of `event_total`, so it is filtered by the
    -- same rule that produced that number. The Request's own log — History and
    -- the Request timeline — is a different query and keeps every notice.
    AND ${AttentionDismissibleSql.primaryPlacement('v')}
    -- Plan C6: the same fold as `activity_child_receipts`.
    AND NOT ${AttentionDismissibleSql.foldedInviteReceipt('v')}
    $cursorClause
)
SELECT *
FROM ranked
WHERE ${cardPreview ? '''
  ranked.is_forward_helped
  OR (ranked.is_personal AND ranked.zone_rn <= $kActivityPersonalPreviewCap)
  OR (
    NOT ranked.is_personal
    AND ranked.presentation_key IS DISTINCT FROM 'deadline_changed'
    AND ranked.change_rn = 1
  )''' : 'rn <= $limitParam'}
ORDER BY beacon_id, created_at DESC, id DESC
''',
      variables: variables,
    ).get();

    final byBeacon = <String, List<AttentionReceipt>>{};
    for (final row in rows) {
      final receipt = _mapRow(row);
      final beaconId = receipt.beaconId;
      if (beaconId == null) {
        continue;
      }
      byBeacon.putIfAbsent(beaconId, () => []).add(receipt);
    }
    return byBeacon;
  }

  @override
  Future<ActivityOfferPage> activityOffers({
    required String accountId,
    AttentionCursor? cursor,
    int limit = 20,
    String? beaconId,
  }) async {
    final boundedLimit = limit.clamp(1, 100);
    final variables = <Variable>[Variable<String>(accountId)];
    final cursorClause = StringBuffer();
    if (cursor != null) {
      variables
        ..add(Variable<String>(cursor.createdAt.toUtc().toIso8601String()))
        ..add(Variable<String>(cursor.id));
      cursorClause.write(
        '''
AND (
  ranked.list_position_at < \$2::timestamptz
  OR (
    ranked.list_position_at = \$2::timestamptz
    AND ranked.beacon_id < \$3
  )
)''',
      );
    }
    // #725 — one Request's row, for a live arrival.
    if (beaconId != null) {
      variables.add(Variable<String>(beaconId));
      cursorClause.write('\nAND ranked.beacon_id = \$${variables.length}');
    }
    variables.add(Variable<int>(boundedLimit + 1));
    final limitParam = '\$${variables.length}';

    final rows = await _database.customSelect(
      '''
WITH $_visibleWithSurfaceCte,
$_activityGroupingCtes,
ranked AS (
  SELECT
    ep.beacon_id,
    ii.latest_forward_at,
    -- U10c: the pinned zone is ordered by the *position* key and never by
    -- the latest-event key. `effective_activity_at` survives as the
    -- latest-event key because a card still has to say how fresh its noise
    -- is; it is no longer what decides where the card sits.
    COALESCE(re.first_entry_at, ii.latest_forward_at) AS list_position_at,
    GREATEST(
      ii.latest_forward_at,
      COALESCE(stats.max_created_at, ii.latest_forward_at)
    ) AS effective_activity_at,
    COALESCE(stats.event_total, 0) AS event_total,
    COALESCE(stats.event_unseen_count, 0) AS event_unseen_count,
    EXISTS (
      SELECT 1
      FROM visible act
      WHERE act.beacon_id = ep.beacon_id
        AND act.surface = 'activity'
        AND ${AttentionDismissibleSql.activeOptional('act')}
        AND ${AttentionDismissibleSql.primaryPlacement('act')}
        AND ${AttentionDismissibleSql.planObligationExcluded('act')}
        AND NOT ${AttentionDismissibleSql.quietReceipt('act')}
    ) AS unseen,
    -- Plan C6: at most one pending invite per (Request, invitee), by the
    -- `beacon_author_invite_pending_beacon_uq` index.
    (
      SELECT bai.id
      FROM public.beacon_author_invite bai
      WHERE bai.beacon_id = ep.beacon_id
        AND bai.invitee_id = \$1
        AND bai.status = 0
    ) AS invite_id,
    -- #725: the viewer's latest invite to this Request was declined, the
    -- rule the Activity row's `declinedInvite` uses.
    COALESCE((
      SELECT ai.status = ${AuthorInviteStatus.declined.code}
      FROM public.beacon_author_invite ai
      WHERE ai.beacon_id = ep.beacon_id
        AND ai.invitee_id = \$1
      ORDER BY ai.created_at DESC, ai.id DESC
      LIMIT 1
    ), false) AS declined_invite
  FROM normal_pinned ep
  JOIN public.inbox_item ii
    ON ii.user_id = \$1
   AND ii.beacon_id = ep.beacon_id
  LEFT JOIN request_entry re ON re.beacon_id = ep.beacon_id
  LEFT JOIN beacon_activity_stats stats ON stats.beacon_id = ep.beacon_id
)
SELECT *
FROM ranked
WHERE true
  $cursorClause
ORDER BY ranked.list_position_at DESC, ranked.beacon_id DESC
LIMIT $limitParam
''',
      variables: variables,
    ).get();

    // #725 — a one-Request read is a live arrival asking for its row's
    // facts; the zone's total is irrelevant there, so it is not counted
    // (`totalCount` is then the number of rows returned, 0 or 1).
    final int totalCount;
    if (beaconId != null) {
      totalCount = rows.length.clamp(0, boundedLimit);
    } else {
      final countRow = await _database
          .customSelect(
            '''
WITH $_visibleWithSurfaceCte,
$_activityGroupingCtes
SELECT COUNT(*)::int AS total_count
FROM normal_pinned
''',
            variables: [Variable<String>(accountId)],
          )
          .getSingle();
      totalCount = countRow.read<int>('total_count');
    }

    var sortRows = [
      for (final row in rows)
        ActivityOfferSortRow(
          beaconId: row.read<String>('beacon_id'),
          listPositionAt: readRowTimestamp(row, 'list_position_at')!,
          effectiveActivityAt: readRowTimestamp(row, 'effective_activity_at')!,
          latestForwardAt: readRowTimestamp(row, 'latest_forward_at')!,
          unseen: row.read<bool>('unseen'),
          eventTotal: row.read<int>('event_total'),
          eventUnseenCount: row.read<int>('event_unseen_count'),
          inviteId: row.readNullable<String>('invite_id'),
          declinedInvite: row.read<bool>('declined_invite'),
        ),
    ];
    final hasMore = sortRows.length > boundedLimit;
    if (hasMore) {
      sortRows = sortRows.sublist(0, boundedLimit);
    }

    final previews = await _loadActivityChildReceipts(
      accountId: accountId,
      beaconIds: {
        for (final row in sortRows)
          if (row.eventTotal > 0) row.beaconId,
      },
      limitPerBeacon: kActivityEventPreviewCap,
      cardPreview: true,
    );
    final items = [
      for (final row in sortRows)
        row.copyWith(eventsPreview: previews[row.beaconId] ?? const []),
    ];
    final nextCursor = hasMore
        ? AttentionCursor(
            createdAt: items.last.listPositionAt,
            id: items.last.beaconId,
          )
        : null;
    return ActivityOfferPage(
      items: items,
      totalCount: totalCount,
      nextCursor: nextCursor,
    );
  }

  @override
  Future<ActivityQuietForwardPage> activityQuietForwards({
    required String accountId,
    AttentionCursor? cursor,
    int limit = 20,
  }) async {
    final boundedLimit = limit.clamp(1, 100);
    final rows = await _database
        .customSelect(
          '''
WITH ${AttentionDismissibleSql.visibleWithSurface},
${AttentionDismissibleSql.eligiblePinned},
unanswered AS (
  SELECT beacon_id FROM eligible_pinned
  UNION
  -- A Post is here for as long as its arrival would be in the stream.
  SELECT v.beacon_id
  FROM visible v
  JOIN public.beacon post ON post.id = v.beacon_id AND post.kind = 1
  WHERE v.surface = 'activity'
    AND NOT v.tombstone_copy
    AND ${AttentionDismissibleSql.forwardArrivalV}
    AND ${AttentionDismissibleSql.activeOptionalV}
    AND ${AttentionDismissibleSql.primaryPlacementV}
    AND ${AttentionDismissibleSql.postMuteExcludedV}
    AND ${AttentionDismissibleSql.postLifecycleExcludedV}
),
quiet AS (
  SELECT
    v.beacon_id,
    b.kind,
    -- When it first reached the viewer: a later forward does not move it.
    (
      SELECT MIN(e.created_at)
      FROM public.beacon_forward_edge e
      WHERE e.beacon_id = v.beacon_id AND e.recipient_id = \$1
    ) AS list_position_at
  FROM unanswered v
  JOIN public.beacon b ON b.id = v.beacon_id
  WHERE ${AttentionDismissibleSql.quietItemV}
),
page AS (
  SELECT quiet.*
  FROM quiet
  WHERE \$2::timestamptz IS NULL
    OR (quiet.list_position_at, quiet.beacon_id) < (\$2::timestamptz, \$3::text)
  ORDER BY quiet.list_position_at DESC, quiet.beacon_id DESC
  LIMIT \$4
)
SELECT
  (SELECT COUNT(*) FROM quiet)::int AS total_count,
  v.*,
  (
    SELECT jsonb_agg(
      jsonb_build_object('id', u.id, 'displayName', u.display_name)
      ORDER BY e.created_at, e.id
    )::text
    FROM public."user" u, ${AttentionDismissibleSql.countedForwardsV}
      AND u.id = e.sender_id
  ) AS senders
FROM (SELECT 1) one
LEFT JOIN page v ON true
ORDER BY v.list_position_at DESC, v.beacon_id DESC
''',
          variables: [
            Variable<String>(accountId),
            Variable<String>(cursor?.createdAt.toUtc().toIso8601String()),
            Variable<String>(cursor?.id),
            Variable<int>(boundedLimit + 1),
          ],
        )
        .get();
    final found = [
      for (final row in rows)
        if (row.data['beacon_id'] != null) _quietForward(row),
    ];
    final items = found.take(boundedLimit).toList();
    return ActivityQuietForwardPage(
      items: items,
      totalCount: rows.first.read<int>('total_count'),
      nextCursor: found.length > boundedLimit
          ? AttentionCursor(
              createdAt: items.last.listPositionAt,
              id: items.last.beaconId,
            )
          : null,
    );
  }

  static ActivityQuietForward _quietForward(QueryRow row) {
    final senders = [
      for (final sender in jsonDecode(row.read<String>('senders')) as List)
        (
          id: (sender as Map)['id'] as String,
          displayName: sender['displayName'] as String,
        ),
    ];
    return ActivityQuietForward(
      beaconId: row.read<String>('beacon_id'),
      kind: BeaconKind.fromValue(row.read<int>('kind')),
      listPositionAt: readRowTimestamp(row, 'list_position_at')!,
      senders: senders,
      totalDistinctSenders: senders.length,
    );
  }

  @override
  Future<AttentionPage> attentionRequestHistory({
    required String accountId,
    required String beaconId,
    AttentionCursor? cursor,
    int limit = 50,
  }) async {
    final boundedLimit = limit.clamp(1, 100);
    final variables = <Variable>[
      Variable<String>(accountId),
      Variable<String>(beaconId),
    ];
    final cursorClause = StringBuffer();
    if (cursor != null) {
      variables
        ..add(Variable<String>(cursor.createdAt.toUtc().toIso8601String()))
        ..add(Variable<String>(cursor.id));
      final createdAtParam = '\$${variables.length - 1}';
      final idParam = '\$${variables.length}';
      cursorClause.write(
        '''
AND (
  v.created_at < $createdAtParam::timestamptz
  OR (v.created_at = $createdAtParam::timestamptz AND v.id < $idParam)
)''',
      );
    }
    variables.add(Variable<int>(boundedLimit + 1));
    final limitParam = '\$${variables.length}';

    final rows = await _database.customSelect(
      '''
WITH $_visibleWithSurfaceCte,
page AS (
  SELECT
$_visibleStreamColumns
  FROM visible v
  WHERE v.beacon_id = \$2
  $cursorClause
  ORDER BY v.created_at DESC, v.id DESC
  LIMIT $limitParam
)
SELECT * FROM page
''',
      variables: variables,
    ).get();

    var items = [for (final row in rows) _mapRow(row)];
    final hasMore = items.length > boundedLimit;
    if (hasMore) {
      items = items.sublist(0, boundedLimit);
    }
    return AttentionPage(
      items: items,
      nextCursor: hasMore && items.isNotEmpty
          ? AttentionCursor(
              createdAt: items.last.createdAt,
              id: items.last.id,
            )
          : null,
    );
  }

  @override
  Future<ActivityBeaconAttention> activityAttention({
    required String accountId,
    required String beaconId,
    AttentionCursor? cursor,
    int limit = 20,
  }) async {
    final boundedLimit = limit.clamp(1, 100);
    final statsRows = await _database
        .customSelect(
          '''
WITH $_visibleWithSurfaceCte,
$_activityGroupingCtes
SELECT
  COALESCE(stats.event_total, 0) AS event_total,
  COALESCE(stats.event_unseen_count, 0) AS event_unseen_count,
  stats.max_created_at
FROM (SELECT 1) dummy
LEFT JOIN beacon_activity_stats stats ON stats.beacon_id = \$2
WHERE \$2 NOT IN (SELECT scope.beacon_id FROM scope)
''',
          variables: [
            Variable<String>(accountId),
            Variable<String>(beaconId),
          ],
        )
        .get();
    final stats = statsRows.isEmpty ? null : statsRows.first;
    final eventTotal = stats?.read<int>('event_total') ?? 0;
    final unseenCount = stats?.read<int>('event_unseen_count') ?? 0;
    final latestAt = stats == null
        ? null
        : readRowTimestamp(stats, 'max_created_at');

    final byBeacon = await _loadActivityChildReceipts(
      accountId: accountId,
      beaconIds: {beaconId},
      limitPerBeacon: boundedLimit + 1,
      cursor: cursor,
    );
    var events = byBeacon[beaconId] ?? const <AttentionReceipt>[];
    final hasMore = events.length > boundedLimit;
    if (hasMore) {
      events = events.sublist(0, boundedLimit);
    }
    return ActivityBeaconAttention(
      beaconId: beaconId,
      eventTotal: eventTotal,
      unseenCount: unseenCount,
      latestAt:
          latestAt ??
          (events.isNotEmpty
              ? events.first.createdAt
              : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
      events: events,
      nextCursor: hasMore
          ? AttentionCursor(
              createdAt: events.last.createdAt,
              id: events.last.id,
            )
          : null,
    );
  }

  static Map<String, Object?> _readJsonObject(QueryRow row, String column) {
    final value = row.data[column];
    if (value is Map) {
      return Map<String, Object?>.from(value);
    }
    return Map<String, Object?>.from(jsonDecode(value.toString()) as Map);
  }

  static NotificationKind _kindFromName(String name) =>
      NotificationKind.values.firstWhere(
        (kind) => kind.name == name,
        orElse: () => NotificationKind.coordinationChanged,
      );

  static NotificationPriority _priorityFromName(String name) =>
      NotificationPriority.values.firstWhere(
        (priority) => priority.name == name,
        orElse: () => NotificationPriority.normal,
      );

  static AttentionDestinationKind? _destinationFromName(String name) {
    for (final destination in AttentionDestinationKind.values) {
      if (destination.wireName == name) {
        return destination;
      }
    }
    return null;
  }

  static AttentionPreferenceClass? _preferenceFromName(String name) {
    for (final preference in AttentionPreferenceClass.values) {
      if (preference.wireName == name) {
        return preference;
      }
    }
    return null;
  }
}

@Singleton(as: AttentionAckPort)
class AttentionAckRepository implements AttentionAckPort {
  const AttentionAckRepository(this._database);

  final TenturaDb _database;

  @override
  Future<int> markSeen({
    required String accountId,
    required List<String> ids,
  }) async {
    if (ids.isEmpty) {
      return 0;
    }
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(', ');
    // #601-a: an `inbox:<beaconId>` id is the viewer's forward row; marking
    // it seen clears its outcome tick and leaves its position alone.
    final forwardRows = await _database.customUpdate(
      '''
UPDATE public.inbox_item ii
SET outcome_seen_at = now()
WHERE ii.user_id = \$1
  AND ii.outcome_changed_at > COALESCE(ii.outcome_seen_at, '-infinity')
  AND ('inbox:' || ii.beacon_id) IN ($placeholders)
''',
      variables: [
        Variable<String>(accountId),
        for (final id in ids) Variable<String>(id),
      ],
      updates: {_database.inboxItems},
      updateKind: UpdateKind.update,
    );
    final receipts = await _database.customUpdate(
      '''
UPDATE public.notification_outbox outbox
SET
  seen_at = COALESCE(outbox.seen_at, now()),
  -- A review stays listed until it is decided and a return note until it is
  -- erased, so having seen one is all that ends its count. Every other receipt is cleared separately (D02).
  cleared_at = CASE
    WHEN outbox.presentation_key IN (
      '$kStatementReviewPresentationKey', '$kStatementResponsePresentationKey'
    )
    THEN COALESCE(outbox.cleared_at, now()) ELSE outbox.cleared_at END,
  clear_reason = CASE
    WHEN outbox.presentation_key IN (
      '$kStatementReviewPresentationKey', '$kStatementResponsePresentationKey'
    )
    THEN COALESCE(outbox.clear_reason, 'explicit') ELSE outbox.clear_reason END
WHERE outbox.account_id = \$1
  AND outbox.seen_at IS NULL
  AND outbox.id IN ($placeholders)
  AND outbox.id IN (
    SELECT receipt_id
    FROM public.visible_attention_receipts(\$1)
  )
''',
      variables: [
        Variable<String>(accountId),
        for (final id in ids) Variable<String>(id),
      ],
      updateKind: UpdateKind.update,
    );
    return forwardRows + receipts;
  }

  @override
  Future<int> markUnseen({
    required String accountId,
    required List<String> ids,
  }) async {
    if (ids.isEmpty) {
      return 0;
    }
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(', ');
    try {
      return await _withHistoryCloseUnseen(
        accountId: accountId,
        ids: ids,
        updateReceipts: () => _database.customUpdate(
          '''
UPDATE public.notification_outbox outbox
SET
  seen_at = NULL
WHERE outbox.account_id = \$1
  AND outbox.seen_at IS NOT NULL
  AND outbox.id IN ($placeholders)
  AND outbox.id IN (
    SELECT receipt_id
    FROM public.visible_attention_receipts(\$1)
  )
  AND NOT EXISTS (
    SELECT 1
    FROM public.notification_outbox sibling
    WHERE sibling.dedup_key = outbox.dedup_key
      AND sibling.id <> outbox.id
      AND sibling.seen_at IS NULL
  )
''',
          variables: [
            Variable<String>(accountId),
            for (final id in ids) Variable<String>(id),
          ],
          updateKind: UpdateKind.update,
        ),
      );
    } on UniqueViolationException {
      return 0;
    }
  }

  @override
  Future<int> markUnread({
    required String accountId,
    required List<String> ids,
  }) async {
    if (ids.isEmpty) {
      return 0;
    }
    final placeholders = List.generate(
      ids.length,
      (index) => '\$${index + 2}',
    ).join(', ');
    // #601: the Unread view is the clear axis, so Mark unread resets the clear
    // facts (together, per notification_outbox__clear_facts_chk) and the read
    // axis. No unseen-sibling guard: un-clearing one row must not depend on
    // other rows of its dedup family.
    return _withHistoryCloseUnseen(
      accountId: accountId,
      ids: ids,
      updateReceipts: () => _database.customUpdate(
        '''
UPDATE public.notification_outbox outbox
SET
  seen_at = NULL,
  cleared_at = NULL,
  clear_reason = NULL,
  cleared_by_operation_id = NULL
WHERE outbox.account_id = \$1
  AND NOT outbox.requires_action
  AND (outbox.cleared_at IS NOT NULL OR outbox.seen_at IS NOT NULL)
  AND outbox.id IN ($placeholders)
  AND outbox.id IN (
    SELECT receipt_id
    FROM public.visible_attention_receipts(\$1)
  )
''',
        variables: [
          Variable<String>(accountId),
          for (final id in ids) Variable<String>(id),
        ],
        updateKind: UpdateKind.update,
      ),
    );
  }

  Future<int> _withHistoryCloseUnseen({
    required String accountId,
    required List<String> ids,
    required Future<int> Function() updateReceipts,
  }) {
    final closeIds = ids.where((id) => id.startsWith('inbox:')).toList();
    if (closeIds.isEmpty) return updateReceipts();

    final placeholders = List.generate(
      closeIds.length,
      (index) => '\$${index + 2}',
    ).join(', ');
    return _database.transaction(() async {
      // History close cards have no outbox row to update. Reset only the
      // viewer's seen outcome tick for a close card still listed in History.
      final closeCards = await _database.customUpdate(
        '''
WITH ${AttentionRepository._visibleWithSurfaceCte},
${AttentionRepository._requestEntryCte},
${AttentionRepository._forwardRowsCtes},
${AttentionRepository._historyRowsCte}
UPDATE public.inbox_item ii
SET outcome_seen_at = NULL
WHERE ii.user_id = \$1
  AND ii.status = 3
  AND ii.tombstone_dismissed_at IS NULL
  AND ii.outcome_changed_at <= ii.outcome_seen_at
  AND ii.outcome_changed_by IS DISTINCT FROM \$1
  AND ('inbox:' || ii.beacon_id) IN (
    SELECT h.id FROM history_rows h
    WHERE h.forward_outcome = 'closedBeforeResponse'
      AND h.id IN ($placeholders)
  )
''',
        variables: [
          Variable<String>(accountId),
          for (final id in closeIds) Variable<String>(id),
        ],
        updates: {_database.inboxItems},
        updateKind: UpdateKind.update,
      );
      return closeCards + await updateReceipts();
    });
  }

  @override
  Future<int> markAllSeen(String accountId, {AttentionSurface? surface}) =>
      _database.customUpdate(
        // U10a: this was a third copy of the visible/surface CTE — projecting
        // fewer columns, but selecting the same rows. It composes the shared
        // definition like every other consumer now.
        '''
WITH ${AttentionDismissibleSql.visibleWithSurface},
targets AS (
  SELECT id
  FROM visible
  -- Unread rows, and optional rows an older Read all marked seen but never
  -- cleared: History still counts those, so they are targets too. An expired
  -- Post's receipt is never cleared here, so it is not a target once read.
  WHERE (seen_at IS NULL OR (${AttentionDismissibleSql.activeOptional('visible')}
      AND ${AttentionDismissibleSql.postLifecycleExcluded('visible')}))
    AND NOT ${AttentionDismissibleSql.pendingPrompt('visible')}
    AND (\$2::text IS NULL OR surface = \$2)
),
forward_outcomes AS (
  -- #601-a: a forward row lives on the Activity surface; Read all clears
  -- the viewer's unseen outcome ticks there like it marks receipts seen.
  UPDATE public.inbox_item ii
  SET outcome_seen_at = now()
  WHERE ii.user_id = \$1
    AND (\$2::text IS NULL OR \$2::text = 'activity')
    AND ii.outcome_changed_at > COALESCE(ii.outcome_seen_at, '-infinity')
)
UPDATE public.notification_outbox outbox
SET
  seen_at = COALESCE(outbox.seen_at, now()),
  -- Read all leaves nothing counted: an optional receipt it reads is also
  -- cleared (the forward shell, which the sweep never takes, included), so
  -- History's unread total reaches 0. Obligations are only read, and so are
  -- archived Posts: their attention is not eligible to clear.
  cleared_at = CASE
    WHEN outbox.requires_action
      OR NOT ${AttentionDismissibleSql.postLifecycleExcluded('outbox')}
    THEN outbox.cleared_at
    ELSE COALESCE(outbox.cleared_at, now()) END,
  clear_reason = CASE
    WHEN outbox.requires_action
      OR NOT ${AttentionDismissibleSql.postLifecycleExcluded('outbox')}
    THEN outbox.clear_reason
    ELSE COALESCE(outbox.clear_reason, 'explicit') END
FROM targets
WHERE outbox.account_id = \$1
  AND outbox.id = targets.id
''',
        variables: [
          Variable<String>(accountId),
          Variable<String>(surface?.name),
        ],
        updateKind: UpdateKind.update,
      );

  @override
  Future<int> markSeenForBeacon({
    required String accountId,
    required String beaconId,
  }) => _database.customUpdate(
    '''
WITH opened AS (
  -- A reader who can see the Request but holds no room seat has no room to
  -- read, so record only the independent Field-open fact. Seated readers
  -- keep the cursor the room itself moves.
  $recordUnseatedFieldOpenSql
),
forward_outcome AS (
  -- #601-a: opening the Request anywhere clears its forward outcome tick.
  UPDATE public.inbox_item ii
  SET outcome_seen_at = now()
  WHERE ii.user_id = \$1
    AND ii.beacon_id = \$2
    AND ii.outcome_changed_at > COALESCE(ii.outcome_seen_at, '-infinity')
)
UPDATE public.notification_outbox outbox
SET
  seen_at = COALESCE(outbox.seen_at, now())
WHERE outbox.account_id = \$1
  AND outbox.seen_at IS NULL
  AND outbox.beacon_id = \$2
  AND outbox.id IN (
    SELECT receipt_id
    FROM public.visible_attention_receipts(\$1)
  )
''',
    variables: [
      Variable<String>(accountId),
      Variable<String>(beaconId),
    ],
    updateKind: UpdateKind.update,
  );

  // DORMANT(item-threads): bridges attention read state to per-item-thread seen watermarks.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  @override
  Future<int> bridgeRoomWatermark({
    required String accountId,
    required String beaconId,
    required String? threadItemId,
    required DateTime lastSeenAt,
  }) async {
    final row = await _database
        .customSelect(
          r'''
SELECT public.bridge_attention_room_seen(
  $1,
  $2,
  $3,
  $4::timestamptz
) AS updated_count
''',
          variables: [
            Variable<String>(accountId),
            Variable<String>(beaconId),
            Variable<String>(threadItemId),
            Variable<String>(lastSeenAt.toUtc().toIso8601String()),
          ],
        )
        .getSingle();
    return row.read<int>('updated_count');
  }
}

@Singleton(as: AttentionSettlementPort)
class AttentionSettlementRepository implements AttentionSettlementPort {
  const AttentionSettlementRepository(this._database);

  final TenturaDb _database;

  static const _helpOfferSubmittedEventType = 'helpOfferSubmitted';

  @override
  Future<String?> liveObligationEventType({
    required String accountId,
    required String receiptId,
  }) async {
    final row = await _database
        .customSelect(
          r'''
SELECT occ.event_type AS event_type
FROM public.notification_outbox AS outbox
JOIN public.attention_occurrence AS occ ON occ.id = outbox.occurrence_id
WHERE outbox.id = $2
  AND outbox.account_id = $1
  AND outbox.requires_action
  AND outbox.settlement_kind IS NULL
''',
          variables: [
            Variable<String>(accountId),
            Variable<String>(receiptId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('event_type');
  }

  /// Second layer behind [AttentionSettlementCase] for owner decision C
  /// (U07b2): the statement itself matches no obligation kind, so a caller
  /// that reaches the repository directly still cannot acknowledge one away.
  /// A help-offer receipt can only be *dismissed* (closing the owner's card).
  @override
  Future<int> settle({
    required String accountId,
    required String receiptId,
    required AttentionSettlementKind kind,
  }) => _database.customUpdate(
    r'''
UPDATE public.notification_outbox outbox
SET
  settlement_kind = $3,
  settled_at = now(),
  settled_by_user_id = $1,
  settled_by_occurrence_id = NULL
FROM public.attention_occurrence AS occ
WHERE outbox.occurrence_id = occ.id
  AND outbox.id = $2
  AND outbox.account_id = $1
  AND outbox.requires_action
  AND outbox.settlement_kind IS NULL
  AND outbox.id IN (
    SELECT receipt_id
    FROM public.visible_attention_receipts($1)
  )
  AND (
    $3 <> 'dismissed'
    OR outbox.suppression_class <> 'mandatory'
    OR occ.event_type = $4
  )
  AND (occ.event_type IS DISTINCT FROM $4 OR $3 = 'dismissed')
''',
    variables: [
      Variable<String>(accountId),
      Variable<String>(receiptId),
      Variable<String>(kind.wireName),
      const Variable<String>(_helpOfferSubmittedEventType),
    ],
    updateKind: UpdateKind.update,
  );
}
