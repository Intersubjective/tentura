import 'dart:async';
import 'dart:convert';
import 'dart:math' show max, min;

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_child_group.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_page.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_parent_reference.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/attention/activity_target.dart';
import 'package:tentura_server/domain/attention/attention_clear_models.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/constellation/field_arrangement.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/beacon_fact_history_entry_entity.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/entity/person_field_items_page.dart';
import 'package:tentura_server/domain/entity/forward_candidate_context.dart';
import 'package:tentura_server/domain/entity/forward_tree_edge.dart';
import 'package:tentura_server/domain/entity/gql_public/forward_graph_result.dart';
import 'package:tentura_server/domain/entity/help_path_node.dart';
import 'package:tentura_server/domain/entity/gql_public/help_offer_with_coordination_row.dart';
import 'package:tentura_server/domain/entity/invitation_entity.dart';
import 'package:tentura_server/domain/entity/notification_kind.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/domain/entity/post_bud.dart';
import 'package:tentura_server/domain/entity/post_bud_invite_candidate.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/public_user_availability_policy.dart';
import 'package:tentura_server/domain/port/agent_beacon_read_repository_port.dart';
import 'package:tentura_server/domain/port/agent_inbox_port.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura_server/domain/port/effective_limits_service.dart';
import 'package:tentura_server/domain/port/email_discoverability_port.dart';
import 'package:tentura_server/domain/port/field_search_repository_port.dart';
import 'package:tentura_server/domain/port/person_capability_event_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/user_contact_repository_port.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';
import 'package:tentura_server/domain/use_case/agent_bearer_case.dart';
import 'package:tentura_server/domain/use_case/attention_clear_case.dart';
import 'package:tentura_server/domain/use_case/author_invite_case.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/saved_fact_case.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/beacon_forward_graph_case.dart';
import 'package:tentura_server/domain/use_case/beacon_help_offerer_forward_path_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/candidate_familiarity_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/forward_inbound_query_case.dart';
import 'package:tentura_server/domain/use_case/people_list_meta_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/invite_genealogy_case.dart';
import 'package:tentura_server/domain/use_case/constellation_trust_chain_case.dart';
import 'package:tentura_server/domain/use_case/constellation_mutual_trust_case.dart';
import 'package:tentura_server/domain/use_case/beacon_member_webs_case.dart';
import 'package:tentura_server/domain/use_case/invite_seed_attestation_case.dart';
import 'package:tentura_server/domain/use_case/capability_routing_case.dart';
import 'package:tentura_server/domain/use_case/capability_projection_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidate_context_case.dart';
import 'package:tentura_server/domain/use_case/forward_candidates_case.dart';
import 'package:tentura_server/domain/use_case/field_search_case.dart';
import 'package:tentura_server/domain/use_case/field_visibility_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_requests_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/forward_suggestions_case.dart';
import 'package:tentura_server/domain/use_case/notification_preference_case.dart';
import 'package:tentura_server/domain/use_case/offer_accepted_dismissal_case.dart';
import 'package:tentura_server/domain/use_case/people_tags_case.dart';
import 'package:tentura_server/domain/use_case/person_context_case.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/post_bud_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/domain/use_case/trust_preference_case.dart';
import 'package:tentura_server/domain/use_case/user_availability_case.dart';
import 'package:tentura_server/domain/util/search_words.dart';

import '../capability_cues_json.dart';
import '../graphql/query/query_notification_preferences.dart'
    show mapNotificationPreferences;
import '../tag_evidence_json.dart';
import '../user_block_json.dart';
import 'mcp_attention.dart' show activityTargetJson;
import 'mcp_post_writes.dart';
import 'mcp_registry.dart';
import 'mcp_request_share.dart';
import 'mcp_statements.dart' show visibleStatementJson;
import 'mcp_tool_call.dart' show McpPrivateWriteRefusal, mcpPersonUnavailable;

part 'mcp_activity_reads.dart';
part 'mcp_child_reads.dart';
part 'mcp_fact_reads.dart';
part 'mcp_field_reads.dart';
part 'mcp_forward_reads.dart';
part 'mcp_participant_reads.dart';
part 'mcp_personal_reads.dart';
part 'mcp_plan_reads.dart';
part 'mcp_invitation_reads.dart';
part 'mcp_network_reads.dart';

typedef _Json = Map<String, Object?>;
typedef _PageRequest = ({
  int limit,
  String? after,
  String grantId,
  String cursorDomain,
});

final class McpPeopleReads {
  McpPeopleReads({
    required this._field,
    required this._visibility,
    required this._fieldRequests,
    required this._magnets,
    required this._snapshots,
    required this._search,
    required this._suggestions,
    required this._posts,
    required this._postCandidates,
    required this._tags,
    required this._capabilities,
    required this._notes,
    required this._contexts,
    required this._contacts,
    required this._limits,
    required this._attention,
    required this._inbox,
    required this._acceptedCards,
    required this._clearing,
    required this._contactChecksToday,
    required this._genealogy,
    required this._trustChain,
    required this._mutualTrust,
    required this._memberWebs,
    required this._isVisible,
    required this._mutualFriendIds,
    required this._invitees,
    required this._profiles,
    required this._history,
    required this._labels,
    required this._phantoms,
    required this._merges,
    required this._seeds,
    required this._invitations,
    required this._invitationTTL,
    required this._memberships,
    required this._routing,
    required this._forwards,
    required this._forwardCandidates,
    required this._forwardGraph,
    required this._forwardPath,
    required this._inbound,
    required this._forwardReasons,
    required this._blocks,
    required this._profileLookup,
    required this._forwardContext,
    required this._candidateFamiliarity,
    required this._beacons,
    required this._hierarchy,
    required this._growth,
    required this._authorInvites,
    required this._room,
    required this._facts,
    required this._savedFacts,
    required this._plans,
    required this._coordination,
    required this._settings,
    required this._availability,
    required this._notificationPreferences,
    required this._trustPreferences,
    required this._discoverability,
    required List<int> secret,
  }) : _cursorMac = Hmac(sha256, secret),
       _tagEvidenceCursor = TagEvidenceCursorCodec(secret);

  final ConstellationFieldCase _field;
  final FieldVisibilityCase _visibility;
  final ConstellationFieldRequestsCase _fieldRequests;
  final ConstellationTagMagnetCase _magnets;
  final ConstellationLayoutSnapshotCase _snapshots;
  final FieldSearchCase _search;
  final ForwardSuggestionsCase _suggestions;
  final PostCase _posts;
  final Future<Map<String, String>> Function(String) _postCandidates;
  final PeopleTagsCase _tags;
  final CapabilityProjectionCase _capabilities;
  final PersonNoteCase _notes;
  final PersonContextCase _contexts;
  final UserContactRepositoryPort _contacts;
  final EffectiveLimitsService _limits;
  final AttentionQueryPort _attention;
  final AgentInboxPort _inbox;
  final OfferAcceptedDismissalCase _acceptedCards;
  final AttentionClearCase _clearing;
  final Future<int> Function(String) _contactChecksToday;
  final Future<
    Map<String, ({int vote, bool trustsViewer, bool mutual, String createdAt})>
  >
  Function(String, List<String>)
  _profiles;
  final InviteGenealogyCase _genealogy;
  final ConstellationTrustChainCase _trustChain;
  final ConstellationMutualTrustCase _mutualTrust;
  final BeaconMemberWebsCase _memberWebs;
  final Future<bool> Function(String, String) _isVisible;
  final Future<List<String>> Function(String, String) _mutualFriendIds;
  final Future<InviteePage> Function(
    String,
    String, {
    required int limit,
    required int offset,
    ({DateTime from, DateTime to})? window,
  })
  _invitees;
  final PeopleListMetaCase _history;
  final CapabilityCase _labels;
  final PhantomCase _phantoms;
  final PhantomMergeCase _merges;
  final InviteSeedAttestationCase _seeds;
  final Duration _invitationTTL;
  final Future<List<OwnerInvitation>> Function(
    String,
    DateTime, {
    required int limit,
    String? id,
    String? after,
  })
  _invitations;
  final Future<List<String>> Function(String) _memberships;
  final CapabilityRoutingCase _routing;
  final ForwardCase _forwards;
  final ForwardCandidatesCase _forwardCandidates;
  final BeaconForwardGraphCase _forwardGraph;
  final BeaconHelpOffererForwardPathCase _forwardPath;
  final ForwardInboundQueryCase _inbound;
  final PersonCapabilityEventRepositoryPort _forwardReasons;
  final UserBlockRepositoryPort _blocks;
  final UserProfileBatchLookup _profileLookup;
  final ForwardCandidateContextCase _forwardContext;
  final CandidateFamiliarityCase _candidateFamiliarity;
  final AgentBeaconReadRepositoryPort _beacons;
  final BeaconHierarchyRepositoryPort _hierarchy;
  final PostBudCase _growth;
  final AuthorInviteCase _authorInvites;
  final BeaconRoomCase _room;
  final BeaconFactCardCase _facts;
  final SavedFactCase _savedFacts;
  final BeaconPlanCase _plans;
  final CoordinationCase _coordination;
  final Uri _settings;
  final UserAvailabilityCase _availability;
  final NotificationPreferenceCase _notificationPreferences;
  final TrustPreferenceCase _trustPreferences;
  final EmailDiscoverabilityPort _discoverability;
  final Hmac _cursorMac;
  final TagEvidenceCursorCodec _tagEvidenceCursor;

