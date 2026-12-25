// Wire vocabulary for the HTTP client in the lifecycle suites. Keep the
// new action names here, separate from the server's registry and handlers.
const invitationCreate = 'tentura_invitation_create';
const invitationGet = 'tentura_invitation_get';
const invitationsList = 'tentura_invitations_list';
const invitationUpdate = 'tentura_invitation_update';
const invitationDelete = 'tentura_invitation_delete';
const invitationAccept = 'tentura_invitation_accept';
const inviteRotate = 'tentura_phantom_invite_rotate';
const invitesPrepare = 'tentura_invites_prepare';
const promptStates = 'tentura_invite_prompt_states';
const promptAnswer = 'tentura_invite_seed_prompt_answer';
const promptSkip = 'tentura_invite_seed_prompt_skip';
const link = 'tentura_phantom_link';
const review = 'tentura_joiner_review';
const acknowledge = 'tentura_joiner_review_acknowledge';
const answerProposal = 'tentura_phantom_link_proposal_answer';
const removeMe = 'tentura_phantom_link_proposal_remove_me';
const unmerge = 'tentura_phantom_unmerge';
const hide = 'tentura_phantom_hide';
const hiddenEntries = 'tentura_phantom_hidden_entries';
const unhide = 'tentura_phantom_unhide';
const requestRemoval = 'tentura_phantom_request_removal';
const hintDismiss = 'tentura_phantom_hint_dismiss';
const addToMap = 'tentura_phantom_add_to_my_map';
const inviteFromShared = 'tentura_phantom_invite_from_shared';
const tiesSet = 'tentura_ties_set';
const updatePerson = 'tentura_person_update';
const removePerson = 'tentura_person_remove';

/// Actions that start from another owner's entry. Entries are visible to their
/// owner only, so every call is refused and a refusal is their evidence.
const foreignEntryActions = {
  hide,
  requestRemoval,
  addToMap,
  inviteFromShared,
};

const lifecycleReads = {
  invitationGet,
  invitationsList,
  promptStates,
  review,
  hiddenEntries,
};
const ownerWrites = {
  invitationCreate,
  invitationUpdate,
  invitationDelete,
  inviteRotate,
  invitesPrepare,
  link,
  unmerge,
  hide,
  unhide,
  requestRemoval,
  hintDismiss,
  addToMap,
  inviteFromShared,
  tiesSet,
  updatePerson,
  removePerson,
};

const lifecycleWrites = {
  ...ownerWrites,
  invitationAccept,
  promptAnswer,
  promptSkip,
  acknowledge,
  answerProposal,
  removeMe,
};
