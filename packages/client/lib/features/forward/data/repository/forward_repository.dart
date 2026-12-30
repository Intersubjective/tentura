import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';

import 'package:tentura/data/model/user_model.dart';
import 'package:tentura/data/model/user_public_model.dart';
import 'package:tentura/data/service/remote_api_client/fetch_cancellation_link.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/help_offer_status.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_search_result.dart';

import '../../domain/entity/forward_delivery_result.dart';
import '../../domain/entity/forward_reach.dart';
import '../mapper/forward_reach_mapper.dart';
import '../../domain/entity/help_offer_event.dart';
import '../../domain/entity/forward_edge.dart';
import '../../domain/entity/forward_graph.dart';
import '../../domain/entity/forward_recipient_offer_status.dart';
import '../../domain/entity/help_path_node.dart';
import '../../domain/entity/forward_inbound_source.dart';
import '../gql/_g/beacon_involvement_data.req.gql.dart';
import '../gql/_g/beacon_involvement_fields.data.gql.dart';
import '../gql/_g/beacon_involvements_data.req.gql.dart';
import '../gql/_g/beacon_forward_graph.data.gql.dart';
import '../gql/_g/beacon_forward_graph.req.gql.dart';
import '../gql/_g/beacon_help_offerer_forward_path.data.gql.dart';
import '../gql/_g/beacon_help_offerer_forward_path.req.gql.dart';
import '../gql/_g/forward_beacon.req.gql.dart';
import '../gql/_g/confirm_offered_request_forward.req.gql.dart';
import '../gql/_g/phantom_forward_cancel.req.gql.dart';
import '../gql/_g/forward_delivery_result_fields.data.gql.dart';
import '../gql/_g/forward_inbound_sources.req.gql.dart';
import 'package:tentura/data/gql/_g/schema.schema.gql.dart'
    show
        Gv2_ForwardRecipientBandProvenanceInput,
        Gv2_ForwardRecipientOfferStatus;
import '../gql/_g/forward_cancel.req.gql.dart';
import '../gql/_g/forward_preapproval_revoke.req.gql.dart';
import '../gql/_g/forward_mark_read.req.gql.dart';
import '../gql/_g/forward_update.req.gql.dart';
import '../gql/_g/forward_candidates_fetch.req.gql.dart';
import '../gql/_g/forward_suggestions.req.gql.dart';
import '../gql/_g/forward_edges_fetch.req.gql.dart';
import '../../domain/entity/placeholder_forward.dart';
import '../gql/_g/forward_reasons_fetch.req.gql.dart';
import '../gql/_g/beacon_offer_help.req.gql.dart';
import '../gql/_g/beacon_withdraw.req.gql.dart';
import '../gql/_g/help_offers_fetch.req.gql.dart';
import '../../domain/entity/lineage_suggestion_group.dart';
import '../gql/_g/beacon_lineage_suggestions.data.gql.dart';
import '../gql/_g/beacon_lineage_suggestions.req.gql.dart';

typedef BeaconInvolvementData = ({
  Beacon beacon,
  Set<String> forwardedToIds,
  Set<String> helpOfferedIds,
  Set<String> withdrawnIds,
  Set<String> declinedOfferIds,
  Set<String> rejectedIds,
  Set<String> watchingIds,
  Set<String> onwardForwarderIds,
  Map<String, String> myForwardedRecipientNotes,
  Map<String, String> myForwardedRecipientEdgeIds,
  Map<String, DateTime?> myForwardedRecipientReadAts,
  Map<String, bool> myForwardedRecipientHasOnwardChild,
  Map<String, bool> myForwardedRecipientRejected,
});

typedef ForwardTrailDetails = ({
  List<PlaceholderForward> placeholders,
});

