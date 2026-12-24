import 'package:tentura_server/domain/port/lock_step_hook.dart';

enum ResourceKind {
  owner('owner'),
  pair('pair'),
  request('Request'),
  post('Post'),
  invitation('invitation'),
  phantom('phantom'),
  job('job'),
  user('user'),
  anchorCursor('anchor cursor'),
  tagMagnet('tag magnet'),
  layoutSnapshot('layout snapshot'),
  agentOperation('agent_operation'),
  agentOperationEffect('agent_operation_effect');

  const ResourceKind(this.wireName);

  final String wireName;
}

typedef LockStep = (ResourceKind kind, String target, String? when);
typedef PathPair = (String, String);

PathPair pathPair(String first, String second) =>
    first.compareTo(second) <= 0 ? (first, second) : (second, first);

final pathResources = {
  for (final MapEntry(key: name, value: locks) in pathTable.entries)
    name: {for (final (kind, _, _) in locks) kind},
};

// This checkpoint is injected into the contact projection in the fixture DB.
const deliveryEngagementAfterPair = 'delivery.engagementAfterPair';
const votesAfterSubjectCounter = 'votes.afterSubjectCounter';

Iterable<(PathPair, Set<ResourceKind>)> resourcePairs(
  Map<String, Set<ResourceKind>> paths,
) sync* {
  final entries = paths.entries.toList();
  for (var i = 0; i < entries.length; i++) {
    final first = entries[i];
    for (final second in entries.skip(i)) {
      final shared = first.value.intersection(second.value);
      if (shared.isNotEmpty) yield (pathPair(first.key, second.key), shared);
    }
  }
}

List<String> pathPoints(String path) => switch (path) {
  'anchor batch' => const [
    LockStepHook.anchorBeforeScopeAttempt,
    LockStepHook.anchorAfterScopeWait,
    LockStepHook.anchorAfterCursor,
  ],
  'field arrange apply' => const [LockStepHook.anchorAfterCursor],
  'tag ops' => const [
    LockStepHook.tagAfterScope,
    LockStepHook.tagRestoreBeforeMemberFk,
  ],
  'phantom batch create' || 'import' => const [LockStepHook.importAfterScope],
  'merge job' => const [LockStepHook.mergeAfterScope],
  'manual link' => const [LockStepHook.manualLinkAfterInvites],
  'unmerge' => const [
    LockStepHook.unmergeAfterCurrentMerge,
    LockStepHook.unmergeAfterVoteDelete,
  ],
  'delivery' => const [
    LockStepHook.deliveryAfterPostLock,
    LockStepHook.deliveryBeforeForwardInsert,
    deliveryEngagementAfterPair,
  ],
  'tie creation' => const [LockStepHook.tieAfterScope],
  'invite accept' => const [
    LockStepHook.acceptAfterClaim,
    LockStepHook.acceptAfterReciprocalVotes,
  ],
  'block' => const [
    LockStepHook.blockAfterCleanup,
    LockStepHook.blockAfterBlockWrite,
  ],
  'account erasure' => const [
    LockStepHook.erasureAfterHierarchy,
    LockStepHook.erasureAnchorBeforeCursor,
    LockStepHook.erasureAfterUserDeleteLock,
  ],
  'signup' => const [LockStepHook.signupAfterForwardBeforeVotes],
  'votes' => const [
    votesAfterSubjectCounter,
    LockStepHook.votesAfterVoteWrite,
  ],
  'ledger' => const [
    LockStepHook.ledgerAfterPair,
    LockStepHook.ledgerAfterProjectedPair,
  ],
  _ => const [],
};

