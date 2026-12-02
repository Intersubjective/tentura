/// A checkpoint where a test can pause a caller to control an interleaving.
abstract interface class LockStepHook {
  static const acceptAfterClaim = 'accept.afterClaim';
  static const acceptAfterReciprocalVotes = 'accept.afterReciprocalVotes';
  static const mergeAfterScope = 'merge.afterScope';
  static const manualLinkAfterInvites = 'manualLink.afterInvites';
  static const unmergeAfterCurrentMerge = 'unmerge.afterCurrentMerge';
  static const unmergeAfterVoteDelete = 'unmerge.afterVoteDelete';
  static const blockAfterCleanup = 'block.afterCleanup';
  static const blockAfterBlockWrite = 'block.afterBlockWrite';
  static const deliveryAfterPostLock = 'delivery.afterPostLock';
  static const deliveryBeforeForwardInsert = 'delivery.beforeForwardInsert';
  static const tagAfterScope = 'tag.afterScope';
  static const tagRestoreBeforeMemberFk = 'tag.restoreBeforeMemberFk';
  static const anchorBeforeScopeAttempt = 'anchor.beforeScopeAttempt';
  static const anchorAfterScopeWait = 'anchor.afterScopeWait';
  static const anchorAfterCursor = 'anchor.afterCursor';
  static const importAfterScope = 'import.afterScope';
  static const erasureAfterHierarchy = 'erasure.afterHierarchy';
  static const erasureAnchorBeforeCursor = 'erasure.anchorBeforeCursor';
  static const erasureAfterUserDeleteLock = 'erasure.afterUserDeleteLock';
  static const tieAfterScope = 'tie.afterScope';
  static const signupAfterForwardBeforeVotes = 'signup.afterForwardBeforeVotes';
  static const votesAfterVoteWrite = 'votes.afterVoteWrite';
  static const ledgerAfterPair = 'ledger.afterPair';
  static const ledgerAfterProjectedPair = 'ledger.afterProjectedPair';

  static const points = [
    acceptAfterClaim,
    acceptAfterReciprocalVotes,
    mergeAfterScope,
    manualLinkAfterInvites,
    unmergeAfterCurrentMerge,
    unmergeAfterVoteDelete,
    blockAfterCleanup,
    blockAfterBlockWrite,
    deliveryAfterPostLock,
    deliveryBeforeForwardInsert,
    tagAfterScope,
    tagRestoreBeforeMemberFk,
    anchorBeforeScopeAttempt,
    anchorAfterScopeWait,
    anchorAfterCursor,
    importAfterScope,
    erasureAfterHierarchy,
    erasureAnchorBeforeCursor,
    erasureAfterUserDeleteLock,
    tieAfterScope,
    signupAfterForwardBeforeVotes,
    votesAfterVoteWrite,
    ledgerAfterPair,
    ledgerAfterProjectedPair,
  ];

  Future<void> pause(String point);
}
