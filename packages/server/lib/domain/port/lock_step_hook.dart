/// A checkpoint that a test can pause while the caller owns its transaction.
abstract interface class LockStepHook {
  static const acceptAfterClaim = 'accept.afterClaim';
  static const mergeAfterScope = 'merge.afterScope';
  static const manualLinkAfterInvites = 'manualLink.afterInvites';
  static const unmergeAfterCurrentMerge = 'unmerge.afterCurrentMerge';
  static const blockAfterCleanup = 'block.afterCleanup';
  static const deliveryAfterPostLock = 'delivery.afterPostLock';
  static const tagAfterScope = 'tag.afterScope';
  static const anchorAfterCursor = 'anchor.afterCursor';
  static const importAfterScope = 'import.afterScope';
  static const erasureAfterHierarchy = 'erasure.afterHierarchy';
  static const tieAfterScope = 'tie.afterScope';
  static const votesAfterVoteWrite = 'votes.afterVoteWrite';
  static const ledgerAfterPair = 'ledger.afterPair';

  static const points = [
    acceptAfterClaim,
    mergeAfterScope,
    manualLinkAfterInvites,
    unmergeAfterCurrentMerge,
    blockAfterCleanup,
    deliveryAfterPostLock,
    tagAfterScope,
    anchorAfterCursor,
    importAfterScope,
    erasureAfterHierarchy,
    tieAfterScope,
    votesAfterVoteWrite,
    ledgerAfterPair,
  ];

  Future<void> pause(String point);
}
