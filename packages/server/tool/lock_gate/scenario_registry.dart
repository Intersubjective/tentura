import 'package:tentura_server/domain/port/lock_step_hook.dart';

import 'path_table.dart';

typedef ScenarioSide = ({String path, String? checkpoint});
typedef Scenario = ({ScenarioSide first, ScenarioSide second});

bool isTagRestoreErasure(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.tagRestoreBeforeMemberFk,
      LockStepHook.erasureAfterUserDeleteLock,
    });

const ownerErasureManualLinkScenario = 'owner_erasure_vs_manual_link_parent_fk';

bool isOwnerErasureManualLink(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.erasureAfterUserDeleteLock,
      LockStepHook.manualLinkAfterInvites,
    });

const erasureAnchorScenario = 'erasure_anchor_set_null_vs_cursor';
const mixedAnchorErasureScenario = 'request_pin_and_author_unpin_vs_erasure';

bool isMixedAnchorErasure(Scenario scenario) =>
    {scenario.first.path, scenario.second.path}.contains('anchor batch') &&
    {scenario.first.checkpoint, scenario.second.checkpoint}.containsAll({
      LockStepHook.anchorAfterCursor,
      LockStepHook.erasureAfterHierarchy,
    });

const preapprovedDeliveryOfferScenario = 'preapproved_delivery_vs_offer_help';

bool isPreapprovedDeliveryOffer(Scenario scenario) =>
    {scenario.first, scenario.second}.containsAll({
      (path: 'delivery', checkpoint: LockStepHook.deliveryAfterPostLock),
      (path: 'offer help', checkpoint: null),
    });

const recipientErasureDeliveryScenario =
    'recipient_erasure_vs_locked_pending_delivery';

bool isRecipientErasureDelivery(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.deliveryBeforeForwardInsert,
      LockStepHook.erasureAfterHierarchy,
    });

bool isErasureAnchor(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.anchorAfterCursor,
      LockStepHook.erasureAnchorBeforeCursor,
    });

const importAnchorScenario = 'import_chunks_exhaust_anchor_snapshot_retries';
const inviteLedgerScenario = 'invite_accept_two_consecutive_pair_deadlocks';
const blockLedgerScenario = 'block_generation_vs_ledger_pair';
const ledgerBatchScenario = 'sorted_ledger_batch_vs_single_pair';
const inviteUnmergeLedgerScenario = 'invite_unmerge_generation_vs_ledger_pair';
const deliveryEngagementVoteScenario = 'delivery_engagement_vs_sender_vote';
const signupEngagementVoteScenario =
    'signup_engagement_generation_vs_inviter_counter';

bool isSignupEngagementVote(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.signupAfterForwardBeforeVotes,
      votesAfterSubjectCounter,
    });

bool isDeliveryEngagementVote(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      deliveryEngagementAfterPair,
      LockStepHook.votesAfterVoteWrite,
    });

bool isInviteUnmergeLedger(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.unmergeAfterVoteDelete,
      LockStepHook.ledgerAfterPair,
    });

bool isLedgerBatchVsSingle(Scenario scenario) =>
    scenario.first.path == 'ledger' &&
    scenario.second.path == 'ledger' &&
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.ledgerAfterProjectedPair,
      LockStepHook.ledgerAfterPair,
    });

bool isBlockLedger(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.blockAfterBlockWrite,
      LockStepHook.ledgerAfterPair,
    });

bool isInviteLedger(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.acceptAfterReciprocalVotes,
      LockStepHook.ledgerAfterPair,
    });

bool isImportAnchor(Scenario scenario) =>
    {
      scenario.first.checkpoint,
      scenario.second.checkpoint,
    }.containsAll({
      LockStepHook.importAfterScope,
      LockStepHook.anchorBeforeScopeAttempt,
    }) &&
    {scenario.first.path, scenario.second.path}.contains('import');

String scenarioName(Scenario scenario) => isImportAnchor(scenario)
    ? '$importAnchorScenario: ${_orderedName(scenario)}'
    : isInviteLedger(scenario)
    ? '$inviteLedgerScenario: ${_orderedName(scenario)}'
    : isTagRestoreErasure(scenario)
    ? 'tag_restore_parent_disappears_during_fk_check: ${_orderedName(scenario)}'
    : isOwnerErasureManualLink(scenario)
    ? '$ownerErasureManualLinkScenario: ${_orderedName(scenario)}'
    : isErasureAnchor(scenario)
    ? '$erasureAnchorScenario: ${_orderedName(scenario)}'
    : isMixedAnchorErasure(scenario)
    ? '$mixedAnchorErasureScenario: ${_orderedName(scenario)}'
    : isPreapprovedDeliveryOffer(scenario)
    ? '$preapprovedDeliveryOfferScenario: ${_orderedName(scenario)}'
    : isRecipientErasureDelivery(scenario)
    ? '$recipientErasureDeliveryScenario: ${_orderedName(scenario)}'
    : isBlockLedger(scenario)
    ? '$blockLedgerScenario: ${_orderedName(scenario)}'
    : isLedgerBatchVsSingle(scenario)
    ? '$ledgerBatchScenario: ${_orderedName(scenario)}'
    : isInviteUnmergeLedger(scenario)
    ? '$inviteUnmergeLedgerScenario: ${_orderedName(scenario)}'
    : isDeliveryEngagementVote(scenario)
    ? '$deliveryEngagementVoteScenario: ${_orderedName(scenario)}'
    : isSignupEngagementVote(scenario)
    ? '$signupEngagementVoteScenario: ${_orderedName(scenario)}'
    : {
        scenario.first.checkpoint,
        scenario.second.checkpoint,
      }.containsAll({
        LockStepHook.votesAfterVoteWrite,
        LockStepHook.ledgerAfterPair,
      })
    ? 'vote_generation_vs_ledger_pair: ${_orderedName(scenario)}'
    : _orderedName(scenario);

String _orderedName(Scenario scenario) =>
    '${scenario.first.path}@${pointName(scenario.first)} → '
    '${scenario.second.path}@${pointName(scenario.second)}';

String pointName(ScenarioSide side) => side.checkpoint ?? 'transaction.start';

Iterable<String?> _points(String path) {
  final named = pathPoints(path);
  return named.isEmpty ? const [null] : named;
}

Iterable<Scenario> _order(String first, String second) sync* {
  for (final a in _points(first)) {
    for (final b in _points(second)) {
      yield (
        first: (path: first, checkpoint: a),
        second: (path: second, checkpoint: b),
      );
    }
  }
}

final scenarios = {
  for (final ((first, second), _) in resourcePairs(pathResources))
    for (final scenario in [
      ..._order(first, second),
      if (first != second) ..._order(second, first),
    ])
      scenarioName(scenario): scenario,
};

Map<String, Object> describeSide(ScenarioSide side) => {
  'path': side.path,
  'point': pointName(side),
};

Map<String, Object> describeScenario(Scenario scenario) => {
  'name': scenarioName(scenario),
  'first': describeSide(scenario.first),
  'second': describeSide(scenario.second),
};
