import 'package:graphql_schema2/graphql_schema2.dart';

import '../agent_activity_fields.dart';
import '../agent_grant_fields.dart';
import '../dashboard_fields.dart';
import '../email_discoverability_fields.dart';
import '../feedback_prompt_fields.dart';
import '../person_note_fields.dart';
import '../phantom_link_proposal_fields.dart';
import '../phantom_tie_fields.dart';
import 'query_beacon_display.dart';
import 'query_beacon_hierarchy.dart';
import 'query_attention.dart';
import 'query_author_invite.dart';
import 'query_beacon_involvement.dart';
import 'query_beacon_member_webs.dart';
import 'query_beacon_plan.dart';
import 'query_beacon_lobby.dart';
import 'query_beacon_room.dart';
import 'query_person_friend_context.dart';
import 'query_invite_seed_prompt.dart';
import 'query_closure.dart';
import 'query_contact.dart';
import 'query_help_offerer_forward_path.dart';
import 'query_coordination.dart';
import 'query_fact_card.dart';
import 'query_saved_fact.dart';
import 'query_forward_candidates.dart';
import 'query_constellation_activity.dart';
import 'query_constellation_field.dart';
import 'query_pending_forward.dart';
import 'query_constellation_layout_snapshots.dart';
import 'query_constellation_tag_magnets.dart';
import 'query_constellation_field_requests.dart';
import 'query_constellation_mutual_trust.dart';
import 'query_constellation_trust_chain.dart';
import 'query_forward_candidate_context.dart';
import 'query_forward_graph.dart';
import 'query_field_hidden_items.dart';
import 'query_field_search.dart';
import 'query_person_field_items.dart';
import 'query_phantom_hidden_entries.dart';
import 'query_forward_inbound.dart';
import 'query_forward_suggestions.dart';
import 'query_invite_genealogy.dart';
import 'query_invitation.dart';
import 'query_mutual_friends.dart';
import 'query_my_effective_limits.dart';
import 'query_lineage_suggestions.dart';
import 'query_person_shared_contexts.dart';
import 'query_notification_preferences.dart';
import 'query_people_list_meta.dart';
import 'query_people_tags.dart';
import 'query_statement.dart';
import 'query_quiet_forwards.dart';
import 'query_trust_preference.dart';
import 'query_user_block.dart';
import 'query_version.dart';
import 'query_post.dart';
import 'query_post_bud.dart';
import 'query_offer_accepted_dismissal.dart';

List<GraphQLObjectField<dynamic, dynamic>> get queriesAll => [
  const AgentGrantFields().list,
  const AgentActivityFields().list,
  const DashboardFields().dashboardEvents,
  const DashboardFields().dashboardFriends,
  const DashboardFields().dashboardFriendRequests,
  const DashboardFields().dashboardResults,
  const DashboardFields().dashboardResultHelpers,
  ...QueryAttention().all,
  ...QueryAuthorInvite().all,
  ...QueryBeaconDisplay().all,
  ...QueryBeaconHierarchy().all,
  ...QueryInvitation().all,
  ...QueryInviteGenealogy().all,
  ...QueryBeaconInvolvement().all,
  ...QueryBeaconMemberWebs().all,
  ...QueryBeaconPlan().all,
  ...QueryBeaconLobby().all,
  ...QueryBeaconRoom().all,
  ...QueryPost().all,
  ...QueryPostBud().all,
  QueryPersonFriendContext().personFriendContextBatch,
  ...QueryInviteSeedPrompt().all,
  ...QueryClosure().all,
  ...QueryContact().all,
  const PersonNoteFields().read,
  const PersonNoteFields().search,
  const PhantomLinkProposalFields().read,
  const PhantomLinkProposalFields().joinerReview,
  const PhantomTieFields().read,
  ...QueryHelpOffererForwardPath().all,
  ...QueryCoordination().all,
  ...QueryFactCard().all,
  ...QuerySavedFact().all,
  ...QueryForwardCandidates().all,
  ...QueryConstellationField().all,
  ...QueryConstellationActivity().all,
  const QueryPendingForward().fieldForRequest,
  ...QueryConstellationFieldRequests().all,
  ...QueryConstellationMutualTrust().all,
  ...QueryConstellationTrustChain().all,
  ...QueryForwardCandidateContext().all,
  ...QueryForwardGraph().all,
  ...QueryFieldHiddenItems().all,
  ...QueryPhantomHiddenEntries().all,
  ...QueryFieldSearch().all,
  ...QueryPersonFieldItems().all,
  ...QueryForwardInbound().all,
  ...QueryForwardSuggestions().all,
  ...QueryMutualFriends().all,
  const QueryMyEffectiveLimits().fieldForViewer,
  ...QueryLineageSuggestions().all,
  ...QueryNotificationPreferences().all,
  const EmailDiscoverabilityFields().read,
  const EmailDiscoverabilityFields().explainerDismissed,
  const FeedbackPromptFields().detail,
  ...QueryPeopleListMeta().all,
  ...QueryPeopleTags().all,
  ...QueryConstellationLayoutSnapshots().all,
  ...QueryConstellationTagMagnets().all,
  ...QueryOfferAcceptedDismissal().all,
  ...QueryPersonSharedContexts().all,
  ...QueryStatement().all,
  ...QueryTrustPreference().all,
  ...QueryQuietForwards().all,
  ...QueryUserBlock().all,
  queryVersion,
];