  static const _maxLimit = 100;
  static const _pageProperties = {
    'cursor': {'type': 'string'},
    'limit': {'type': 'integer', 'minimum': 1, 'maximum': _maxLimit},
  };
  static final _historyScopes = RoomHistoryScope.values.asNameMap();
  static final _stateSections = _RequestStateSection.values.asNameMap();
  static const _statuses = ['none', 'live', 'merged'];
  // Deleted Requests are never readable, so they are not a search filter.
  static final _searchStatuses = {
    for (final status in BeaconStatus.values)
      if (status != BeaconStatus.deleted) status.name: status,
  };
  static final _relations = AgentBeaconRelation.values.asNameMap();

  Map<String, McpPrincipalTool> get tools => {
    ..._activityReads,
    ..._participantReads,
    ..._childReads,
    ..._factReads,
    ..._personalReads,
    ..._planReads,
    ..._forwardReads,
    ..._networkReads,
    ..._invitationReads,
    ..._fieldReads,
    'tentura_overview': _readTool(
      'Read my account overview',
      (agent, _) => _overview(agent),
      outputFields: const [
        'profile',
        'counts',
        'effectiveCaps',
        'remainingCapacity',
        'tagCount',
        'openObligationsCount',
      ],
    ),
    'tentura_contacts_list': _readTool(
      'List my private contact names',
      (agent, args) async {
        final owner = agent.user;
        final page = _page(
          _pageRequest(agent, args, 'mcp-contacts'),
          await _contacts.fetchAllByViewer(viewerId: owner.id),
          (row) => row.subjectId,
        );
        return {
          'contacts': [
            for (final row in page.items)
              {
                'subjectId': row.subjectId,
                'contactName': _authored(
                  row.contactName,
                  owner.id,
                  owner.displayName,
                ),
              },
          ],
          'nextCursor': page.nextCursor,
        };
      },
      outputFields: const ['contacts', 'nextCursor'],
      properties: _pageProperties,
    ),
    'tentura_contexts_list': _readTool(
      'List my personal contexts',
      (agent, args) async {
        final owner = agent.user;
        final page = _page(
          _pageRequest(agent, args, 'mcp-contexts'),
          await _memberships(owner.id),
          (name) => name,
        );
        return {
          'contexts': [
            for (final name in page.items)
              {'name': _authored(name, owner.id, owner.displayName)},
          ],
          'nextCursor': page.nextCursor,
        };
      },
      outputFields: const ['contexts', 'nextCursor'],
      properties: _pageProperties,
    ),
    'tentura_person_note_search': _readTool(
      'Find people by text in my private notes',
      (agent, args) async {
        final query = _stringArgument(args, 'query');
        if (query == null) throw const FormatException('Expected query');
        final request = _pageRequest(agent, args, 'mcp-notes:$query');
        final page = _page(
          request,
          await _notes.search(
            agent.user.id,
            query,
            after: request.after,
            limit: request.limit + 1,
          ),
          (subject) => subject.id,
        );
        return {
          'person_ids': [for (final subject in page.items) subject.id],
          'nextCursor': page.nextCursor,
        };
      },
      outputFields: const ['person_ids', 'nextCursor'],
      properties: const {
        'query': {'type': 'string'},
        ..._pageProperties,
      },
      requiredFields: const ['query'],
    ),
    'tentura_person_private_labels': _readTool(
      'Read my private capability labels for a person',
      (agent, args) async {
        final id = _personId(args);
        try {
          return {
            'slugs': id.startsWith('PH')
                ? await _phantoms.capabilityLabels(
                    ownerId: agent.user.id,
                    id: id,
                  )
                : await _labels.getPrivateLabelsForUser(
                    observerId: agent.user.id,
                    subjectId: id,
                  ),
          };
        } on IdNotFoundException {
          throw mcpPersonUnavailable;
        }
      },
      outputFields: const ['slugs'],
      properties: const {
        'person_id': {'type': 'string'},
      },
      requiredFields: const ['person_id'],
    ),
    'tentura_people_list': _readTool(
      'List people on my map',
      _people,
      outputFields: const ['people', 'nextCursor'],
      properties: const {
        'tag': {'type': 'string'},
        'kind': {
          'enum': ['user', 'phantom'],
        },
        'status': {'enum': _statuses},
        'query': {'type': 'string'},
        ..._pageProperties,
      },
    ),
    'tentura_person_get': _readTool(
      'Read a person on my map',
      (agent, arguments) => _person(agent.user, arguments),
      outputFields: const ['id', 'displayName'],
      // A shared entry is a name card, never a private dossier.
      outputShapes: const [
        {
          'required': ['ties', 'help_tags'],
        },
        {
          'required': ['ownerDisplayName'],
          'maxProperties': 3,
        },
      ],
      properties: const {
        'person_id': {'type': 'string'},
      },
      requiredFields: const ['person_id'],
    ),
    'tentura_person_explain_reachability': _readTool(
      'Explain whether I can reach a person for forwarding',
      _explainReachability,
      outputFields: const ['reachable', 'reasons'],
      properties: const {
        'person_id': {'type': 'string'},
      },
      requiredFields: const ['person_id'],
    ),
    'tentura_people_context': _readTool(
      'Read my trust signals, help tags and shared work for selected people',
      _peopleContext,
      outputFields: const ['items'],
      properties: const {
        'person_ids': {
          'type': 'array',
          'minItems': 1,
          'maxItems': _maxLimit,
          'items': {'type': 'string'},
        },
      },
      requiredFields: const ['person_ids'],
    ),
    'tentura_person_tag_evidence': _readTool(
      'Read confirmations, forwards and picks for a person’s help tag',
      _personTagEvidence,
      outputFields: const ['events', 'nextCursor'],
      properties: const {
        'person_id': {'type': 'string'},
        'tag': {'type': 'string'},
        'cursor': {'type': 'string'},
      },
      requiredFields: const ['person_id', 'tag'],
    ),
    'tentura_tags_list': _readTool(
      'List my people tags and their members',
      (agent, _) => _tagList(agent.user),
      outputFields: const ['tags'],
    ),
    'tentura_field_get': _readTool(
      'Read my Field',
      _fieldSnapshot,
      outputFields: const ['nodes', 'revision', 'nextCursor'],
      properties: _pageProperties,
    ),
    'tentura_requests_list': _readTool(
      'List my Requests',
      _requests,
      outputFields: const ['items', 'nextCursor'],
      properties: _pageProperties,
    ),
    'tentura_request_search': _readTool(
      'Search my Requests and drafts by text, status and relation',
      _searchRequests,
      outputFields: const ['items', 'nextCursor'],
      properties: {
        'query': const {
          'type': 'string',
          'maxLength': kMaxFactSearchQueryChars,
        },
        'status': {'enum': _searchStatuses.keys.toList()},
        'relation': {'enum': _relations.keys.toList()},
        ..._pageProperties,
      },
    ),
    'tentura_request_get': _readTool(
      'Read Request details',
      _request,
      properties: const {
        'request_id': {'type': 'string'},
      },
      requiredFields: const ['request_id'],
      outputFields: const ['id', 'title', 'description'],
    ),
    'tentura_request_state': _readTool(
      'Read actionable Request state with selected sections',
      _requestState,
      properties: {
        'request_id': const {'type': 'string'},
        'expand': {
          'type': 'array',
          'items': {'enum': _stateSections.keys.toList()},
        },
        for (final section in _RequestStateSection.values)
          if (section.paged)
            for (final MapEntry(:key, :value) in _pageProperties.entries)
              '${section.name}_$key': value,
      },
      requiredFields: const ['request_id'],
      outputFields: const ['id', 'status', 'relation'],
      outputProperties: {
        for (final section in _RequestStateSection.values)
          section.name: {
            'type': section == _RequestStateSection.permissions
                ? 'array'
                : 'object',
          },
      },
    ),
    'tentura_discussion_read': _readTool(
      'Read discussion or Questions history without marking it read',
      _discussion,
      requiredScopes: const [mcpDiscussionReadScope],
      properties: {
        'request_id': const {'type': 'string'},
        'scope': {'enum': _historyScopes.keys.toList()},
        'message_id': const {'type': 'string'},
        ..._pageProperties,
      },
      requiredFields: const ['request_id', 'scope'],
      outputFields: const ['items', 'nextCursor'],
      outputProperties: const {
        'items': {
          'type': 'array',
          'items': {'type': 'object', 'properties': _discussionItemSchema},
        },
        'nextCursor': {
          'type': ['string', 'null'],
        },
      },
    ),
    'tentura_discussion_watermarks': _readTool(
      'Read how far each Discussion member has read (seen-by watermarks)',
      _watermarks,
      requiredScopes: const [mcpDiscussionReadScope],
      properties: const {
        'request_id': {'type': 'string'},
      },
      requiredFields: const ['request_id'],
      closed: true,
      outputFields: const ['items'],
      outputProperties: const {
        'items': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'userId': {'type': 'string'},
              'lastSeenAt': {'type': 'string', 'format': 'date-time'},
            },
            'required': ['userId', 'lastSeenAt'],
          },
        },
      },
    ),
    'tentura_post_state': _readTool(
      'Read my participation and visible Post state',
      _postState,
      properties: const {
        'post_id': {'type': 'string'},
      },
      requiredFields: const ['post_id'],
      closed: true,
      outputFields: const ['participation'],
      outputProperties: const {
        'participation': {
          'enum': ['author', 'addressee', 'left'],
        },
        'kind': {'const': 'post'},
        'status': {'type': 'string'},
        'expiresAt': {
          'type': ['string', 'null'],
          'format': 'date-time',
        },
      },
    ),
    'tentura_post_first_responses': _readTool(
      'List first responder IDs on my Post',
      _firstResponders,
      properties: const {
        'post_id': {'type': 'string'},
        ..._pageProperties,
      },
      requiredFields: const ['post_id'],
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: const {
        'items': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'nextCursor': {
          'type': ['string', 'null'],
        },
      },
    ),
    'tentura_post_get': _readTool(
      'Read an addressed Post summary',
      _post,
      properties: const {
        'post_id': {'type': 'string'},
      },
      requiredFields: const ['post_id'],
      outputFields: const [
        'post_id',
        'authorId',
        'rootExcerpt',
        'expiresAt',
        'heroIconId',
        'heroColorId',
      ],
      outputProperties: const {'pinnedAt': _activityNullableString},
    ),
    'tentura_post_list': _readTool(
      'List my Posts, including my drafts',
      _postList,
      properties: _pageProperties,
      outputFields: const ['items', 'nextCursor'],
    ),
    'tentura_post_recipients': _readTool(
      'Preview eligible recipients of my Post',
      (agent, args) => _post(agent, args, recipients: true),
      properties: const {
        'post_id': {'type': 'string'},
        ..._pageProperties,
      },
      requiredFields: const ['post_id'],
      outputFields: const ['items', 'nextCursor'],
    ),
    'tentura_request_forward_candidates': _readTool(
      'List possible Request recipients or explain one candidate’s path',
      _requestRecipients,
      properties: const {
        'request_id': {'type': 'string'},
        'candidate_id': {'type': 'string'},
        'suggest': {'type': 'boolean'},
        'query': {'type': 'string'},
        ..._pageProperties,
      },
      requiredFields: const ['request_id'],
      outputFields: const ['items', 'nextCursor', 'context'],
      outputProperties: const {
        'suggestions': {'type': 'object'},
      },
    ),
    'tentura_candidate_assess': _readTool(
      'Assess a candidate for my Request',
      (agent, arguments) => _assessCandidate(agent.user.id, arguments),
      properties: const {
        'request_id': {'type': 'string'},
        'user_id': {'type': 'string'},
      },
      requiredFields: const ['request_id', 'user_id'],
      outputFields: const [
        'familiarity',
        'reasons',
        'flags',
        'offer',
        'preapproved',
      ],
    ),
  };

  Future<_Json> _postState(AuthenticatedAgent agent, _Json args) async {
    final id = _stringArgument(args, 'post_id');
    if (id == null) throw const FormatException('Expected post_id');
    final viewer = agent.user.id;
    final post = await _posts.postSummary(viewerId: viewer, beaconId: id);
    if (post == null) {
      if (await _beacons.hasLeftPost(viewerId: viewer, postId: id)) {
        return {'participation': 'left'};
      }
      throw postUnavailable;
    }
    return {
      'participation': post.isAuthor ? 'author' : 'addressee',
      'kind': 'post',
      'status': post.status.name,
      'expiresAt': post.expiresAt?.toUtc().toIso8601String(),
    };
  }

  Future<_Json> _firstResponders(AuthenticatedAgent agent, _Json args) async {
    final id = _stringArgument(args, 'post_id');
    if (id == null) throw const FormatException('Expected post_id');
    final page = _pageRequest(agent, args, 'mcp-post-responses:$id');
    final ids = await _beacons.firstResponders(
      viewerId: agent.user.id,
      postId: id,
      after: page.after,
      limit: page.limit + 1,
    );
    if (ids == null) throw postUnavailable;
    final (:items, :nextCursor) = _page(page, ids, (user) => user);
    return {'items': items, 'nextCursor': nextCursor};
  }

  Future<_Json> _postList(AuthenticatedAgent agent, _Json args) async {
    final page = _pageRequest(agent, args, 'mcp-posts');
    final rows = await _posts.myPosts(agent.user.id);
    final (:items, :nextCursor) = _page(page, rows, (row) => row.id);
    return {
      'items': [
        for (final post in items)
          {'post_id': post.id, 'status': post.status.smallintValue},
      ],
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _post(
    AuthenticatedAgent agent,
    _Json args, {
    bool recipients = false,
  }) async {
    final id = _stringArgument(args, 'post_id');
    if (id == null) throw const FormatException('Expected post_id');
    final viewer = agent.user.id;
    final post = await _posts.postSummary(viewerId: viewer, beaconId: id);
    if (post == null || recipients && !post.isAuthor) {
      throw postUnavailable;
    }
    if (recipients) {
      final page = _pageRequest(agent, args, 'mcp-post-recipients:$id');
      final peers = await _postCandidates(viewer);
      final eligible = await _forwards.eligiblePostRecipients(
        senderId: viewer,
        beaconId: id,
        recipientIds: peers.keys,
      );
      final (:items, :nextCursor) = _page(
        page,
        peers.entries.where((p) => eligible.contains(p.key)),
        (p) => p.key,
      );
      return {
        'items': [
          for (final p in items)
            {'id': p.key, 'displayName': _authored(p.value, p.key, p.value)},
        ],
        'nextCursor': nextCursor,
      };
    }
    return {
      'post_id': post.id,
      'authorId': post.authorId,
      'authorName': _authored(post.authorName, post.authorId, post.authorName),
      'authorAvatar': post.authorAvatar,
      'forwardedById': post.forwardedById,
      'forwardedByName': switch (post.forwardedByName) {
        final name? => _authored(name, post.forwardedById, name),
        null => null,
      },
      'rootExcerpt': switch (post.rootExcerpt) {
        final text? => _authored(text, post.authorId, post.authorName),
        null => null,
      },
      'heroIconId': post.heroIconId,
      'heroColorId': post.heroColorId,
      'rootImageUrl': post.rootImageUrl,
      'rootImageUrls': post.rootImageUrls,
      'rootImageCount': post.rootImageCount,
      'status': post.status.smallintValue,
      'expiresAt': post.expiresAt?.toUtc().toIso8601String(),
      'pinnedAt': post.pinnedAt?.toUtc().toIso8601String(),
    };
  }

  Future<_Json> _requests(AuthenticatedAgent agent, _Json arguments) async {
    final page = _pageRequest(agent, arguments, 'mcp-requests-list');
    final rows = await _beacons.listRequests(
      viewerId: agent.user.id,
      after: page.after,
      limit: page.limit + 1,
    );
    final (:items, :nextCursor) = _page(page, rows, (row) => row.id);
    return {
      'items': [
        for (final row in items)
          {
            'id': row.id,
            'title': _authored(row.title, row.authorId, row.authorName),
            'relation': row.relation.name,
          },
      ],
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _searchRequests(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final folded = foldSearchQuery(_stringArgument(arguments, 'query') ?? '');
    if (folded.runes.length > kMaxFactSearchQueryChars) {
      throw const FormatException('Query is too long');
    }
    final search = (
      words: searchWords(folded).take(kMaxFactSearchWords).toList(),
      status: _enumArgument(arguments, 'status', _searchStatuses),
      relation: _enumArgument(arguments, 'relation', _relations),
    );
    // An unfiltered search is tentura_requests_list.
    if (search case (words: [], status: null, relation: null)) {
      throw const FormatException('Expected query, status or relation');
    }
    final page = _pageRequest(agent, arguments, 'mcp-request-search');
    final rows = await _beacons.listRequests(
      viewerId: agent.user.id,
      after: page.after,
      limit: page.limit + 1,
      search: search,
    );
    final (:items, :nextCursor) = _page(page, rows, (row) => row.id);
    return {
      'items': [
        for (final row in items)
          {
            'id': row.id,
            'title': _authored(row.title, row.authorId, row.authorName),
            'status': row.status.name,
            'relation': row.relation.name,
          },
      ],
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _requestRecipients(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final viewerId = agent.user.id;
    final beaconId = shareRequestId(arguments['request_id']);
    final context = await _forwards.forwardableRequestContext(
      beaconId: beaconId,
      senderId: viewerId,
    );
    if (context == null) throw requestShareUnavailable;

    final candidateId = _stringArgument(arguments, 'candidate_id');
    if (candidateId != null) {
      final path = await _forwardContext.load(
        viewerId: viewerId,
        candidateId: candidateId,
        context: context,
      );
      return {
        ..._emptyPage,
        'context': {
          'status': switch (path.status) {
            ForwardCandidateContextStatus.path => 'path',
            ForwardCandidateContextStatus.longPath => 'long_path',
            ForwardCandidateContextStatus.unavailable => 'unavailable',
          },
          'nodes': [
            for (final node in path.nodes)
              {
                'id': node.id,
                'kind': node.kind.name,
                'displayName': node.displayName,
              },
          ],
        },
      };
    }

    final page = _pageRequest(agent, arguments, 'mcp-recipients:$beaconId');
    final suggest = _expansion(arguments, 'suggest');
    final typedQuery = _stringArgument(arguments, 'query');
    final peers = await _forwardCandidates.fetch(
      viewerId: viewerId,
      context: context,
    );
    final (:items, :nextCursor) = _anchoredPage(page, peers, (peer) => peer.id);
    final (:alreadyShared, :dismissed) = await _forwards.recipientRestrictions(
      beaconId: beaconId,
      senderId: viewerId,
    );
    return {
      'items': [
        for (final peer in items)
          {
            'id': peer.id,
            'displayName': peer.displayName,
            'reason': peer.forwardReach?.kind.wireValue,
            'restrictions': [
              if (alreadyShared.contains(peer.id)) 'already_shared',
              if (dismissed.contains(peer.id)) 'dismissed',
            ],
          },
      ],
      'nextCursor': nextCursor,
      'context': null,
      if (suggest)
        'suggestions': await _suggestedRecipients(
          viewerId: viewerId,
          beaconId: beaconId,
          context: context,
          typedQuery: typedQuery,
        ),
    };
  }

  Future<_Json> _suggestedRecipients({
    required String viewerId,
    required String beaconId,
    required String context,
    required String? typedQuery,
  }) async {
    try {
      final (:query, :found) = await _suggestions.suggest(
        viewerId: viewerId,
        beaconId: beaconId,
        context: context,
        typedQuery: typedQuery,
      );
      return {
        // The text of a Request may be someone else's words.
        'query': _authored(query, null, null),
        'people': found.people.map(_foundPerson).toList(),
        'availability': found.availability.name,
      };
    } on UnauthorizedException {
      // Lost since the check above.
      throw requestShareUnavailable;
    }
  }

  Future<_Json> _discussion(AuthenticatedAgent agent, _Json arguments) async {
    final beaconId = _requestId(arguments);
    final scope = _historyScopes[arguments['scope']];
    if (scope == null) throw const FormatException('Invalid scope');
    final page = _pageRequest(
      agent,
      arguments,
      'mcp-discussion-read:${scope.name}:$beaconId',
    );
    final before = switch (page.after) {
      null => null,
      final String payload => switch (jsonDecode(payload)) {
        [final String at, final String id] => (
          createdAt: DateTime.parse(at),
          id: id,
        ),
        _ => throw const FormatException('Invalid cursor'),
      },
    };
    final messageId = _stringArgument(arguments, 'message_id');
    final rows = await _room.readDiscussion(
      beaconId: beaconId,
      userId: agent.user.id,
      scope: scope,
      before: before,
      messageId: messageId,
      limit: messageId == null ? page.limit + 1 : 1,
    );
    // A lookup outside the viewer's scope reads exactly like a missing one.
    if (rows == null || (messageId != null && rows.isEmpty)) {
      throw const FormatException('Discussion unavailable');
    }
    final items = rows.take(page.limit).toList();
    return {
      'items': items.map(_discussionItem).toList(),
      'nextCursor': rows.length > page.limit
          ? _cursor(
              page.cursorDomain,
              page.grantId,
              jsonEncode([items.last['createdAt'], items.last['id']]),
            )
          : null,
    };
  }

  /// The General room's peer read watermarks, as the app's "seen by" shows
  /// them. Reading them marks nothing seen.
  Future<_Json> _watermarks(AuthenticatedAgent agent, _Json arguments) async {
    final beaconId = _requestId(arguments);
    try {
      final rows = await _room.listMainRoomReadWatermarks(
        beaconId: beaconId,
        userId: agent.user.id,
      );
      return {
        'items': [
          for (final row in rows)
            {
              'userId': row.userId,
              'lastSeenAt': row.lastSeenAt.toUtc().toIso8601String(),
            },
        ],
      };
    } on UnauthorizedException {
      // Outside the room reads exactly like an unknown Request.
      throw const FormatException('Discussion unavailable');
    }
  }

  Future<_Json> _requestState(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final beaconId = _requestId(arguments);
    final expand = switch (arguments['expand']) {
      null => const <_RequestStateSection>{},
      final List<Object?> names => {
        for (final name in names)
          _stateSections[name] ??
              (throw const FormatException('Invalid expand')),
      },
      _ => throw const FormatException('Invalid expand'),
    };
    // Every page argument is checked before any data is read.
    _PageRequest page(_RequestStateSection section) => _pageRequest(
      agent,
      arguments,
      'mcp-request-state:${section.name}:$beaconId',
      prefix: '${section.name}_',
    );
    final requirements = page(_RequestStateSection.requirements);
    final media = page(_RequestStateSection.media);
    final links = page(_RequestStateSection.links);
    final obligations = page(_RequestStateSection.obligations);
    final activity = page(_RequestStateSection.activity);
    final viewerId = agent.user.id;
    final state = await _beacons.readRequestState(
      beaconId: beaconId,
      viewerId: viewerId,
    );
    if (state == null) throw const FormatException('Request is unavailable');
    final isAuthor = state.accessReasons.contains(BeaconAccessReason.author);
    return {
      'id': state.id,
      'status': state.status.name,
      'relation': {
        'accessLevel': state.accessLevel.name,
        'accessReasons': [
          for (final reason in BeaconAccessReason.values)
            if (state.accessReasons.contains(reason)) reason.name,
        ],
      },
      for (final section in expand)
        section.name: switch (section) {
          _RequestStateSection.requirements => _requestRequirements(
            state,
            requirements,
          ),
          _RequestStateSection.obligations => await _requestObligations(
            agent,
            beaconId,
            obligations,
          ),
          _RequestStateSection.activity => await _activityLog(
            agent,
            beaconId,
            activity,
          ),
          _RequestStateSection.media => {
            ...await _requestMedia(beaconId, viewerId, media),
            'heroIconId': state.heroIconId,
            'heroColorId': state.heroColorId,
            if (state.coverImageId case final cover?) ...{
              'coverImageId': cover,
              'coverSource': state.coverSource.name,
            },
          },
          _RequestStateSection.links => await _requestLinks(
            beaconId,
            viewerId,
            links,
            discussionLinks: [
              if (agent.principal.canReadDiscussion) ...RoomLinkKind.values,
            ],
          ),
          _RequestStateSection.timing => {
            'createdAt': state.createdAt.toIso8601String(),
            'updatedAt': state.updatedAt.toIso8601String(),
            'statusChangedAt': state.statusChangedAt?.toIso8601String(),
            'startAt': state.startAt?.toIso8601String(),
            'endAt': state.endAt?.toIso8601String(),
            'deadlineDate': state.deadlineDate,
            if (state.finalCheck case final review?) ...{
              'epoch': review.epoch,
              'closesAt': review.closesAt.toIso8601String(),
              'extensionsUsed': review.extensionsUsed,
            },
          },
          // The rules BeaconCase.update, ClosureCase.close and the forward
          // policy apply to this principal.
          _RequestStateSection.permissions => [
            if (isAuthor && state.status.allowsEdit) 'edit',
            if (isAuthor && state.status.isOpenFamily) 'close',
            if (state.viewerCanForward) 'forward',
          ],
        },
    };
  }

  /// The Request's needs in stored order, the primary one flagged.
  _Json _requestRequirements(AgentRequestState state, _PageRequest page) {
    final start = switch (page.after) {
      null => 0,
      final String payload => switch (jsonDecode(payload)) {
        [final int index] when index > 0 && index < state.needs.length => index,
        _ => throw const FormatException('Invalid cursor'),
      },
    };
    final end = min(start + page.limit, state.needs.length);
    return {
      'items': [
        for (final slug in state.needs.sublist(start, end))
          {'need': slug, 'primary': slug == state.primaryNeedSlug},
      ],
      'nextCursor': end < state.needs.length
          ? _cursor(page.cursorDomain, page.grantId, jsonEncode([end]))
          : null,
    };
  }

  Future<_Json> _requestMedia(
    String beaconId,
    String viewerId,
    _PageRequest page,
  ) async {
    final after = switch (page.after) {
      null => null,
      final String payload => switch (jsonDecode(payload)) {
        [final int position, final String id] => (position: position, id: id),
        _ => throw const FormatException('Invalid cursor'),
      },
    };
    final rows = await _beacons.listRequestImages(
      beaconId: beaconId,
      viewerId: viewerId,
      after: after,
      limit: page.limit + 1,
    );
    final items = rows.take(page.limit).toList();
    return {
      'items': [
        for (final image in items)
          {'id': image.key.id, 'width': image.width, 'height': image.height},
      ],
      'nextCursor': rows.length > page.limit
          ? _cursor(
              page.cursorDomain,
              page.grantId,
              jsonEncode([items.last.key.position, items.last.key.id]),
            )
          : null,
    };
  }

  /// Child Requests the viewer may read, in the order the Request screen
  /// lists its active children, then the [discussionLinks] of the Discussion.
  Future<_Json> _requestLinks(
    String beaconId,
    String viewerId,
    _PageRequest page, {
    required List<RoomLinkKind> discussionLinks,
  }) async {
    // The signed continuation is either the hierarchy's opaque cursor or
    // `<kind>:<message ID>` (an empty ID starts that kind).
    final after = page.after;
    final resumed = after == null
        ? -1
        : discussionLinks.indexWhere(
            (kind) => after.startsWith('${kind.name}:'),
          );
    final children = resumed >= 0
        ? null
        : await _hierarchy.listChildren(
            parentBeaconId: beaconId,
            viewerId: viewerId,
            group: BeaconHierarchyChildGroup.active,
            first: page.limit,
            after: after,
          );
    final items = <_Json>[
      if (children != null)
        for (final child in children.summaries)
          {
            'id': child.beaconId,
            'kind': 'child',
            'title': _authored(
              child.title ?? '',
              child.owner?.id,
              child.owner?.displayName,
            ),
            'status': child.status.name,
          },
    ];
    var next = children?.nextCursor;
    for (final (index, kind) in discussionLinks.indexed) {
      if (next != null) break;
      if (index < resumed) continue;
      final remaining = page.limit - items.length;
      final id = index == resumed
          ? after?.substring(kind.name.length + 1)
          : null;
      final links = await _room.roomLinks(
        beaconId: beaconId,
        viewerId: viewerId,
        kind: kind,
        after: id == null || id.isEmpty ? null : id,
        limit: remaining + 1,
      );
      for (final link in links.take(remaining)) {
        items.add({
          'kind': kind.name,
          'messageId': link.messageId,
          'pollId': ?link.pollId,
        });
      }
      if (links.length > remaining) {
        next =
            '${kind.name}:'
            '${remaining == 0 ? '' : links[remaining - 1].messageId}';
      }
    }
    return {
      'items': items,
      'nextCursor': switch (next) {
        null => null,
        final String next => _cursor(page.cursorDomain, page.grantId, next),
      },
    };
  }

  Future<_Json> _request(AuthenticatedAgent agent, _Json arguments) async {
    final beaconId = _requestId(arguments);
    final viewerId = agent.user.id;
    final beacon = await _beacons.readRequest(
      beaconId: beaconId,
      viewerId: viewerId,
    );
    if (beacon == null) throw const FormatException('Request is unavailable');

    final (:members, :messages, :questions) = await _room.readRequestRoom(
      beaconId: beaconId,
      userId: viewerId,
      includeDiscussions: agent.principal.effectiveScopes.contains(
        mcpDiscussionReadScope,
      ),
    );
    final offers = await _requestOffers(beacon, viewerId);
    return {
      'id': beacon.id,
      'title': _authored(beacon.title, beacon.authorId, beacon.authorName),
      'description': _authored(
        beacon.description,
        beacon.authorId,
        beacon.authorName,
      ),
      if (members != null)
        'members': [
          for (final member in members)
            {'id': member['userId'], 'displayName': member['userTitle']},
        ],
      'offers': ?offers,
      if (messages != null) 'messages': messages.map(_requestMessage).toList(),
      if (questions != null)
        'questions': questions.map(_requestMessage).toList(),
    };
  }

  Future<List<_Json>?> _requestOffers(
    AgentBeaconSummary beacon,
    String viewerId,
  ) async {
    final pending = await _coordination.pendingOffersForManager(
      beaconId: beacon.id,
      viewerId: viewerId,
    );
    if (pending == null) return null;
    return [
      for (final offer in pending)
        if (beacon.authorId != viewerId)
          _requestOffer(offer)
        else if (await _candidateFamiliarity.assess(
              viewerId,
              beacon.id,
              offer.userId,
            )
            case final CandidateAssessment assessment)
          _requestOffer(offer, familiarity: assessment.familiarity),
    ];
  }

  Future<_Json> _assessCandidate(String viewerId, _Json arguments) async {
    final requestId = _stringArgument(arguments, 'request_id');
    final candidateId = _stringArgument(arguments, 'user_id');
    if (requestId == null ||
        requestId.trim().isEmpty ||
        candidateId == null ||
        candidateId.trim().isEmpty) {
      throw const FormatException('Expected request_id and user_id');
    }
    final assessment = await _candidateFamiliarity.assess(
      viewerId,
      requestId,
      candidateId,
    );
    if (assessment == null) {
      throw const FormatException('Candidate is unavailable for this Request');
    }
    final (
      :evidence,
      :mutualConnections,
      :hasNote,
      :tagIds,
      :forwardVia,
      :newAccount,
      :preapproved,
      :familiarity,
    ) = assessment;
    return {
      'familiarity': _familiarity(familiarity),
      'reasons': [
        for (final id in evidence.mergedPhantomIds)
          {'kind': 'merged_from_my_person', 'phantom_id': id},
        if (evidence.mutualSince case final DateTime since)
          {'kind': 'mutual_connection', 'since': since.toIso8601String()}
        else if (evidence.connectsToCandidate)
          {'kind': 'i_connect_to_them'},
        if (mutualConnections case (:final count, :final ids))
          {
            'kind': 'mutual_connections',
            'n': count,
            'ids': ids,
          },
        if (hasNote) {'kind': 'my_note'},
        if (tagIds.isNotEmpty) {'kind': 'my_tags', 'ids': tagIds},
        if (forwardVia != null) {'kind': 'forward_path', 'via': forwardVia},
        if (evidence.sharedRequests > 0)
          {'kind': 'shared_requests', 'n': evidence.sharedRequests},
      ],
      'flags': [
        if (newAccount) 'new_account',
        if (forwardVia == null) 'no_path',
      ],
      'offer': {
        'message': _authored(
          evidence.offer.message,
          candidateId,
          evidence.displayName,
        ),
        'help_types': evidence.offer.helpTypes,
        'kind': evidence.offer.isBackup ? 'backup' : 'regular',
      },
      'preapproved': preapproved,
    };
  }

  Future<ConstellationFieldSnapshot> _map(String ownerId) =>
      _field.readSnapshot(
        viewerId: ownerId,
        context: kConstellationContext,
        params: (
          filters: ConstellationFieldMembershipFilters.defaults,
          projection: ConstellationProjection.people,
        ),
      );

  Future<_Json> _overview(AuthenticatedAgent agent) async {
    final (:user, :grant, principal: _) = agent;
    final snapshot = await _map(user.id);
    final limits = await _limits.forOwner(user.id);
    final tagCount = (await _tags.list(ownerId: user.id)).length;
    final checks = await _contactChecksToday(user.id);
    final obligations = (await _attention.attentionFeed(
      accountId: user.id,
      view: AttentionFeedView.needsYou,
      limit: 1,
    )).summary.needsYouTotal;
    final phantoms = snapshot.phantoms.length;
    return {
      'profile': {'id': user.id, 'displayName': user.displayName},
      'counts': {
        'people': phantoms + snapshot.fieldUsers(user.id).length,
        'phantoms': phantoms,
      },
      'effectiveCaps': {
        'activePhantomCap': limits.activePhantomCap,
        'contactCheckDaily': limits.contactCheckDaily,
      },
      'remainingCapacity': {
        'phantoms': max(0, limits.activePhantomCap - phantoms),
        'contactChecks': max(0, limits.contactCheckDaily - checks),
      },
      'tagCount': tagCount,
      'openObligationsCount': obligations,
      if (clock.now().difference(grant.createdAt) < const Duration(days: 1))
        'rights_notice': {
          'scopes': grant.consent.scopes,
          'policy': agentGrantPolicyJson(grant.consent.policy),
          'settingsLink': _settings.toString(),
        },
    };
  }

  Future<_Json> _people(AuthenticatedAgent agent, _Json arguments) async {
    final request = _pageRequest(agent, arguments, 'mcp-people-list');
    final kind = _stringArgument(arguments, 'kind');
    final status = _stringArgument(arguments, 'status');
    if ((kind != null && kind != 'user' && kind != 'phantom') ||
        (status != null && !_statuses.contains(status))) {
      throw const FormatException('Invalid person filter');
    }
    final tag = _stringArgument(arguments, 'tag');
    final query = _stringArgument(arguments, 'query')?.trim().toLowerCase();
    final user = agent.user;
    final snapshot = await _map(user.id);
    final contacts = {
      for (final entry in await _contacts.fetchAllByViewer(viewerId: user.id))
        entry.subjectId: entry.contactName,
    };
    final people = [
      for (final peer in snapshot.fieldUsers(user.id))
        (
          id: peer.id,
          kind: 'user',
          name: contacts[peer.id] ?? peer.displayName ?? '',
          tagIds: peer.ownTagIds,
          status: peer.mergedPhantom == null ? 'none' : 'merged',
          authorId: contacts.containsKey(peer.id) ? user.id : peer.id,
          author: contacts.containsKey(peer.id)
              ? user.displayName
              : peer.displayName,
        ),
      for (final phantom in snapshot.phantoms)
        (
          id: phantom.id,
          kind: 'phantom',
          name: phantom.displayName,
          tagIds: phantom.ownTagIds,
          status: phantom.inviteState.name,
          authorId: user.id,
          author: user.displayName,
        ),
    ];
    final (items: page, :nextCursor) = _page(
      request,
      people.where(
        (person) =>
            (kind == null || kind == person.kind) &&
            (status == null || status == person.status) &&
            (tag == null || person.tagIds.contains(tag)) &&
            (query == null || person.name.toLowerCase().contains(query)),
      ),
      (person) => person.id,
    );
    final peers = [
      for (final person in page)
        if (person.kind == 'user') person.id,
    ];
    final profiles = await _profiles(user.id, peers);
    final history = {
      if (peers.isNotEmpty)
        for (final row in await _history.fetch(viewerId: user.id)) row.id: row,
    };
    return {
      'people': [
        for (final person in page)
          {
            'id': person.id,
            'kind': person.kind,
            'displayName': _authored(
              person.name,
              person.authorId,
              person.author,
            ),
            'tagIds': person.tagIds,
            'status': person.status,
            if (profiles[person.id] case final profile?) ...{
              'myVote': profile.vote,
              'trustsViewer': profile.trustsViewer,
              'isMutualFriend': profile.mutual,
            },
            if (history[person.id] case final meta?) ...{
              'newSince': meta.newSince?.toUtc().toIso8601String(),
              'newReason': meta.newReason?.name,
              'lastInteractionAt': meta.lastInteractionAt
                  ?.toUtc()
                  .toIso8601String(),
            },
          },
      ],
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _fieldSnapshot(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final pageRequest = _pageRequest(agent, arguments, 'mcp-field-get');
    final owner = agent.user;
    final snapshot = await _map(owner.id);
    final projection = snapshot.anchorProjection;
    final tombstones = <ConstellationAnchorTarget>{
      for (final peer in projection.pinnedPeers)
        if (peer.pinState == kConstellationPinStateTombstone)
          ConstellationAnchorTarget.person(peer.id),
      for (final request in projection.pinnedRequests)
        if (request.pinState == kConstellationPinStateTombstone)
          ConstellationAnchorTarget.beacon(request.id),
    };
    final positions = {
      for (final anchor in projection.anchors)
        if (!tombstones.contains(anchor.target)) anchor.target: anchor.position,
    };
    final names = {
      for (final peer in snapshot.peers) peer.id: peer.displayName,
      owner.id: owner.displayName,
    };
    final hidden = {
      for (final item in await _visibility.hiddenItems(viewerId: owner.id))
        item.targetId,
    };
    final nodes = [
      for (final peer in snapshot.fieldUsers(owner.id))
        if (!hidden.contains(peer.id))
          (
            target: ConstellationAnchorTarget.person(peer.id),
            label: _authored(peer.displayName ?? '', peer.id, peer.displayName),
            tagIds: peer.ownTagIds,
          ),
      for (final phantom in snapshot.phantoms)
        (
          target: ConstellationAnchorPhantomTarget(phantom.id),
          label: _authored(phantom.displayName, owner.id, owner.displayName),
          tagIds: phantom.ownTagIds,
        ),
      for (final request in snapshot.fieldRequests.values)
        if (!hidden.contains(request.id))
          (
            target: ConstellationAnchorTarget.beacon(request.id),
            label: _authored(
              request.title,
              request.authorId,
              names[request.authorId],
            ),
            tagIds: const <String>[],
          ),
    ];
    final (:items, :nextCursor) = _page(
      pageRequest,
      nodes,
      (node) => node.target.id,
    );
    return {
      'nodes': [
        for (final (:target, :label, :tagIds) in items)
          _fieldNode(target, label, tagIds, positions[target]),
      ],
      'revision': projection.revision.toDecimalString(),
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _explainReachability(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final viewer = agent.user.id;
    final id = _personId(arguments);
    final snapshot = await _map(viewer);
    final evidence = await _contexts.explainReachability(
      viewerId: viewer,
      peerId: id,
      context: kConstellationContext,
      onMap: snapshot.fieldUsers(viewer).any((peer) => peer.id == id),
    );
    if (evidence == null) throw mcpPersonUnavailable;
    return {
      'reachable': evidence.reachable,
      'reasons': [
        if (evidence.mutual) {'kind': 'mutual_visibility'},
        if (evidence.requests.isNotEmpty)
          {'kind': 'shared_active_request', 'ids': evidence.requests},
        if (evidence.connections.isNotEmpty)
          {
            'kind': 'mutual_connections',
            'n': evidence.connections.length,
            'ids': evidence.connections,
          },
      ],
    };
  }

  Future<_Json> _peopleContext(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final input = arguments['person_ids'];
    if (input is! List<Object?> || input.isEmpty || input.length > _maxLimit) {
      throw const FormatException('Expected 1 to 100 person IDs');
    }
    final ids = <String>{};
    for (final id in input) {
      if (id is! String || id.trim().isEmpty) {
        throw const FormatException('Invalid person ID');
      }
      ids.add(id);
    }
    final owner = agent.user;
    final snapshot = await _map(owner.id);
    final names = <String, Object?>{
      for (final peer in snapshot.fieldUsers(owner.id))
        if (ids.contains(peer.id)) peer.id: peer.displayName,
    };
    final peers = names.keys.toList();
    for (final phantom in snapshot.phantoms) {
      if (ids.contains(phantom.id)) {
        names[phantom.id] = _authored(
          phantom.displayName,
          owner.id,
          owner.displayName,
        );
      }
    }
    for (final foreign in snapshot.foreignPhantoms) {
      if (ids.contains(foreign.id)) {
        names[foreign.id] = _authored(
          foreign.displayName,
          foreign.ownerId,
          foreign.ownerDisplayName,
        );
      }
    }
    final profiles = await _profiles(owner.id, peers);
    final includeProfile = _expansion(arguments, 'include_profile');
    final shared = await _contexts.sharedContextsBatch(
      viewerId: owner.id,
      peerIds: peers,
    );
    final tags = await _capabilities.subjectivePeerTags(
      actorId: owner.id,
      peerIds: peers,
    );
    final byPeer = <String, List<TagProjection>>{};
    for (final tag in tags) {
      (byPeer[tag.subjectUserId] ??= []).add(tag);
    }
    return {
      'items': [
        for (final id in ids)
          if (names.containsKey(id))
            {
              'id': id,
              'displayName': names[id],
              'myVote': profiles[id]?.vote ?? 0,
              if (includeProfile && profiles[id] != null)
                'createdAt': profiles[id]?.createdAt,
              'help_tags': _helpTags(byPeer[id] ?? const []),
              'sharedRequests': _sharedRequests(shared[id] ?? const []),
              'sharedContexts': [
                for (final request in shared[id] ?? const <SharedContext>[])
                  {'kind': 'shared_active_request', 'id': request.beaconId},
              ],
            }
          else
            {
              'id': id,
              'status': 'unavailable',
              if (includeProfile) 'code': 'person_unavailable',
            },
      ],
    };
  }

  Future<_Json> _person(UserEntity owner, _Json arguments) async {
    final id = _personId(arguments);
    final snapshot = await _map(owner.id);
    final ties = [
      for (final tie in snapshot.ties)
        if (tie.fromId == id || tie.toId == id) _tie(tie),
    ];
    for (final phantom in snapshot.phantoms) {
      if (phantom.id != id) continue;
      return {
        'id': id,
        'displayName': _authored(
          phantom.displayName,
          owner.id,
          owner.displayName,
        ),
        'note': await _note(owner, PersonSubject.phantom(id)),
        'tagIds': phantom.ownTagIds,
        'ties': ties,
        'help_tags': const [],
        'hasPrivateAvatar': phantom.hasPrivateAvatar,
        'inviteState': phantom.inviteState.name,
      };
    }
    for (final foreign in snapshot.foreignPhantoms) {
      if (foreign.id != id) continue;
      return _sharedEntry(id, foreign.displayName, foreign.ownerDisplayName);
    }
    for (final peer in snapshot.fieldUsers(owner.id)) {
      if (peer.id != id) continue;
      final contactName = await _contacts.getName(
        viewerId: owner.id,
        subjectId: id,
      );
      final shared = await _contexts.sharedContexts(
        viewerId: owner.id,
        peerId: id,
      );
      final helpTags = await _capabilities.subjectiveTags(
        actorId: owner.id,
        targetId: id,
      );
      return {
        'id': id,
        'displayName': peer.displayName,
        'note': await _note(owner, PersonSubject.user(id)),
        'tagIds': peer.ownTagIds,
        'ties': ties,
        'help_tags': _helpTags(helpTags),
        'capabilityCues': await capabilityCuesJson(_labels, owner.id, id),
        'hasPrivateAvatar': peer.privateAvatarObjectKey != null,
        'contactName': contactName == null
            ? null
            : _authored(contactName, owner.id, owner.displayName),
        'sharedRequests': _sharedRequests(shared),
        'trustSignals': {
          'myVote': (await _profiles(owner.id, [id]))[id]?.vote ?? 0,
        },
      };
    }
    throw mcpPersonUnavailable;
  }

  Future<_Json> _personTagEvidence(
    AuthenticatedAgent agent,
    _Json arguments,
  ) async {
    final person = _stringArgument(arguments, 'person_id');
    final tag = _stringArgument(arguments, 'tag');
    if (person == null || person.isEmpty || tag == null) {
      throw const FormatException('Expected person_id and tag');
    }
    final scope = jsonEncode(['mcp', agent.principal.grantId, person, tag]);
    final cursor = _stringArgument(arguments, 'cursor');
    final evidence = await _capabilities.tagEvidence(
      actorId: agent.user.id,
      targetId: person,
      slug: tag,
      cursor: cursor == null
          ? null
          : _tagEvidenceCursor.decode(cursor, scope: scope),
    );
    return {
      if (_expansion(arguments, 'include_explanation'))
        'tagExplanation': await _capabilities.tagExplanation(
          actorId: agent.user.id,
          targetId: person,
          slug: tag,
        ),
      'events': [
        for (final event in evidence.events)
          {
            ...tagEvidenceEventJson(event),
            if (!event.beaconVisible) 'beaconLabel': 'a Request you cannot see',
          },
      ],
      'nextCursor': switch (evidence.nextCursor) {
        final next? => _tagEvidenceCursor.encode(next, scope: scope),
        null => null,
      },
    };
  }

  Future<_Json?> _note(UserEntity owner, PersonSubject subject) async {
    final sections = await _notes.read(owner.id, subject);
    if (sections.isEmpty) return null;
    return _authored(
      sections.map((section) => section.body).join('\n\n'),
      owner.id,
      owner.displayName,
    );
  }

  Future<_Json> _tagList(UserEntity owner) async {
    final members = {
      for (final entry in await _tags.memberships(ownerId: owner.id))
        entry.tagId: entry.members,
    };
    return {
      'tags': [
        for (final tag in await _tags.list(ownerId: owner.id))
          {
            'id': tag.id,
            'name': _authored(tag.name, owner.id, owner.displayName),
            'color': tag.color,
            'glyph': _authored(tag.glyph, owner.id, owner.displayName),
            'ord': tag.ord,
            'memberIds': [
              for (final m in members[tag.id] ?? const <PersonTagMember>[])
                m.personId,
            ],
            'members': [
              for (final m in members[tag.id] ?? const <PersonTagMember>[])
                m.toJson(),
            ],
            'memberCount': members[tag.id]?.length ?? 0,
          },
      ],
    };
  }

  _PageRequest _pageRequest(
    AuthenticatedAgent agent,
    _Json arguments,
    String cursorDomain, {
    String prefix = '',
    int maximum = _maxLimit,
  }) {
    final limit = arguments['${prefix}limit'] ?? min(50, maximum);
    if (limit is! int || limit < 1 || limit > maximum) {
      throw const FormatException('Invalid limit');
    }
    final cursor = _stringArgument(arguments, '${prefix}cursor');
    final grantId = agent.principal.grantId;
    return (
      limit: limit,
      after: cursor == null ? null : _cursorId(cursorDomain, grantId, cursor),
      grantId: grantId,
      cursorDomain: cursorDomain,
    );
  }

  /// Keep domain order (e.g. delivery time), rather than sorting by ID.
  ({List<T> items, String? nextCursor}) _anchoredPage<T>(
    _PageRequest page,
    List<T> rows,
    String Function(T) idOf, {
    Exception stale = const FormatException('Stale cursor'),
  }) {
    final start = page.after == null
        ? 0
        : rows.indexWhere((row) => idOf(row) == page.after) + 1;
    if (page.after != null && start == 0) throw stale;
    final items = rows.skip(start).take(page.limit).toList();
    return (
      items: items,
      nextCursor: start + items.length < rows.length
          ? _cursor(page.cursorDomain, page.grantId, idOf(items.last))
          : null,
    );
  }

  ({List<T> items, String? nextCursor}) _page<T>(
    _PageRequest request,
    Iterable<T> entries,
    String Function(T) idOf,
  ) {
    final (:limit, :after, :grantId, :cursorDomain) = request;
    final sorted = [
      for (final entry in entries)
        if (after == null || idOf(entry).compareTo(after) > 0) entry,
    ]..sort((a, b) => idOf(a).compareTo(idOf(b)));
    final items = sorted.take(limit).toList();
    return (
      items: items,
      nextCursor: sorted.length > limit
          ? _cursor(cursorDomain, grantId, idOf(items.last))
          : null,
    );
  }

  String _cursor(String cursorDomain, String grantId, String id) {
    final payload = base64Url.encode(utf8.encode(id));
    final signature = _cursorMac.convert(
      utf8.encode(jsonEncode([cursorDomain, grantId, payload])),
    );
    return '$payload.$signature';
  }

  String _cursorId(String cursorDomain, String grantId, String value) {
    if (value.length > 512) throw const FormatException('Invalid cursor');
    final parts = value.split('.');
    if (parts.length != 2) throw const FormatException('Invalid cursor');
    final id = utf8.decode(base64Url.decode(parts.first));
    if (id.isEmpty || _cursor(cursorDomain, grantId, id) != value) {
      throw const FormatException('Invalid cursor');
    }
    return id;
  }
}

_Json _fieldNode(
  ConstellationAnchorTarget target,
  _Json label,
  List<String> tagIds,
  ConstellationAnchorPosition? position,
) => {
  'id': target.id,
  'kind': switch (target.kind) {
    ConstellationAnchorTargetKind.person => 'user',
    ConstellationAnchorTargetKind.phantom => 'phantom',
    ConstellationAnchorTargetKind.beacon => 'request',
  },
  'label': label,
  'tagIds': tagIds,
  'xUnits': position?.xUnits,
  'yUnits': position?.yUnits,
  'pinned': position != null,
};

/// Sections of tentura_request_state a caller selects with `expand`.
enum _RequestStateSection {
  requirements(paged: true),
  media(paged: true),
  timing(paged: false),
  obligations(paged: true),
  permissions(paged: false),
  links(paged: true),
  activity(paged: true);

  const _RequestStateSection({required this.paged});

  /// Has its own `<name>_cursor` and `<name>_limit`.
  final bool paged;
}

const _emptyPage = <String, Object?>{'items': <Object?>[], 'nextCursor': null};

String _personId(_Json arguments) {
  final id = _stringArgument(arguments, 'person_id');
  if (id == null || id.isEmpty) {
    throw const FormatException('Invalid person ID');
  }
  return id;
}

List<_Json> _helpTags(List<TagProjection> helpTags) => [
  for (final tag in helpTags)
    {
      'tag': tag.tagSlug,
      'tier': tag.tier.name,
      'explanation': tag.tier.explanationKey,
    },
];

List<_Json> _sharedRequests(List<SharedContext> shared) => [
  for (final request in shared)
    {
      'id': request.beaconId,
      // Shared contexts carry no author. The dossier's subject does
      // not necessarily own the Request.
      'title': _authored(request.title, null, null),
    },
];

String _requestId(_Json arguments) {
  final id = _stringArgument(arguments, 'request_id')?.trim();
  if (id == null || id.isEmpty) {
    throw const FormatException('Expected request_id');
  }
  return id;
}

bool _expansion(_Json arguments, String name) => switch (arguments[name]) {
  null => false,
  final bool value => value,
  _ => throw FormatException('Invalid $name'),
};

String? _stringArgument(_Json arguments, String name) =>
    switch (arguments[name]) {
      null => null,
      final String value => value,
      _ => throw FormatException('Invalid $name'),
    };

T? _enumArgument<T>(_Json arguments, String name, Map<String, T> values) =>
    switch (_stringArgument(arguments, name)) {
      null => null,
      final String value =>
        values[value] ?? (throw FormatException('Invalid $name')),
    };

_Json _authored(String text, String? authorId, String? author) => {
  'text': text,
  'authorId': authorId,
  'author': author,
};

String _familiarity(CandidateFamiliarity value) => switch (value) {
  CandidateFamiliarity.known => 'known',
  CandidateFamiliarity.likelyKnown => 'likely_known',
  CandidateFamiliarity.unknown => 'unknown',
};

_Json _requestOffer(
  HelpOfferWithCoordinationRow offer, {
  CandidateFamiliarity? familiarity,
}) => {
  'user': {'id': offer.user.id, 'displayName': offer.user.displayName},
  'message': _authored(offer.message, offer.user.id, offer.user.displayName),
  if (familiarity != null)
    'assessment': {'familiarity': _familiarity(familiarity)},
};

_Json _requestMessage(_Json message) => switch (message) {
  {
    'id': final String id,
    'authorId': final String authorId,
    'authorTitle': final String authorName,
    'body': final String body,
  } =>
    {
      'id': id,
      'authorId': authorId,
      'body': _authored(body, authorId.isEmpty ? null : authorId, authorName),
    },
  _ => throw StateError('Invalid room message projection'),
};

const _untrustedText = {'type': 'object'};
const _readAttachmentFields = {
  'id': {'type': 'string'},
  'kind': {'type': 'integer'},
  'mime': {'type': 'string'},
  'sizeBytes': {'type': 'integer'},
  'fileName': _untrustedText,
};
const _readAttachments = {
  'type': 'array',
  'items': {'type': 'object', 'properties': _readAttachmentFields},
};
const _discussionItemSchema = {
  'id': {'type': 'string'},
  'authorId': {
    'type': ['string', 'null'],
  },
  'body': _untrustedText,
  'createdAt': {'type': 'string'},
  'authorTitle': _untrustedText,
  'poll': {'type': 'object'},
  'baton': {'type': 'object'},
  'replyTo': {
    'type': ['object', 'null'],
    'properties': {
      'messageId': {'type': 'string'},
      'authorId': {
        'type': ['string', 'null'],
      },
      'excerpt': _untrustedText,
    },
  },
  'mentions': {
    'type': 'array',
    'items': {'type': 'string'},
  },
  'mentionSpans': {'type': 'array'},
  'quotedFact': {
    'type': ['object', 'null'],
    'properties': {
      'factCardId': {'type': 'string'},
      'seq': {'type': 'integer'},
      'text': _untrustedText,
    },
  },
  'linkedFactCardId': {
    'type': ['string', 'null'],
  },
  'linkedPollingId': {
    'type': ['string', 'null'],
  },
  'promotedRequestId': {
    'type': ['string', 'null'],
  },
  'linkedItem': {
    'type': ['object', 'null'],
    'properties': {
      'id': {'type': 'string'},
      'kind': {'type': 'integer'},
      'status': {'type': 'integer'},
      'title': _untrustedText,
    },
  },
  'attachments': _readAttachments,
  'editedAt': {
    'type': ['string', 'null'],
  },
  'reactions': {'type': 'object'},
  'myReaction': {
    'type': ['string', 'null'],
  },
  'event': {
    'type': ['object', 'null'],
    'properties': {
      'semanticMarker': {
        'type': ['integer', 'null'],
      },
      'systemMessageKind': {
        'type': ['integer', 'null'],
      },
      'payload': {
        'type': ['object', 'null'],
      },
    },
  },
};

/// One conversation item as the app's room projection shows it to the same
/// viewer. User text stays attributed untrusted text; attachments carry
/// metadata only (downloads are a separate tool).
_Json _discussionItem(_Json row) => {
  ..._requestMessage(row),
  'authorId': switch (row['authorId']) {
    final String id when id.isNotEmpty => id,
    _ => null,
  },
  'createdAt': row['createdAt'],
  'authorTitle': row['authorTitle'],
  if (row['pollDataJson'] case final String poll) 'poll': jsonDecode(poll),
  if (row['batonDataJson'] case final String baton) 'baton': jsonDecode(baton),
  'replyTo': switch (row) {
    {
      'replyToMessageId': final String id,
      'replyToAuthorId': final String? authorId,
      'replyToAuthorTitle': final String? author,
      'replyToBodyExcerpt': final String? excerpt,
    } =>
      {
        'messageId': id,
        'authorId': authorId,
        'excerpt': _authored(excerpt ?? '', authorId, author),
      },
    _ => null,
  },
  'mentions': row['mentions'],
  'mentionSpans': _decodedJson(row['mentionSpansJson'], const <Object?>[]),
  'quotedFact': switch (row['quotedFact']) {
    {
      'factCardId': final String id,
      'seq': final int seq,
      'text': final String text,
      'pinnedById': final String? pinnedBy,
      'pinnedByTitle': final String? pinnedByName,
    } =>
      {
        'factCardId': id,
        'seq': seq,
        'text': _authored(text, pinnedBy, pinnedByName),
      },
    _ => null,
  },
  'linkedFactCardId': row['linkedFactCardId'],
  'linkedPollingId': row['linkedPollingId'],
  'promotedRequestId': row['promotedChildBeaconId'],
  'linkedItem': switch (row) {
    {
      'linkedItemId': final String id,
      'linkedItemKind': final int kind,
      'linkedItemStatus': final int status,
      'linkedItemTitle': final String title,
      'linkedItemCreatorId': final String? creator,
    } =>
      {
        'id': id,
        'kind': kind,
        'status': status,
        'title': _authored(title, creator, null),
      },
    _ => null,
  },
  'attachments': _decodedJson(row['attachmentsJson'], const <Object?>[]),
  'editedAt': row['editedAt'],
  'reactions': _decodedJson(row['reactionsJson'], const <String, Object?>{}),
  'myReaction': row['myReaction'],
  'event': switch (row) {
    {'semanticMarker': null, 'systemMessageKind': null} => null,
    _ => {
      'semanticMarker': row['semanticMarker'],
      'systemMessageKind': row['systemMessageKind'],
      'payload': _decodedJson(row['systemPayloadJson'], null),
    },
  },
};

Object? _decodedJson(Object? json, Object? empty) =>
    json is String ? jsonDecode(json) : empty;

_Json _tie(PhantomTie tie) => {
  'id': tie.id,
  'fromId': tie.fromId,
  'toId': tie.toId,
  'kind': tie.kind.value,
};

McpPrincipalTool _readTool(
  String title,
  FutureOr<_Json> Function(AuthenticatedAgent, _Json) invoke, {
  required List<String> outputFields,
  List<_Json>? outputShapes,
  List<String> requiredScopes = const ['tentura.read'],
  _Json properties = const {},
  List<String> requiredFields = const [],
  bool closed = false,
  _Json? outputProperties,
}) => (
  title: title,
  requiredScopes: requiredScopes,
  readOnlyHint: true,
  openWorldHint: false,
  destructiveHint: false,
  inputSchema: {
    'type': 'object',
    'properties': properties,
    if (requiredFields.isNotEmpty) 'required': requiredFields,
    if (closed) 'additionalProperties': false,
  },
  outputSchema: {
    'type': 'object',
    'properties': ?outputProperties,
    'required': outputFields,
    'oneOf': ?outputShapes,
  },
  invoke: invoke,
);
