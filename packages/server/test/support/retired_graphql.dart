/// Public names shared by the live introspection and stitched client SDL checks.
const retiredQueries = {
  'myPrivateLabelsForUser',
  'personCapabilityCues',
  'personTopCapabilitiesBatch',
  'subjectiveTags',
  'tagExplanation',
  'capabilityTagEvidence',
  'myRoutingTags',
  'forwardContext',
  'forwardReasonsByBeacon',
  'phantomCapabilityLabels',
};
const retiredMutations = {
  'capabilityPrivateLabelSet',
  'capabilitySetViewerVisible',
  'revokeAcknowledgement',
  'setRoutingMute',
  'seedRoutingAttestation',
  'closureSaveAcknowledgements',
  'phantomCapabilityLabelsSet',
};
const requestWrites = {
  'beaconCreate',
  'beaconUpdate',
  'beaconUpdateDraft',
  'beaconChildCreate',
  'beaconBudFromPost',
};
const retiredArguments = {
  'beaconOfferHelp': {'helpTypes'},
  'beaconForward': {'reasons', 'recipientReasons', 'recipientBandProvenance'},
  'beaconForwardUpdate': {'reasons'},
  'phantomCreate': {'capabilities'},
  'inviteSeedPromptAnswer': {'slugs'},
};
const categories = {'needs', 'primaryNeedSlug'};
const retiredMembers = {
  'Beacon': categories,
  'BeaconHierarchySummary': categories,
  'ConstellationRequest': categories,
  'BeaconParticipantRow': {'helpType'},
  'HelpOfferWithCoordinationRow': {'helpType'},
  'ClosureMember': {'helpTypes'},
  'InviteSeedPromptState': {'slugs'},
  'PhantomImportContactInput': {'capabilities'},
};
const retiredTypes = {
  'ForwardBandRow',
  'TagProjection',
  'TagEvidenceBeacon',
  'TagEvidenceEvent',
  'TagEvidencePage',
  'ForwardReasonRow',
  'CapabilityForViewer',
  'TagCount',
  'TagBeaconRef',
  'PersonCapabilityCuesPayload',
  'PersonTopCapabilities',
  'ForwardRecipientReasonInput',
  'ForwardRecipientBandProvenanceInput',
};

// Hasura sometimes adds a second prefix to names already prefixed by V2.
String bareName(String name) => name.replaceFirst(RegExp('^(v2_)+'), '');
