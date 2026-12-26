import 'package:graphql_schema2/graphql_schema2.dart';

import '../agent_activity_fields.dart';
import '../agent_grant_fields.dart';
import '../email_discoverability_fields.dart';
import '../feedback_prompt_fields.dart';
import '../person_note_fields.dart';
import '../phantom_capability_label_fields.dart';
import '../phantom_link_proposal_fields.dart';
import '../phantom_tie_fields.dart';
import 'mutation_auth.dart';
import 'mutation_author_invite.dart';
import 'mutation_availability.dart';
import 'mutation_attention.dart';
import 'mutation_beacon_people.dart';
import 'mutation_beacon_lobby.dart';
import 'mutation_beacon_room.dart';
import 'mutation_beacon.dart';
import 'mutation_beacon_hierarchy.dart';
import 'mutation_capability.dart';
import 'mutation_capability_routing.dart';
import 'mutation_help_offer.dart';
import 'mutation_coordination.dart';
import 'mutation_constellation_anchor.dart';
import 'mutation_constellation_layout_snapshot.dart';
import 'mutation_constellation_tag_magnet.dart';
import 'mutation_constellation_new_people.dart';
import 'mutation_closure.dart';
import 'mutation_complaint.dart';
import 'mutation_contact.dart';
import 'mutation_fact_card.dart';
import 'mutation_fcm.dart';
import 'mutation_forward.dart';
import 'mutation_forward_removal.dart';
import 'mutation_field_visibility.dart';
import 'mutation_invitation.dart';
import 'mutation_meritrank.dart';
import 'mutation_notification_preferences.dart';
import 'mutation_polling.dart';
import 'mutation_people_tags.dart';
import 'mutation_phantom.dart';
import 'mutation_beacon_plan.dart';
import 'mutation_quiet_forwards.dart';
import 'mutation_room_baton.dart';
import 'mutation_saved_fact.dart';
import 'mutation_post.dart';
import 'mutation_post_bud.dart';
import 'mutation_private_avatar.dart';
import 'mutation_statement.dart';
import 'mutation_trust_preference.dart';
import 'mutation_debug.dart';
import 'mutation_user.dart';
import 'mutation_user_block.dart';
import 'mutation_user_vote.dart';
import 'mutation_offer_accepted_dismissal.dart';

List<GraphQLObjectField<dynamic, dynamic>> get mutationsAll => [
  const AgentGrantFields().update,
  const AgentGrantFields().revoke,
  const AgentActivityFields().undo,
  ...MutationAttention().all,
  ...MutationAuth().all,
  ...MutationBeacon().all,
  ...MutationBeaconHierarchy().all,
  ...MutationBeaconPeople().all,
  ...MutationBeaconLobby().all,
  ...MutationOfferAcceptedDismissal().all,
  ...MutationBeaconRoom().all,
  ...MutationCapability().all,
  ...MutationCapabilityRouting().all,
  ...MutationHelpOffer().all,
  ...MutationCoordination().all,
  ...MutationConstellationAnchor().all,
  ...MutationConstellationLayoutSnapshot().all,
  ...MutationConstellationTagMagnet().all,
  ...MutationConstellationNewPeople().all,
  ...MutationClosure().all,
  ...MutationComplaint().all,
  ...MutationContact().all,
  const PersonNoteFields().upsert,
  const PersonNoteFields().delete,
  const MutationPrivateAvatar().upload,
  const MutationPrivateAvatar().remove,
  ...MutationFactCard().all,
  ...MutationSavedFact().all,
  ...MutationForward().all,
  ...MutationForwardRemoval().all,
  ...MutationFieldVisibility().all,
  ...MutationInvitation().all,
  ...MutationMeritrank().all,
  ...MutationPolling().all,
  ...MutationQuietForwards().all,
  ...MutationPeopleTags().all,
  ...const MutationPhantom().all,
  const PhantomCapabilityLabelFields().replace,
  const PhantomLinkProposalFields().answer,
  const PhantomLinkProposalFields().acknowledge,
  const PhantomLinkProposalFields().removeMe,
  const PhantomTieFields().create,
  const PhantomTieFields().delete,
  ...MutationPost().all,
  ...MutationPostBud().all,
  ...MutationAuthorInvite().all,
  ...MutationRoomBaton().all,
  ...MutationBeaconPlan().all,
  ...MutationUser().all,
  ...MutationAvailability().all,
  ...MutationUserBlock().all,
  ...MutationUserVote().all,
  ...MutationFcm().all,
  ...MutationDebug().all,
  ...MutationNotificationPreferences().all,
  const EmailDiscoverabilityFields().set,
  const EmailDiscoverabilityFields().dismissExplainer,
  const FeedbackPromptFields().later,
  const FeedbackPromptFields().dismiss,
  const FeedbackPromptFields().undo,
  ...MutationStatement().all,
  ...MutationTrustPreference().all,
];
