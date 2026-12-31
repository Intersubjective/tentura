import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_fact_card_consts.dart';
import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/port/post_bud_port.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_search_result.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/attribute_search_quotes.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';

import '../../data/repository/forward_repository.dart';
import '../entity/candidate_involvement.dart';
import '../entity/forward_candidate.dart';
import '../entity/forward_delivery_result.dart';
import '../entity/forward_inbound_source.dart';
import '../entity/forward_graph.dart';
import '../entity/forward_load.dart';
import '../entity/forward_reach.dart';
import '../entity/lineage_suggestion_group.dart';
import '../entity/placeholder_forward.dart';
import '../exception.dart';

@singleton
final class ForwardCase {
  ForwardCase(
    this._forwardRepository,
    this._authLocalRepository,
    this._factCards,
    this._profileRepository,
    this._contactsCase,
    this._blockCase, {
    @ignoreParam PostBudPort? postBudPort,
    @ignoreParam ConstellationRepositoryPort? ownPeople,
  }) : _postBudPortOverride = postBudPort,
       _ownPeopleOverride = ownPeople;

  final ForwardRepository _forwardRepository;

  final AuthLocalRepositoryPort _authLocalRepository;

  final BeaconFactCardRepository _factCards;

  final ProfileRepositoryPort _profileRepository;

  final ContactsCase _contactsCase;

  final BlockCase _blockCase;

  final PostBudPort? _postBudPortOverride;

  final ConstellationRepositoryPort? _ownPeopleOverride;

  PostBudPort get _postBudPort =>
      _postBudPortOverride ?? GetIt.I<PostBudPort>();

  /// Emits beacon ids when a forward edge changes (debounced WS invalidation).
  Stream<String> get forwardChanges => _forwardRepository.forwardChanges;

  /// Emits when the viewer's contact-name map changes.
  Stream<void> get contactChanges => _contactsCase.changes;

  /// Emits when the viewer blocks or unblocks someone (recipient lists refresh).
  Stream<void> get blockChanges => _blockCase.changes.map((_) {});

  static ForwardCandidate applyContactOverlay(ForwardCandidate candidate) {
    final profile = profileWithContactOverlay(candidate.profile);
    final forwardedBy = switch (candidate.forwardedBy) {
      null => null,
      final sender => profileWithContactOverlay(sender),
    };
    if (identical(profile, candidate.profile) &&
        identical(forwardedBy, candidate.forwardedBy)) {
      return candidate;
    }
    return candidate.copyWith(profile: profile, forwardedBy: forwardedBy);
  }

  static List<ForwardCandidate> applyContactOverlayAll(
    List<ForwardCandidate> candidates,
  ) => candidates.map(applyContactOverlay).toList();

  /// Emits when the evidence of [fetchSuggestions] may no longer be visible.
  Stream<RealtimeEntityKind> get relationshipChanges =>
      _forwardRepository.relationshipChanges;

  /// Who can help with the Request, best first, each with the statement that
  /// says so and its author's name.
  Future<List<ConstellationFieldSearchPersonHit>> fetchSuggestions({
    required String beaconId,
    required String context,
    required String query,
  }) async {
    final people = await _forwardRepository.fetchSuggestions(
      beaconId: beaconId,
      context: context,
      query: query,
    );
    return attributeSearchQuotes(
      people,
      _profileRepository,
      viewerId: await getCurrentAccountId(),
    );
  }

  Future<Iterable<Profile>> fetchForwardCandidates({
    String context = '',
  }) => _forwardRepository.fetchForwardCandidates(context: context);

  Future<bool> offerHelp({
    required String beaconId,
    String? message,
    int? expectedOfferKind,
  }) => _forwardRepository.offerHelp(
    beaconId: beaconId,
    message: message,
    expectedOfferKind: expectedOfferKind,
  );

  Future<BeaconInvolvementData> fetchBeaconInvolvement({
    required String beaconId,
  }) => _forwardRepository.fetchBeaconInvolvement(beaconId: beaconId);