const _viewer = (ResourceKind.owner, 'viewer', null);
const _actor = (ResourceKind.owner, 'actor', null);
const _owner = (ResourceKind.owner, 'owner', null);
const _sender = (ResourceKind.owner, 'sender', null);
const _tieOwners = (
  ResourceKind.owner,
  'author and every phantom end owner in id order',
  null,
);
const _phantom = (ResourceKind.phantom, 'target phantom', null);
const _invites = (ResourceKind.invitation, 'target phantom invitations', null);
const _hierarchy = (ResourceKind.post, 'hierarchy', null);
const _claim = (ResourceKind.invitation, 'invite being accepted', null);
const _chain = (
  ResourceKind.request,
  'parent forward chain',
  'has parent forward edge',
);
const _contact = (ResourceKind.pair, 'owner and linked account contact', null);
const _inviteContact = (
  ResourceKind.pair,
  'inviter and invitee contact',
  'ordinary invite',
);
const _queueMerge = (
  ResourceKind.job,
  'merge job for claimed invitation',
  'phantom invite',
);
const _forwardTrust = (
  ResourceKind.pair,
  'contact engagement trust pair',
  'forward engages an inbound contact',
);
const _acceptVote = (
  ResourceKind.pair,
  'both subject vote counters in id order',
  'reciprocal votes are written',
);
const _acceptGeneration = (
  ResourceKind.pair,
  'trust generation',
  'reciprocal votes are written',
);
const _acceptPair = (
  ResourceKind.pair,
  'inviter and invitee trust pair',
  'reciprocal votes are written',
);

const _preapprovalLocks = <LockStep>[
  _hierarchy,
  (ResourceKind.request, 'Request closure lock', null),
  (ResourceKind.request, 'forwarded Request row', null),
  (ResourceKind.request, 'forward edge', null),
  (ResourceKind.request, 'help offer rows', null),
];