@Singleton(env: [Environment.dev, Environment.prod])
class ForwardRepository {
  ForwardRepository(
    this._remoteApiService,
    this._beaconRepository,
    RealtimeSyncPort realtimeSync,
  ) : relationshipChanges = realtimeSync.entityChanges
          .where(
            (change) =>
                change.kind == RealtimeEntityKind.relationship ||
                change.kind == RealtimeEntityKind.profile,
          )
          .map((_) {}) {
    _helpOfferInvalidationSub = realtimeSync.entityChanges
        .where((change) => change.kind == RealtimeEntityKind.helpOffer)
        .listen(
          (change) => _helpOfferController.add(
            HelpOfferInvalidated(change.aggregateId),
          ),
        );
    _forwardInvalidationSub = realtimeSync.entityChanges
        .where((change) => change.kind == RealtimeEntityKind.forward)
        .listen((change) => notifyForwardChanged(change.aggregateId));
  }

  /// Emits when who the viewer can see, or what about them, may have changed.
  /// A `profile` hint also says that a published statement was taken down.
  final Stream<void> relationshipChanges;

  final RemoteRequestClient _remoteApiService;
  final BeaconRepository _beaconRepository;

  late final StreamSubscription<RealtimeEntityChange> _helpOfferInvalidationSub;
  late final StreamSubscription<RealtimeEntityChange> _forwardInvalidationSub;

  final _helpOfferController = StreamController<HelpOfferEvent>.broadcast();

  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferController.stream;

  void notifyHelpOfferChanged(HelpOfferEvent event) {
    if (_helpOfferController.isClosed) return;
    _helpOfferController.add(event);
  }

  final _forwardChangesController = StreamController<String>.broadcast();
  final _forwardCommandCompletedController =
      StreamController<String>.broadcast();

  /// Local command success and remote/echoed changes for silent convergence.
  Stream<String> get forwardChanges => _forwardChangesController.stream;

  void notifyForwardChanged(String beaconId) {
    if (_forwardChangesController.isClosed) return;
    _forwardChangesController.add(beaconId);
  }

  /// Only this process's successful [forwardBeacon] commands.
  Stream<String> get forwardCommandCompleted =>
      _forwardCommandCompletedController.stream;

  @disposeMethod
  Future<void> dispose() async {
    await _helpOfferInvalidationSub.cancel();
    await _forwardInvalidationSub.cancel();
    await _helpOfferController.close();
    await _forwardChangesController.close();
    await _forwardCommandCompletedController.close();
  }