  /// Full forward DAG for Field overlay (#774 `beaconForwardGraph`).
  Future<ForwardGraph> fetchForwardGraph({required String beaconId}) =>
      _forwardRepository.fetchForwardGraph(beaconId: beaconId);

  /// Recipient id → who first forwarded [beaconId] to them. The viewer's own
  /// forwards and senders hidden from the viewer are left out.
  Future<Map<String, Profile>> fetchForwardSenders({
    required String beaconId,
  }) async {
    final myId = await getCurrentAccountId();
    final graph = await fetchForwardGraph(beaconId: beaconId);
    final first = <String, ForwardGraphEdge>{};
    for (final edge in graph.edges) {
      if (edge.senderId == myId ||
          edge.senderAnonymousCount > 0 ||
          (edge.senderDisplayName ?? '').isEmpty) {
        continue;
      }
      final known = first[edge.recipientId]?.createdAt;
      final at = edge.createdAt;
      if (!first.containsKey(edge.recipientId) ||
          (at != null && known != null && at.isBefore(known))) {
        first[edge.recipientId] = edge;
      }
    }
    return {
      for (final MapEntry(:key, value: edge) in first.entries)
        key: profileWithContactOverlay(
          Profile(id: edge.senderId, displayName: edge.senderDisplayName!),
        ),
    };
  }

  ConstellationRepositoryPort? get _ownPeople =>
      _ownPeopleOverride ??
      (GetIt.I.isRegistered<ConstellationRepositoryPort>()
          ? GetIt.I<ConstellationRepositoryPort>()
          : null);

  bool get supportsOwnPlaceholders => kPhantomsEnabled && _ownPeople != null;