// Ordered first acquisitions of the collision resources from §5.2a and its
// named paths. The queue lease is a separate transaction from running a job
// under the owner scope. "when" records branch-specific acquisitions in their
// transaction order, including mutually exclusive contact and merge writes.
const pathTable = <String, List<LockStep>>{
  'offer help': _preapprovalLocks,
  'pre-approval set': _preapprovalLocks,
  'pre-approval revoke': _preapprovalLocks,
  'anchor batch': [
    _viewer,
    (ResourceKind.request, 'pinned Request rows', 'batch pins a Request'),
    (
      ResourceKind.user,
      'PERSON target accounts in id order',
      'batch names a PERSON',
    ),
    (ResourceKind.anchorCursor, 'viewer cursor', null),
  ],
  'field arrange apply': [
    _viewer,
    (ResourceKind.user, 'PERSON target accounts in id order', null),
    (ResourceKind.anchorCursor, 'viewer cursor', null),
    (ResourceKind.tagMagnet, 'viewer magnets in tag order', null),
    (ResourceKind.layoutSnapshot, 'rebuild history', null),
    (ResourceKind.agentOperation, 'apply claim', null),
  ],
  'layout snapshot save': [_viewer],
  'layout snapshot restore': [_viewer],
  'tag ops': [
    _actor,
    (ResourceKind.phantom, 'tagged phantom', 'adds a phantom tag member'),
    (ResourceKind.user, 'restored member parent', 'restores a real tag member'),
  ],
  'tag magnet': [_actor],
  'auto-tag prefs': [_actor],
  'phantom create': [_actor, (ResourceKind.phantom, 'new phantom', null)],
  'phantom batch create': [
    _actor,
    (ResourceKind.phantom, 'new phantoms', null),
  ],
  'phantom contacts set': [_actor, _phantom],
  'phantom capability label set': [_actor, _phantom],
  'phantom delete': [_actor, _invites, _phantom],
  'phantom rename': [
    _actor,
    _phantom,
    (ResourceKind.invitation, 'target phantom invitations', 'name changes'),
  ],
  'Copy link': [
    _actor,
    _invites,
    (ResourceKind.phantom, 'target phantom', 'no live invitation'),
  ],
  'phantom invite batch': [
    _actor,
    (ResourceKind.invitation, 'owned invitations in id order', null),
    (ResourceKind.phantom, 'target phantoms', 'no live invitation'),
  ],
  'New link': [_actor, _invites, _phantom],
  'notes': [_actor],
  'avatars': [_actor],
  'first-seen writes': [_actor],
  'hint dismissal': [_actor],
  'import': [_actor, (ResourceKind.phantom, 'new phantoms in chunk', null)],
  'merge job': [
    _owner,
    (ResourceKind.job, 'leased merge job', null),
    _phantom,
    _contact,
    (
      ResourceKind.invitation,
      'live invite for target phantom',
      'has live invitation',
    ),
  ],
  'manual link': [
    _owner,
    (ResourceKind.user, 'phantom owner parent', null),
    _invites,
    _phantom,
    _contact,
  ],
  'unmerge': [
    _owner,
    _phantom,
    (
      ResourceKind.pair,
      'owner and linked account contact',
      'merge changed contact',
    ),
    (
      ResourceKind.pair,
      'owner and linked account vote counter',
      'invite-origin merge',
    ),
    (ResourceKind.pair, 'trust generation', 'invite-origin merge'),
    (
      ResourceKind.pair,
      'owner and linked account trust pair',
      'invite-origin merge',
    ),
  ],
  'pending-forward recording': [
    _sender,
    _hierarchy,
    (ResourceKind.post, 'delivery advisory lock for forwarded Request', null),
    (ResourceKind.request, 'forwarded Request row', null),
    _invites,
    _chain,
    _phantom,
  ],
  'delivery': [
    _sender,
    (ResourceKind.post, 'hierarchy', 'pre-approved delivery'),
    (ResourceKind.request, 'Request closure lock', 'pre-approved delivery'),
    (ResourceKind.post, 'delivery advisory lock for forwarded Request', null),
    (ResourceKind.request, 'forwarded Request row', null),
    (ResourceKind.user, 'pending forward recipient', 'recipient still exists'),
    _chain,
    (ResourceKind.request, 'pending forward row', null),
    (ResourceKind.request, 'forward edge', 'pre-approved delivery'),
    _forwardTrust,
    (ResourceKind.request, 'help offer rows', 'pre-approved delivery'),
  ],
  'tie creation': [
    _tieOwners,
    (ResourceKind.phantom, 'active phantom ends in id order', null),
  ],
  'tie deletion by author': [_tieOwners],
  'signup': [
    (ResourceKind.post, 'hierarchy', 'invited signup'),
    (ResourceKind.post, 'invited Post row', 'Post invite'),
    (ResourceKind.invitation, 'invite being accepted', 'invited signup'),
    _chain,
    _inviteContact,
    _queueMerge,
    _forwardTrust,
    _acceptVote,
    _acceptGeneration,
    _acceptPair,
  ],
  'invite accept': [
    (ResourceKind.post, 'hierarchy', 'Post invite'),
    (ResourceKind.post, 'invited Post row', 'Post invite'),
    (ResourceKind.request, 'Request closure lock', 'Request admission'),
    _claim,
    _chain,
    _inviteContact,
    _queueMerge,
    _forwardTrust,
    _acceptVote,
    _acceptGeneration,
    _acceptPair,
  ],
  'block': [
    _hierarchy,
    (ResourceKind.request, 'forward edges between the pair', 'direct block'),
    (ResourceKind.pair, 'contact rows between the pair', 'direct block'),
    (ResourceKind.pair, 'trust generation', null),
    (ResourceKind.pair, 'blocked trust pair', null),
  ],
  'unblock': [
    _hierarchy,
    (ResourceKind.pair, 'trust generation', null),
    (ResourceKind.pair, 'unblocked trust pair', null),
  ],
  'account erasure': [
    _hierarchy,
    (
      ResourceKind.request,
      'owned Request closure lock',
      'erasing active Request',
    ),
    (ResourceKind.request, 'owned Request row', 'has owned Request'),
    (ResourceKind.post, 'owned Post row', 'has owned Post'),
    (ResourceKind.user, 'erased account', null),
    (
      ResourceKind.request,
      'pending forward row',
      'erased account is recipient',
    ),
    (
      ResourceKind.anchorCursor,
      'affected viewer cursor',
      'erases a pinned person',
    ),
  ],
  'draft deletion': [
    _hierarchy,
    (ResourceKind.request, 'author draft row', 'Request draft'),
    (ResourceKind.post, 'author draft row', 'Post draft'),
  ],
  'votes': [
    (ResourceKind.pair, 'subject vote counter', null),
    (ResourceKind.pair, 'trust generation', null),
    (ResourceKind.pair, 'vote trust pair', null),
  ],
  'ledger': [
    (
      ResourceKind.pair,
      'ledger trust pairs in subject and object id order',
      null,
    ),
  ],
  'closure review': [
    (ResourceKind.request, 'reviewed Request closure lock', null),
    (ResourceKind.pair, 'ledger trust pair', 'review writes trust evidence'),
  ],
};