  Future<ForwardDeliveryResult> forwardBeacon({
    required String beaconId,
    required List<String> recipientIds,
    bool preapprove = false,
    String? note,
    Map<String, String>? perRecipientNotes,
    String? context,
    String? parentEdgeId,
    List<String>? attributionParentEdgeIds,
    Map<String, ({String? tier, bool isExploration})>? recipientBandProvenance,
  }) => _remoteApiService
      .request(
        GForwardBeaconReq(
          (r) {
            r
              ..vars.beaconId = beaconId
              ..vars.recipientIds.addAll(recipientIds)
              ..vars.preapprove = preapprove ? true : null
              ..vars.note = note
              ..vars.context = context
              ..vars.parentEdgeId = parentEdgeId;
            if (attributionParentEdgeIds != null &&
                attributionParentEdgeIds.isNotEmpty) {
              r.vars.attributionParentEdgeIds.addAll(attributionParentEdgeIds);
            }
            r.vars.perRecipientNotes =
                perRecipientNotes == null || perRecipientNotes.isEmpty
                ? null
                : jsonEncode(perRecipientNotes);
            if (recipientBandProvenance != null &&
                recipientBandProvenance.isNotEmpty) {
              r.vars.recipientBandProvenance.addAll(
                recipientBandProvenance.entries.map(
                  (e) => Gv2_ForwardRecipientBandProvenanceInput.create(
                    recipientId: e.key,
                    tier: e.value.tier,
                    isExploration: e.value.isExploration,
                  ),
                ),
              );
            }
          },
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => _completeForward(
          beaconId,
          r.dataOrThrow(label: _label).beaconForward,
        ),
      );

  Future<ForwardDeliveryResult> forwardOfferedRequest(
    LinkedPersonForwardOffer offer,
  ) => _remoteApiService
      .request(
        GConfirmOfferedRequestForwardReq((r) {
          r.vars
            ..beaconId = offer.requestId
            ..recipientIds.addAll([?offer.recipientId])
            ..offerId = offer.offerId
            ..mergeId = offer.mergeId;
        }),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => _completeForward(
          offer.requestId,
          r.dataOrThrow(label: _label).beaconForward,
        ),
      );

  Future<bool> cancelOfferedRequest(LinkedPersonForwardOffer offer) =>
      _remoteApiService
          .request(
            GPhantomForwardCancelReq((r) {
              r.vars
                ..id = offer.offerId
                ..mergeId = offer.mergeId;
            }),
          )
          .firstLinkResponse(label: _label)
          .then((r) => r.dataOrThrow(label: _label).phantomForwardCancel);

  ForwardDeliveryResult _completeForward(
    String beaconId,
    GForwardDeliveryResultFields payload,
  ) {
    final result = ForwardDeliveryResult(
      batchId: payload.batchId,
      deliveredRecipientIds: payload.deliveredRecipientIds.toList(),
      availabilitySkippedRecipientIds: payload.availabilitySkippedRecipientIds
          .toList(),
      alreadyForwardedRecipientIds: payload.alreadyForwardedRecipientIds
          .toList(),
      blockedSkippedRecipientIds: payload.blockedSkippedRecipientIds.toList(),
    );
    notifyForwardChanged(beaconId);
    if (!_forwardCommandCompletedController.isClosed) {
      _forwardCommandCompletedController.add(beaconId);
    }
    return result;
  }

  Future<List<ForwardInboundSource>> fetchInboundForwardSources({
    required String beaconId,
  }) => _remoteApiService
      .request(
        GForwardInboundSourcesReq((r) => r..vars.beaconId = beaconId),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconEligibleInboundForwards)
      .then(
        (rows) => (rows?.toList() ?? const [])
            .map(
              (row) => ForwardInboundSource(
                edgeId: row.edgeId,
                senderId: row.senderId,
                senderName: row.senderName,
                createdAt: DateTime.parse(row.createdAt),
                isSuggestedSource: row.isSuggestedSource,
              ),
            )
            .toList(),
      );

  Map<String, ForwardReach?> _forwardReachByUserId = const {};

  /// Reach payload from the latest [fetchForwardCandidates] call on this repo.
  ForwardReach? forwardReachFor(String userId) => _forwardReachByUserId[userId];

  /// Who can help with the Request, best first, and the words that say so (V2
  /// `forwardSuggestions`). An empty [query] ranks by the Request's own text.
  Future<List<ConstellationFieldSearchPersonHit>> fetchSuggestions({
    required String beaconId,
    required String context,
    required String query,
  }) => _remoteApiService
      .request(
        GForwardSuggestionsReq(
          (r) => r.vars
            ..beaconId = beaconId
            ..context = context
            ..query = query.isEmpty ? null : query,
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => [
          for (final person
              in r.dataOrThrow(label: _label).forwardSuggestions.people)
            ConstellationFieldSearchPersonHit(
              id: person.id,
              quote: switch (person.quote) {
                null => null,
                final quote => ConstellationFieldSearchQuote(
                  authorId: quote.authorId,
                  text: quote.text,
                ),
              },
            ),
        ],
      );

  /// Users mutually visible to the viewer (V2 `forwardCandidates`).
  Future<Iterable<Profile>> fetchForwardCandidates({String context = ''}) =>
      _remoteApiService
          .request(
            GForwardCandidatesFetchReq((r) => r..vars.context = context),
          )
          .firstLinkResponse(label: _label)
          .then((r) => r.dataOrThrow(label: _label).forwardCandidates)
          .then((rows) {
            final reachById = <String, ForwardReach?>{};
            final profiles = <Profile>[];
            for (final user in rows) {
              final model = user as UserPublicModel;
              final count = user.unanswered_request_count;
              final profile = model.toEntity(
                unansweredRequestCount: count != null && count >= 3
                    ? count
                    : null,
              );
              profiles.add(profile);
              reachById[profile.id] = mapForwardReachFromUserPublic(model);
            }
            _forwardReachByUserId = reachById;
            return profiles;
          });

  Future<Beacon> fetchBeaconById(String beaconId) =>
      _beaconRepository.fetchBeaconById(beaconId);

  /// Loads beacon header + forward-screen involvement in parallel.
  ///
  /// **Do not** merge Hasura `beacon_by_pk { rejected_user_ids, ... }` into one
  /// request: when `public.beacon_get_rejected_user_ids` returns zero rows,
  /// Hasura drops the entire `beacon_by_pk` row (see `packages/server/WORKAROUNDS.md`).
  /// Involvement ids come from the V2 `beaconInvolvement` query instead.
  Future<BeaconInvolvementData> fetchBeaconInvolvement({
    required String beaconId,
  }) async {
    final beaconFuture = fetchBeaconById(beaconId);
    final invFuture = _remoteApiService
        .request(
          GBeaconInvolvementDataReq((r) => r..vars.id = beaconId),
        )
        .firstLinkResponse(label: _label)
        .then(
          (r) => r.dataOrThrow(label: _label).beaconInvolvement,
        );
    await Future.wait([beaconFuture, invFuture]);

    final beacon = await beaconFuture;
    final inv = await invFuture;

    return mapBeaconInvolvement(beacon: beacon, inv: inv);
  }

  /// Involvement sets for a beacon we already have (skips the beacon refetch).
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(Beacon beacon) =>
      _remoteApiService
          .request(
            GBeaconInvolvementDataReq((r) => r..vars.id = beacon.id),
          )
          .firstLinkResponse(label: _label)
          .then(
            (r) => mapBeaconInvolvement(
              beacon: beacon,
              inv: r.dataOrThrow(label: _label).beaconInvolvement,
            ),
          );

  /// Omitted ids remain absent: callers must not infer unseen involvement.
  Future<Map<String, BeaconInvolvementData>> fetchInvolvementForBeacons(
    Iterable<Beacon> beacons,
  ) async {
    final byId = {for (final beacon in beacons) beacon.id: beacon};
    if (byId.isEmpty) return {};
    final response = await _remoteApiService
        .request(
          GBeaconInvolvementsDataReq((r) => r.vars.ids.replace(byId.keys)),
        )
        .firstLinkResponse(label: _label);
    final result = <String, BeaconInvolvementData>{};
    for (final inv in response.dataOrThrow(label: _label).beaconInvolvements) {
      final beacon = byId[inv.beaconId];
      if (beacon == null || result.containsKey(beacon.id)) {
        throw const FormatException('Unexpected or duplicate involvement id');
      }
      result[beacon.id] = mapBeaconInvolvement(beacon: beacon, inv: inv);
    }
    return result;
  }

  /// Maps V2 `beaconInvolvement` GraphQL payload into [BeaconInvolvementData].
  @visibleForTesting
  static BeaconInvolvementData mapBeaconInvolvement({
    required Beacon beacon,
    required GBeaconInvolvementFields inv,
  }) {
    final myForwardedRecipientNotes = <String, String>{};
    final myForwardedRecipientEdgeIds = <String, String>{};
    final myForwardedRecipientReadAts = <String, DateTime?>{};
    final myForwardedRecipientHasOnwardChild = <String, bool>{};
    final myForwardedRecipientRejected = <String, bool>{};
    if (inv.myForwardedRecipients != null) {
      for (final r in inv.myForwardedRecipients!) {
        myForwardedRecipientNotes[r.recipientId] = r.note;
        myForwardedRecipientEdgeIds[r.recipientId] = r.edgeId;
        myForwardedRecipientReadAts[r.recipientId] = r.readAt != null
            ? DateTime.parse(r.readAt!)
            : null;
        myForwardedRecipientHasOnwardChild[r.recipientId] = r.hasOnwardChild;
        myForwardedRecipientRejected[r.recipientId] = r.recipientRejected;
      }
    }

    return (
      beacon: beacon,
      forwardedToIds: inv.forwardedToIds?.toSet() ?? {},
      helpOfferedIds: inv.helpOfferedIds?.toSet() ?? {},
      withdrawnIds: inv.withdrawnIds?.toSet() ?? {},
      declinedOfferIds: inv.declinedOfferIds?.toSet() ?? {},
      rejectedIds: inv.rejectedIds?.toSet() ?? {},
      watchingIds: inv.watchingIds?.toSet() ?? {},
      onwardForwarderIds: inv.onwardForwarderIds?.toSet() ?? {},
      myForwardedRecipientNotes: myForwardedRecipientNotes,
      myForwardedRecipientEdgeIds: myForwardedRecipientEdgeIds,
      myForwardedRecipientReadAts: myForwardedRecipientReadAts,
      myForwardedRecipientHasOnwardChild: myForwardedRecipientHasOnwardChild,
      myForwardedRecipientRejected: myForwardedRecipientRejected,
    );
  }

  /// Whether the current user has at least one forward edge from this beacon.
  Future<bool> currentUserHasForwardedBeacon(String beaconId) =>
      _remoteApiService
          .request(
            GBeaconInvolvementDataReq((r) => r..vars.id = beaconId),
          )
          .firstLinkResponse(label: _label)
          .then((r) {
            final inv = r.dataOrThrow(label: _label).beaconInvolvement;
            final list = inv.myForwardedRecipients;
            return list != null && list.isNotEmpty;
          });

  Future<List<ForwardEdge>> fetchMyForwardEdges({
    required String beaconId,
    required String myUserId,
  }) => fetchEdges(
    beaconId: beaconId,
  ).then((edges) => edges.where((e) => e.sender.id == myUserId).toList());

  /// Reads the placeholder rows visible on the Request.
  Future<ForwardTrailDetails> fetchTrailDetails({
    required String beaconId,
    required bool includePlaceholders,
  }) => _fetchTrailDetails(
    beaconId: beaconId,
    includePlaceholders: includePlaceholders,
    fresh: false,
  );

  /// Rechecks pending forwards without joining a read started before a write.
  Future<ForwardTrailDetails> fetchFreshPlaceholderTrail(String beaconId) =>
      _fetchTrailDetails(
        beaconId: beaconId,
        includePlaceholders: true,
        fresh: true,
      );

  Future<ForwardTrailDetails> _fetchTrailDetails({
    required String beaconId,
    required bool includePlaceholders,
    required bool fresh,
  }) async {
    final response = await _remoteApiService
        .request(
          GForwardReasonsFetchReq((r) {
            if (fresh) r.context = SeparateRead.context();
            r.vars
              ..beaconId = beaconId
              ..includePlaceholders = includePlaceholders;
          }),
        )
        .firstLinkResponse(label: _label);
    final data = response.dataOrThrow(label: _label);
    return (
      placeholders: [
        for (final row in [...?data.beaconPendingForwards])
          ?switch ((row.state, row.mergeId)) {
            ('pending', _) => PlaceholderForward.pending(
              senderId: row.senderId,
              phantomId: row.phantomId,
              displayName: row.displayName,
            ),
            ('lapsed', _) => PlaceholderForward.lapsed(
              senderId: row.senderId,
              phantomId: row.phantomId,
              displayName: row.displayName,
              isAccount: row.isAccount ?? false,
            ),
            ('offered', final mergeId) => PlaceholderForward.offered(
              senderId: row.senderId,
              phantomId: row.phantomId,
              displayName: row.displayName,
              confirmation:
                  mergeId != null && mergeId.isNotEmpty && row.id.isNotEmpty
                  ? (id: row.id, mergeId: mergeId)
                  : null,
            ),
            _ => null,
          },
      ],
    );
  }

  /// Fetches the forwards-graph payload for a beacon (V2 `beaconForwardGraph`).
  ///
  /// Returns the edges visible to the viewer plus the parent_edge_id ancestor
  /// closure and the chains that delivered the beacon to each active
  /// help offerer. The viewer must be the author OR have at least one forward
  /// edge for the beacon OR have an active help offer.
  Future<ForwardGraph> fetchForwardGraph({required String beaconId}) =>
      _remoteApiService
          .request(
            GBeaconForwardGraphReq((r) => r..vars.id = beaconId),
          )
          .firstLinkResponse(label: _label)
          .then((r) => r.dataOrThrow(label: _label).beaconForwardGraph)
          .then(
            (g) => ForwardGraph(
              beaconId: g.beaconId,
              authorId: g.authorId,
              viewerId: g.viewerId,
              helpOffererIds: g.helpOffererIds.toSet(),
              edges: g.edges
                  .map(_forwardGraphEdgeFromBeaconForward)
                  .toList(growable: false),
            ),
          );

  /// Fetches the per-help-offerer forward-path payload (V2 `beaconHelpOffererForwardPath`).
  ///
  /// Returns the union of (a) the help offerer's ancestor closure and (b) the
  /// viewer's own forward edges and their ancestor closure, so the screen
  /// can render author + viewer + help offerer simultaneously when the viewer
  /// is an "involved other". `viewerId` is always set on the returned
  /// [ForwardGraph]; the cubit derives the viewer role from it.
  Future<ForwardGraph> fetchHelpOffererForwardPath({
    required String beaconId,
    required String helpOffererId,
  }) => _remoteApiService
      .request(
        GBeaconHelpOffererForwardPathReq(
          (r) => r
            ..vars.id = beaconId
            ..vars.helpOffererId = helpOffererId,
        ),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconHelpOffererForwardPath)
      .then(
        (g) {
          return ForwardGraph(
            beaconId: g.beaconId,
            authorId: g.authorId,
            viewerId: g.viewerId,
            helpOffererIds: g.helpOffererIds.toSet(),
            edges: g.edges
                .map(_forwardGraphEdgeFromHelpOffererForward)
                .toList(growable: false),
            path: _mapHelpPathNodes(g.path),
          );
        },
      );

  Future<List<ForwardEdge>> fetchEdges({required String beaconId}) =>
      _remoteApiService
          .request(
            GForwardEdgesFetchReq((r) => r..vars.beaconId = beaconId),
          )
          .firstLinkResponse(label: _label)
          .then((r) {
            final data = r.dataOrThrow(label: _label);
            final edges = [
              for (final e in data.beacon_forward_edge)
                ForwardEdge(
                  id: e.id,
                  beaconId: e.beacon_id,
                  context: e.context ?? '',
                  note: e.note,
                  parentEdgeId: e.parent_edge_id,
                  batchId: e.batch_id,
                  createdAt: e.created_at,
                  sender: (e.sender as UserModel).toEntity(),
                  recipient: (e.recipient as UserModel).toEntity(),
                  recipientRejected: e.recipient_rejected,
                  recipientRejectionMessage: e.recipient_rejection_message,
                  recipientReadAt: e.recipient_read_at,
                  cancelledAt: e.cancelled_at,
                ),
              for (final e in data.blocked_sent_edges)
                if ((e.blocked_recipient_name, e.cancelled_at) case (
                  final String name,
                  final DateTime cancelledAt,
                ))
                  ForwardEdge(
                    id: e.id,
                    beaconId: e.beacon_id,
                    context: e.context ?? '',
                    note: e.note,
                    parentEdgeId: e.parent_edge_id,
                    batchId: e.batch_id,
                    createdAt: e.created_at,
                    sender: (e.sender as UserModel).toEntity(),
                    recipient: Profile(id: e.recipient_id, displayName: name),
                    cancelledAt: cancelledAt,
                  ),
            ];
            return edges..sort((a, b) => b.createdAt.compareTo(a.createdAt));
          });

  Future<
    List<
      ({
        Profile user,
        String message,
        String? withdrawReason,
        DateTime createdAt,
        DateTime updatedAt,
        bool isWithdrawn,
      })
    >
  >
  fetchHelpOffers({required String beaconId}) => _remoteApiService
      .request(
        GHelpOffersFetchReq((r) => r..vars.beaconId = beaconId),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => r
            .dataOrThrow(label: _label)
            .beacon_help_offer
            .map(
              (e) => (
                user: (e.user as UserModel).toEntity(),
                message: e.message,
                withdrawReason: e.withdraw_reason,
                createdAt: e.created_at,
                updatedAt: e.updated_at,
                isWithdrawn:
                    HelpOfferStatus.tryFromInt(e.status) ==
                    HelpOfferStatus.inactive,
              ),
            )
            .toList(),
      );

  /// Tells the sender the viewer opened the Request they were sent.
  Future<bool> markForwardRead(String beaconId) => _remoteApiService
      .request(GBeaconForwardMarkReadReq((r) => r..vars.id = beaconId))
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconForwardMarkRead);

  Future<bool> revokePreapproval(String edgeId) => _remoteApiService
      .request(GForwardPreapprovalRevokeReq((r) => r..vars.id = edgeId))
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconForwardPreapprovalRevoke);

  Future<bool> cancelForward(String edgeId) => _remoteApiService
      .request(GForwardCancelReq((r) => r..vars.id = edgeId))
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconForwardCancel);

  Future<bool> updateForward({
    required String edgeId,
    String? note,
  }) => _remoteApiService
      .request(
        GForwardUpdateReq(
          (r) => r
            ..vars.id = edgeId
            ..vars.note = note,
        ),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconForwardUpdate);

  Future<bool> offerHelp({
    required String beaconId,
    String? message,
    int? expectedOfferKind,
    bool notifyHelpOfferListeners = true,
  }) async {
    final ok = await _remoteApiService
        .request(
          GBeaconOfferHelpReq(
            (r) => r
              ..vars.beaconId = beaconId
              ..vars.message = message
              ..vars.expectedOfferKind = expectedOfferKind,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconOfferHelp);
    if (ok && notifyHelpOfferListeners) {
      notifyHelpOfferChanged(HelpOfferCreated(beaconId));
    }
    return ok;
  }

  Future<bool> withdraw({
    required String beaconId,
    required String withdrawReason,
    String? message,
  }) async {
    final ok = await _remoteApiService
        .request(
          GBeaconWithdrawReq(
            (r) => r
              ..vars.beaconId = beaconId
              ..vars.message = message
              ..vars.withdrawReason = withdrawReason,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).beaconWithdraw);
    if (ok) {
      notifyHelpOfferChanged(HelpOfferWithdrawn(beaconId));
    }
    return ok;
  }

  Future<LineageForwardSuggestions> fetchLineageForwardSuggestions({
    required String beaconId,
  }) => _remoteApiService
      .request(
        GBeaconLineageForwardSuggestionsReq((r) => r..vars.id = beaconId),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).beaconLineageForwardSuggestions)
      .then(_mapLineageSuggestions);

  LineageForwardSuggestions _mapLineageSuggestions(
    GBeaconLineageForwardSuggestionsData_beaconLineageForwardSuggestions
    payload,
  ) {
    final suggestions = <LineageForwardSuggestion>[];
    for (final row in payload.suggestions) {
      final group = LineageSuggestionGroupWire.fromWire(row.group);
      if (group == null) continue;
      suggestions.add(
        LineageForwardSuggestion(
          userId: row.userId,
          group: group,
          reasonCode: row.reasonCode,
          reasonArg: row.reasonArg,
          autoSelect: row.autoSelect,
        ),
      );
    }
    return LineageForwardSuggestions(
      sourceBeaconId: payload.sourceBeaconId,
      rootBeaconId: payload.rootBeaconId,
      suggestedNote: payload.suggestedNote,
      suggestions: suggestions,
    );
  }

  @visibleForTesting
  static List<HelpPathNode> mapHelpPathNodesForTest(
    Iterable<
      GBeaconHelpOffererForwardPathData_beaconHelpOffererForwardPath_path
    >
    nodes,
  ) => _mapHelpPathNodes(nodes);

  static List<HelpPathNode> _mapHelpPathNodes(
    Iterable<
      GBeaconHelpOffererForwardPathData_beaconHelpOffererForwardPath_path
    >
    nodes,
  ) => [
    for (final node in nodes)
      if (node.anonymousCount > 0)
        HelpPathNode.anonymous(node.anonymousCount)
      else
        HelpPathNode.named(
          userId: node.userId ?? '',
          displayName: node.displayName ?? '',
        ),
  ];

  static DateTime? _parseGraphqlInstant(String? iso) {
    if (iso == null || iso.isEmpty) {
      return null;
    }
    return DateTime.tryParse(iso);
  }

  static ForwardRecipientOfferStatus? _offerStatusFromGql(
    Gv2_ForwardRecipientOfferStatus? s,
  ) => switch (s) {
    null => null,
    Gv2_ForwardRecipientOfferStatus.accepted =>
      ForwardRecipientOfferStatus.accepted,
    Gv2_ForwardRecipientOfferStatus.declinedByAuthor =>
      ForwardRecipientOfferStatus.declinedByAuthor,
    Gv2_ForwardRecipientOfferStatus.none => ForwardRecipientOfferStatus.none,
    Gv2_ForwardRecipientOfferStatus.offered =>
      ForwardRecipientOfferStatus.offered,
    Gv2_ForwardRecipientOfferStatus.withdrawn =>
      ForwardRecipientOfferStatus.withdrawn,
    _ => null,
  };

  static ForwardGraphEdge _forwardGraphEdgeFromBeaconForward(
    GBeaconForwardGraphData_beaconForwardGraph_edges e,
  ) {
    final s = e.sender;
    final r = e.recipient;
    return ForwardGraphEdge(
      id: e.id,
      beaconId: e.beaconId,
      senderId: e.senderId,
      recipientId: e.recipientId,
      parentEdgeId: e.parentEdgeId,
      batchId: e.batchId,
      createdAt: _parseGraphqlInstant(e.createdAt),
      readAt: _parseGraphqlInstant(e.readAt),
      preapprovedAt: _parseGraphqlInstant(e.preapprovedAt),
      preapprovalConsumedAt: _parseGraphqlInstant(e.preapprovalConsumedAt),
      preapprovalRevokedAt: _parseGraphqlInstant(e.preapprovalRevokedAt),
      recipientPreapproved: e.recipientPreapproved ?? false,
      declinedInvite: e.declinedInvite,
      forwardedOn: e.forwardedOn,
      offerStatus: _offerStatusFromGql(e.offerStatus),
      senderAnonymousCount: s?.anonymousCount ?? 0,
      recipientAnonymousCount: r?.anonymousCount ?? 0,
      senderDisplayName: s?.displayName,
      recipientDisplayName: r?.displayName,
    );
  }

  static ForwardGraphEdge _forwardGraphEdgeFromHelpOffererForward(
    GBeaconHelpOffererForwardPathData_beaconHelpOffererForwardPath_edges e,
  ) {
    final s = e.sender;
    final r = e.recipient;
    return ForwardGraphEdge(
      id: e.id,
      beaconId: e.beaconId,
      senderId: e.senderId,
      recipientId: e.recipientId,
      parentEdgeId: e.parentEdgeId,
      batchId: e.batchId,
      createdAt: _parseGraphqlInstant(e.createdAt),
      readAt: _parseGraphqlInstant(e.readAt),
      declinedInvite: e.declinedInvite,
      forwardedOn: e.forwardedOn,
      offerStatus: _offerStatusFromGql(e.offerStatus),
      senderAnonymousCount: s?.anonymousCount ?? 0,
      recipientAnonymousCount: r?.anonymousCount ?? 0,
      senderDisplayName: s?.displayName,
      recipientDisplayName: r?.displayName,
    );
  }

  static const _label = 'Forward';
}