  /// The viewer's own people without an account, by name. Those already sent
  /// [beaconId] are in the chain; the server treats a repeat as a no-op, so not
  /// knowing it only costs the mark.
  Future<List<ForwardCandidate>> fetchOwnPlaceholders({
    required String beaconId,
    bool fresh = false,
  }) async {
    final ownPeople = _ownPeople;
    if (!kPhantomsEnabled || ownPeople == null) return const [];
    final myId = await getCurrentAccountId();
    final (field, sent) = await (
      switch (ownPeople) {
        final ConstellationFreshReadPort field when fresh => field.fetchFresh(),
        _ => ownPeople.fetch(),
      },
      _placeholdersSentBy(myId, beaconId: beaconId, fresh: fresh),
    ).wait;
    return [
      for (final person in field.phantoms)
        if (person.ownerId == myId)
          ForwardCandidate(
            profile: Profile(id: person.id, displayName: person.displayName),
            placeholder: (
              emoji: person.emoji,
              avatarObjectKey: person.privateAvatarObjectKey,
            ),
            reach: const ForwardReach(kind: ForwardReachKind.direct),
            involvement: sent.contains(person.id)
                ? CandidateInvolvement.forwardedByMe
                : CandidateInvolvement.unseen,
          ),
    ]..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  Future<Set<String>> _placeholdersSentBy(
    String senderId, {
    required String beaconId,
    required bool fresh,
  }) async {
    try {
      final trail = fresh
          ? await _forwardRepository.fetchFreshPlaceholderTrail(beaconId)
          : await _forwardRepository.fetchTrailDetails(
              beaconId: beaconId,
              includePlaceholders: true,
            );
      return {
        for (final forward in trail.placeholders)
          if (forward.senderId == senderId &&
              forward is! LapsedPlaceholderForward)
            forward.phantomId,
      };
    } on Exception {
      // Selecting a newly created person requires a confirmed trail.
      if (fresh) rethrow;
      return const {};
    }
  }

  Future<String> getCurrentAccountId() =>
      _authLocalRepository.getCurrentAccountId();

  static final BeaconInvolvementData _noInvolvement = (
    beacon: Beacon.empty,
    forwardedToIds: const <String>{},
    helpOfferedIds: const <String>{},
    withdrawnIds: const <String>{},
    declinedOfferIds: const <String>{},
    rejectedIds: const <String>{},
    watchingIds: const <String>{},
    onwardForwarderIds: const <String>{},
    myForwardedRecipientNotes: const <String, String>{},
    myForwardedRecipientEdgeIds: const <String, String>{},
    myForwardedRecipientReadAts: const <String, DateTime?>{},
    myForwardedRecipientHasOnwardChild: const <String, bool>{},
    myForwardedRecipientRejected: const <String, bool>{},
  );

  /// No beacon yet (a new Post composes its recipients before a draft exists)
  /// means nobody is involved with it.
  Future<BeaconInvolvementData> _involvementOf(String beaconId) =>
      beaconId.isEmpty
      ? Future.value(_noInvolvement)
      : _forwardRepository.fetchBeaconInvolvement(beaconId: beaconId);

  Future<ForwardLoad> loadForwardCandidates({
    required String beaconId,
    String context = '',
    bool isPost = false,
    DateTime? checkPermissionAt,
  }) async {
    Beacon? beacon;
    if (checkPermissionAt != null) {
      beacon = await _forwardRepository.fetchBeaconById(beaconId);
      // A viewer may read the Request even when its involvement is private.
      if (!beacon.viewerCanForwardAt(checkPermissionAt)) {
        throw ForwardPermissionDenied(beacon);
      }
    }
    // Use cached names now. The picker follows contactChanges, so a pending
    // cache write need not block the list.
    unawaited(_contactsCase.refresh());

    final profilesFuture = _forwardRepository.fetchForwardCandidates(
      context: context,
    );
    final involvementFuture = beacon == null
        ? _involvementOf(beaconId)
        : _forwardRepository.fetchInvolvementForBeacon(beacon);
    await Future.wait([profilesFuture, involvementFuture]);
    final profiles = await profilesFuture;
    final involvement = await involvementFuture;

    final effectiveIsPost =
        isPost || involvement.beacon.kind == BeaconKind.post;

    final parentId = involvement.beacon.lineageParentBeaconId;
    final lineage = !effectiveIsPost && parentId != null && parentId.isNotEmpty
        ? await _forwardRepository.fetchLineageForwardSuggestions(
            beaconId: beaconId,
          )
        : const LineageForwardSuggestions(
            sourceBeaconId: '',
            rootBeaconId: '',
            suggestedNote: '',
            suggestions: [],
          );

    final myId = await getCurrentAccountId();

    final candidates =
        profiles
            .where((p) => p.id != myId)
            .map(
              (p) => ForwardCandidate(
                profile: p,
                reach: _forwardReachFor(p.id),
                mutualSince: p.mutualSince,
                involvement: computeInvolvement(p.id, involvement),
                myForwardNote: involvement.myForwardedRecipientNotes[p.id],
                forwardEdgeId: involvement.myForwardedRecipientEdgeIds[p.id],
                recipientReadAt: involvement.myForwardedRecipientReadAts[p.id],
                hasOnwardChild:
                    involvement.myForwardedRecipientHasOnwardChild[p.id] ??
                    false,
                recipientDeclined:
                    involvement.rejectedIds.contains(p.id) ||
                    (involvement.myForwardedRecipientRejected[p.id] ?? false),
                recipientHasActiveHelpOffer: involvement.helpOfferedIds
                    .contains(p.id),
              ),
            )
            .toList()
          ..sort((a, b) => b.mrScore.compareTo(a.mrScore));

    final profileById = {
      for (final c in candidates) c.id: c.profile,
    };
    final missingIds = lineage.suggestions
        .map((s) => s.userId)
        .where((id) => !profileById.containsKey(id))
        .toSet();
    if (missingIds.isNotEmpty) {
      final extras = await _profileRepository.fetchProfilesByIds(missingIds);
      for (final p in extras) {
        profileById[p.id] = p;
      }
    }

    const groupOrder = {
      LineageSuggestionGroup.involved: 0,
      LineageSuggestionGroup.reviewedPositive: 1,
      LineageSuggestionGroup.routedHelp: 2,
      LineageSuggestionGroup.privateTag: 3,
    };

    final lineageSuggestions = <ForwardCandidate>[];
    for (final s in lineage.suggestions) {
      final profile = profileById[s.userId];
      if (profile == null || !isReachable(profile)) continue;
      lineageSuggestions.add(
        ForwardCandidate(
          profile: profile,
          involvement: computeInvolvement(s.userId, involvement),
          hasOnwardChild:
              involvement.myForwardedRecipientHasOnwardChild[s.userId] ?? false,
          recipientDeclined:
              involvement.rejectedIds.contains(s.userId) ||
              (involvement.myForwardedRecipientRejected[s.userId] ?? false),
          recipientHasActiveHelpOffer: involvement.helpOfferedIds.contains(
            s.userId,
          ),
          lineageGroup: s.group,
          lineageReasonCode: s.reasonCode,
          lineageReasonArg: s.reasonArg,
          lineageAutoSelect: s.autoSelect,
        ),
      );
    }
    lineageSuggestions.sort(
      (a, b) =>
          groupOrder[a.lineageGroup]!.compareTo(groupOrder[b.lineageGroup]!),
    );

    final autoSelectIds = lineageSuggestions
        .where((c) => c.lineageAutoSelect)
        .map((c) => c.id)
        .toSet();

    return ForwardLoad(
      candidates: applyContactOverlayAll(candidates),
      lineageSuggestions: applyContactOverlayAll(lineageSuggestions),
      suggestedNote: lineage.suggestedNote,
      autoSelectIds: autoSelectIds,
      beacon: involvement.beacon,
      hasMyOutgoingForward: involvement.myForwardedRecipientEdgeIds.isNotEmpty,
      viewerIsAuthor: involvement.beacon.author.id == myId,
      viewerHasActiveHelpOffer: involvement.helpOfferedIds.contains(myId),
    );
  }

  /// The Post members the viewer may invite to a Request budded from Post
  /// [postId], as picker rows: invitable members only, in server order
  /// (writers first). A member brought in by someone the viewer may not know
  /// reads «via» that person. [ForwardLoad.autoSelectIds] is the server's
  /// pretick. There is no beacon yet, so no involvement or lineage.
  Future<ForwardLoad> loadPostBudInviteCandidates(String postId) async {
    unawaited(_contactsCase.refresh());
    final members = await _postBudPort.inviteCandidates(postId: postId);
    final invitable = [
      for (final c in members)
        if (c.isInvitable) c,
    ];
    final ids = {
      for (final c in invitable) ...[c.userId, ?c.viaUserId],
    };
    final profileById = ids.isEmpty
        ? const <String, Profile>{}
        : {
            for (final p in await _profileRepository.fetchProfilesByIds(ids))
              p.id: p,
          };
    Profile profileOf(String id) => profileById[id] ?? Profile(id: id);

    final candidates = [
      for (final c in invitable)
        ForwardCandidate(
          profile: profileOf(c.userId),
          isBudPostMember: true,
          reach: switch (c.viaUserId) {
            null => const ForwardReach(kind: ForwardReachKind.direct),
            final viaId => ForwardReach(
              kind: ForwardReachKind.viaConnection,
              via: [profileOf(viaId)],
              viaCount: 1,
            ),
          },
        ),
    ];
    return ForwardLoad(
      candidates: applyContactOverlayAll(candidates),
      lineageSuggestions: const [],
      suggestedNote: '',
      autoSelectIds: {
        for (final c in invitable)
          if (c.pretick) c.userId,
      },
      beacon: Beacon.empty,
      // The server lists every member but the viewer.
      postMemberCount: members.length + 1,
    );
  }

  Future<List<LineagePreviewRow>> loadLineageSuggestionsPreview({
    required String beaconId,
  }) async {
    final lineage = await _forwardRepository.fetchLineageForwardSuggestions(
      beaconId: beaconId,
    );
    if (lineage.suggestions.isEmpty) return const [];
    final ids = lineage.suggestions.map((s) => s.userId).toSet();
    final profiles = await _profileRepository.fetchProfilesByIds(ids);
    final byId = {for (final p in profiles) p.id: p};
    final rows = <LineagePreviewRow>[];
    for (final s in lineage.suggestions) {
      final profile = byId[s.userId];
      if (profile == null) continue;
      rows.add(
        LineagePreviewRow(
          profile: profile,
          group: s.group,
          reasonCode: s.reasonCode,
          reasonArg: s.reasonArg,
        ),
      );
    }
    return rows;
  }

  static CandidateInvolvement computeInvolvement(
    String userId,
    BeaconInvolvementData inv,
  ) {
    if (userId == inv.beacon.author.id) {
      return CandidateInvolvement.author;
    }
    if (inv.helpOfferedIds.contains(userId)) {
      return CandidateInvolvement.helpOffered;
    }
    if (inv.declinedOfferIds.contains(userId)) {
      return CandidateInvolvement.offerDeclinedByAuthor;
    }
    if (inv.withdrawnIds.contains(userId)) {
      return CandidateInvolvement.withdrawn;
    }
    // A recipient who dismissed the request shows as declined even when the
    // viewer forwarded it to them (#730).
    if (inv.rejectedIds.contains(userId) ||
        (inv.myForwardedRecipientRejected[userId] ?? false)) {
      return CandidateInvolvement.declined;
    }
    if (inv.myForwardedRecipientNotes.containsKey(userId)) {
      return CandidateInvolvement.forwardedByMe;
    }
    if (inv.onwardForwarderIds.contains(userId)) {
      return CandidateInvolvement.forwarded;
    }
    if (inv.watchingIds.contains(userId)) {
      return CandidateInvolvement.watching;
    }
    if (inv.forwardedToIds.contains(userId)) {
      return CandidateInvolvement.forwarded;
    }
    return CandidateInvolvement.unseen;
  }

  Future<List<BeaconFactCard>> fetchPublicFactCards(String beaconId) async {
    final rows = await _factCards.list(beaconId: beaconId);
    return [
      for (final f in rows)
        if (f.visibility == BeaconFactCardVisibilityBits.public) f,
    ];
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
  }) => _forwardRepository.forwardBeacon(
    beaconId: beaconId,
    recipientIds: recipientIds,
    preapprove: preapprove,
    note: note,
    perRecipientNotes: perRecipientNotes,
    context: context,
    parentEdgeId: parentEdgeId,
    attributionParentEdgeIds: attributionParentEdgeIds,
  );

  Future<void> forwardOfferedRequest(LinkedPersonForwardOffer offer) async {
    await _forwardRepository.forwardOfferedRequest(offer);
  }

  Future<void> cancelOfferedRequest(LinkedPersonForwardOffer offer) async {
    await _forwardRepository.cancelOfferedRequest(offer);
  }

  Future<List<ForwardInboundSource>> fetchInboundForwardSources({
    required String beaconId,
  }) => _forwardRepository.fetchInboundForwardSources(beaconId: beaconId);

  Future<bool> cancelForward(String edgeId) =>
      _forwardRepository.cancelForward(edgeId);

  Future<bool> updateForward({
    required String edgeId,
    String? note,
  }) => _forwardRepository.updateForward(
    edgeId: edgeId,
    note: note,
  );

  ForwardReach? _forwardReachFor(String userId) {
    try {
      return _forwardRepository.forwardReachFor(userId);
    } on Object {
      // Test doubles implement ForwardRepository without reach lookup.
      return null;
    }
  }
}
