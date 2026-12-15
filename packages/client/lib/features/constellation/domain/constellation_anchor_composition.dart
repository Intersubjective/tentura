import 'package:meta/meta.dart';
import 'package:tentura/consts.dart';

import 'constellation_cap_policy.dart';
import 'constellation_consts.dart';
import 'constellation_density.dart';
import 'constellation_filters.dart';
import 'constellation_post_fade.dart' show constellationPostActive;
import 'package:tentura_root/domain/constellation/constellation_path_resolution.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart'
    show ConstellationViewportClass;
import 'entity/constellation_anchor_projection.dart';
import 'entity/constellation_field.dart';
import 'layout/layout_node_spec.dart';

export 'package:tentura_root/domain/constellation/constellation_layout.dart'
    show ConstellationViewportClass;
export 'layout/layout_node_spec.dart';

/// Presentation seam shared by all cubit composition paths.
typedef ConstellationPresentationComposer =
    ConstellationComposedPresentation Function({
      required String viewerId,
      required ConstellationField field,
      required ConstellationFilters localFilters,
      required DateTime asOfUtc,
      required ConstellationLabelBudget labelBudget,
      Set<String> expandedSatelliteAuthorIds,
      List<ConstellationMemberWeb> selectedRequestWebs,
      Set<String> extraKeptPeerIds,
      Set<String> searchRevealedBeaconIds,
      Set<String> searchRevealedPersonIds,
    });

/// Configures the default composer while retaining the injectable UI seam.
ConstellationPresentationComposer constellationPresentationComposer({
  bool semanticZoomEnabled = kFieldSemanticZoomEnabled,
  bool fieldMembershipV2Enabled = kFieldMembershipV2Enabled,
}) =>
    ({
      required viewerId,
      required field,
      required localFilters,
      required asOfUtc,
      required labelBudget,
      expandedSatelliteAuthorIds = const {},
      selectedRequestWebs = const [],
      extraKeptPeerIds = const {},
      searchRevealedBeaconIds = const {},
      searchRevealedPersonIds = const {},
    }) => composeConstellationPresentation(
      viewerId: viewerId,
      field: field,
      localFilters: localFilters,
      asOfUtc: asOfUtc,
      labelBudget: labelBudget,
      expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
      selectedRequestWebs: selectedRequestWebs,
      extraKeptPeerIds: extraKeptPeerIds,
      searchRevealedBeaconIds: searchRevealedBeaconIds,
      searchRevealedPersonIds: searchRevealedPersonIds,
      semanticZoomEnabled: semanticZoomEnabled,
      fieldMembershipV2Enabled: fieldMembershipV2Enabled,
    );

typedef ConstellationFieldResolved = ({
  ConstellationField field,
  ConstellationComposedPresentation composition,
  ConstellationPathResolution paths,
  Set<String> keptPeerIds,
  Set<String> droppedHolderIds,
  bool capped,
});

ConstellationViewportClass constellationViewportClassForSize({
  required double width,
}) => width < 840
    ? ConstellationViewportClass.compact
    : ConstellationViewportClass.expanded;

@immutable
class ConstellationAutomaticLayer {
  const ConstellationAutomaticLayer({
    required this.peers,
    required this.requests,
    required this.edges,
    required this.peersCapped,
    required this.requestsCapped,
  });

  final List<ConstellationPerson> peers;
  final List<ConstellationRequest> requests;
  final List<ConstellationTrustEdgeEntity> edges;
  final bool peersCapped;
  final bool requestsCapped;
}

@immutable
class ConstellationAnchorOverlay {
  const ConstellationAnchorOverlay({
    required this.anchors,
    required this.pinnedPeers,
    required this.pinnedRequests,
    required this.supportPeers,
    required this.supportEdges,
    required this.serverFilteredPinnedBeaconIds,
  });

  final List<ConstellationAnchor> anchors;
  final List<ConstellationPerson> pinnedPeers;
  final List<ConstellationRequest> pinnedRequests;
  final List<ConstellationPerson> supportPeers;
  final List<ConstellationTrustEdgeEntity> supportEdges;
  final Set<String> serverFilteredPinnedBeaconIds;

  static const empty = ConstellationAnchorOverlay(
    anchors: [],
    pinnedPeers: [],
    pinnedRequests: [],
    supportPeers: [],
    supportEdges: [],
    serverFilteredPinnedBeaconIds: {},
  );
}

@immutable
class ConstellationLabelDisplayPlan {
  const ConstellationLabelDisplayPlan({
    required this.drawnRequestIds,
    required this.layoutRequestsByAuthor,
    required this.egoOwnRequestIds,
    required this.overflowHiddenCountByAuthor,
    required this.pinnedRequestIds,
    this.expandedExtraCountByAuthor = const {},
  });

  final Set<String> drawnRequestIds;
  final Map<String, List<String>> layoutRequestsByAuthor;
  final Set<String> egoOwnRequestIds;
  final Map<String, int> overflowHiddenCountByAuthor;
  final Set<String> pinnedRequestIds;
  final Map<String, int> expandedExtraCountByAuthor;
}

/// Drawn, non-pinned satellite requests used for scene layout (UI-11).
///
/// [hardPinnedRequestIds] are requests with a stored anchor coordinate. Prefer
/// this over [ConstellationLabelDisplayPlan.pinnedRequestIds] when the
/// projection may list a request as pinned without an anchor (those must still
/// receive automatic seats).
({Map<String, List<String>> byAuthor, Set<String> egoOwn})
constellationDrawnSatellites(
  ConstellationLabelDisplayPlan plan, {
  Set<String>? hardPinnedRequestIds,
}) {
  final excludePinned = hardPinnedRequestIds ?? plan.pinnedRequestIds;
  final byAuthor = <String, List<String>>{};
  for (final entry in plan.layoutRequestsByAuthor.entries) {
    final drawn = [
      for (final id in entry.value)
        if (plan.drawnRequestIds.contains(id) && !excludePinned.contains(id))
          id,
    ];
    if (drawn.isNotEmpty) {
      byAuthor[entry.key] = drawn;
    }
  }
  final egoOwn = plan.egoOwnRequestIds
      .where(
        (id) =>
            plan.drawnRequestIds.contains(id) && !excludePinned.contains(id),
      )
      .toSet();
  return (byAuthor: byAuthor, egoOwn: egoOwn);
}

@immutable
class ConstellationComposedPresentation {
  const ConstellationComposedPresentation({
    required this.automatic,
    required this.anchorOverlay,
    required this.paths,
    required this.keptPeerIds,
    required this.droppedHolderIds,
    required this.renderBudgetCapped,
    required this.labelPlan,
    required this.eligiblePersonIds,
    required this.eligibleRequestIds,
    required this.locallyFilteredPinnedBeaconIds,
    this.beaconNodes = const [],
    this.dormantBeaconIds = const {},
    this.pinnedPostIds = const {},
  });

  final ConstellationAutomaticLayer automatic;
  final ConstellationAnchorOverlay anchorOverlay;
  final ConstellationPathResolution paths;
  final Set<String> keptPeerIds;
  final Set<String> droppedHolderIds;
  final bool renderBudgetCapped;
  final ConstellationLabelDisplayPlan labelPlan;
  final Set<String> eligiblePersonIds;
  final Set<String> eligibleRequestIds;
  final Set<String> locallyFilteredPinnedBeaconIds;

  /// Requests and Posts as one Beacon list (drawn, pinned and dormant).
  final List<LayoutNodeSpec> beaconNodes;

  /// Anchored Posts past their expiry: kept at their anchor, not drawn.
  final Set<String> dormantBeaconIds;

  /// Anchored Posts shown (active or dormant); never auto-placed.
  final Set<String> pinnedPostIds;
}

ConstellationComposedPresentation composeConstellationPresentation({
  required String viewerId,
  required ConstellationField field,
  required ConstellationFilters localFilters,
  required DateTime asOfUtc,
  required ConstellationLabelBudget labelBudget,
  Set<String> expandedSatelliteAuthorIds = const {},
  List<ConstellationMemberWeb> selectedRequestWebs = const [],
  Set<String> extraKeptPeerIds = const {},
  Set<String> searchRevealedBeaconIds = const {},
  Set<String> searchRevealedPersonIds = const {},
  bool fieldMembershipV2Enabled = kFieldMembershipV2Enabled,
  bool semanticZoomEnabled = kFieldSemanticZoomEnabled,
}) {
  final projection = field.resolvedAnchorProjection;
  final placeholderIds = {
    for (final request in projection.pinnedRequests)
      if (request.isPlaceholder) request.id,
  };
  final automatic = ConstellationAutomaticLayer(
    peers: field.peers,
    requests: [
      for (final request in field.requests)
        if (!placeholderIds.contains(request.id)) request,
    ],
    edges: field.edges,
    peersCapped: field.peersCapped,
    requestsCapped: field.requestsCapped,
  );

  final pinnedPeerIds = {
    for (final peer in projection.pinnedPeers) peer.id,
  };
  // A pinned person outside the visible set has no trust path: never a path
  // holder, so no stub; it is drawn at its pin only.
  final pathPinnedPeerIds = {
    for (final peer in projection.pinnedPeers)
      if (peer.visible) peer.id,
  };
  final pinnedRequestById = {
    for (final request in projection.pinnedRequests) request.id: request,
  };
  final pinnedRequestIds = pinnedRequestById.keys.toSet();

  final locallyFilteredPinnedBeaconIds = {
    for (final request in projection.pinnedRequests)
      if (!_requestMatchesLocalFilters(request, localFilters, asOfUtc))
        request.id,
  };

  final locallyVisiblePinnedRequestIds = pinnedRequestIds.difference(
    locallyFilteredPinnedBeaconIds,
  );

  final anchorOverlay = _overlayForVisiblePins(
    projection: projection,
    viewerId: viewerId,
    pinnedPeerIds: pinnedPeerIds,
    locallyVisiblePinnedRequestIds: locallyVisiblePinnedRequestIds,
    automatic: automatic,
  );

  // Everyone the viewer trusts directly is always on the field and outside
  // the render budget (#246, Q6); the budget applies to indirect peers only.
  final directContactIds = constellationDirectContactIds(
    field: field,
    viewerId: viewerId,
  );

  final budgetExemptPeerIds = {
    ...pinnedPeerIds,
    for (final peer in anchorOverlay.supportPeers) peer.id,
    ...directContactIds,
  };

  final anchoredBeaconIds = {
    for (final anchor in projection.anchors) anchor.target.graphNodeId,
  };
  final activePosts = <ConstellationPost>[];
  final dormantBeaconIds = <String>{};
  final pinnedPostIds = <String>{};
  for (final post in field.posts) {
    final pinned = post.isPinned && anchoredBeaconIds.contains(post.id);
    if (constellationPostActive(post, asOfUtc)) {
      activePosts.add(post);
    } else if (!pinned) {
      continue;
    } else {
      dormantBeaconIds.add(post.id);
    }
    if (pinned) {
      pinnedPostIds.add(post.id);
    }
  }
  final visiblePosts = [
    for (final post in field.posts)
      if (activePosts.contains(post) || dormantBeaconIds.contains(post.id))
        post,
  ];

  // Post members are holders only through [selectedRequestWebs]: a Post
  // with many recipients must not pull them all onto the field.
  final holderIds = {
    viewerId,
    ...visiblePosts.map((post) => post.authorId),
    for (final web in selectedRequestWebs) web.personId,
    ...automatic.requests.map((request) => request.authorId),
    for (final request in anchorOverlay.pinnedRequests)
      if (!request.isPlaceholder) request.authorId,
    ...pathPinnedPeerIds,
    ...directContactIds,
    if (fieldMembershipV2Enabled)
      for (final peer in automatic.peers)
        if (peer.fieldMembership != ConstellationFieldMembership.contactOnly &&
            !peer.contactOnly)
          peer.id,
  };

  final mergedEdges = [
    ...automatic.edges.map(
      (edge) => (src: edge.src, dst: edge.dst, tier: edge.tier),
    ),
    ...anchorOverlay.supportEdges.map(
      (edge) => (src: edge.src, dst: edge.dst, tier: edge.tier),
    ),
  ];

  final visiblePeerIds = {
    ...automatic.peers.map((peer) => peer.id),
    ...pinnedPeerIds,
    for (final peer in anchorOverlay.supportPeers) peer.id,
  };

  final resolved = resolveAndCapConstellation(
    egoId: viewerId,
    visiblePeerIds: visiblePeerIds,
    holderIds: holderIds,
    edges: mergedEdges,
    cap: constellationRenderPeerCap(semanticZoomEnabled: semanticZoomEnabled),
    budgetExemptPeerIds: budgetExemptPeerIds,
    fieldMembershipV2Enabled: fieldMembershipV2Enabled,
    ownTaggedPeerIds: {
      for (final peer in automatic.peers)
        if (peer.ownTagIds.isNotEmpty) peer.id,
    },
    directContactPeerIds: directContactIds,
    bondOrTemporaryPeerIds: {
      for (final peer in automatic.peers)
        if (peer.fieldMembership == ConstellationFieldMembership.bond ||
            peer.fieldMembership == ConstellationFieldMembership.temporary)
          peer.id,
    },
    priorityHolderIds: {
      for (final web in selectedRequestWebs)
        if (web.beaconId.isNotEmpty) web.personId,
    },
  );

  final keptPeerIds = {
    ...resolved.keptPeerIds,
    ...pinnedPeerIds,
    for (final peer in anchorOverlay.supportPeers) peer.id,
    ...directContactIds,
    ...extraKeptPeerIds.intersection(visiblePeerIds),
    ...searchRevealedPersonIds.intersection(visiblePeerIds),
  };

  final labelPlan = _buildLabelDisplayPlan(
    viewerId: viewerId,
    automatic: automatic,
    anchorOverlay: anchorOverlay,
    localFilters: localFilters,
    asOfUtc: asOfUtc,
    labelBudget: labelBudget,
    expandedSatelliteAuthorIds: expandedSatelliteAuthorIds,
    locallyFilteredPinnedBeaconIds: locallyFilteredPinnedBeaconIds,
    authorEligibleIds: {viewerId, ...keptPeerIds},
    activePosts: activePosts,
    pinnedPostIds: pinnedPostIds.difference(dormantBeaconIds),
    searchRevealedBeaconIds: searchRevealedBeaconIds,
  );

  final eligiblePersonIds = {
    viewerId,
    ...keptPeerIds,
  };

  final eligibleRequestIds = {
    ...labelPlan.drawnRequestIds,
    ...locallyVisiblePinnedRequestIds,
    ...dormantBeaconIds,
  };

  final beaconNodes = <LayoutNodeSpec>[
    for (final request in [
      ...automatic.requests,
      ...anchorOverlay.pinnedRequests,
    ])
      if (eligibleRequestIds.contains(request.id))
        LayoutNodeSpec(
          request: request,
          pinned: pinnedRequestIds.contains(request.id),
        ),
    for (final post in visiblePosts)
      if (eligibleRequestIds.contains(post.id))
        LayoutNodeSpec(post: post, pinned: pinnedPostIds.contains(post.id)),
  ];
  final seenBeaconIds = <String>{};
  beaconNodes.retainWhere((node) => seenBeaconIds.add(node.id));

  return ConstellationComposedPresentation(
    automatic: automatic,
    anchorOverlay: anchorOverlay,
    paths: resolved.paths,
    keptPeerIds: keptPeerIds,
    droppedHolderIds: resolved.droppedHolderIds,
    renderBudgetCapped: resolved.capped,
    labelPlan: labelPlan,
    eligiblePersonIds: eligiblePersonIds,
    eligibleRequestIds: eligibleRequestIds,
    locallyFilteredPinnedBeaconIds: locallyFilteredPinnedBeaconIds,
    beaconNodes: beaconNodes,
    dormantBeaconIds: dormantBeaconIds,
    pinnedPostIds: pinnedPostIds,
  );
}

/// The viewer's direct contacts that have a node in [field] (#246).
Set<String> constellationDirectContactIds({
  required ConstellationField field,
  required String viewerId,
}) {
  if (field.directContactIds.isEmpty) {
    return const {};
  }
  final nodeIds = {
    for (final peer in field.peers) peer.id,
    for (final peer in field.resolvedAnchorProjection.pinnedPeers) peer.id,
  };
  return {
    for (final id in field.directContactIds)
      if (id != viewerId && nodeIds.contains(id)) id,
  };
}

ConstellationAnchorOverlay _overlayForVisiblePins({
  required ConstellationAnchorProjection projection,
  required String viewerId,
  required Set<String> pinnedPeerIds,
  required Set<String> locallyVisiblePinnedRequestIds,
  required ConstellationAutomaticLayer automatic,
}) {
  if (projection.anchors.isEmpty) {
    return ConstellationAnchorOverlay.empty;
  }

  final visiblePinnedRequests = [
    for (final request in projection.pinnedRequests)
      if (locallyVisiblePinnedRequestIds.contains(request.id)) request,
  ]..sort((a, b) => a.id.compareTo(b.id));

  final pathHolderIds = {
    for (final peer in projection.pinnedPeers)
      if (peer.visible) peer.id,
    for (final request in visiblePinnedRequests)
      if (!request.isPlaceholder) request.authorId,
  };

  if (pathHolderIds.isEmpty) {
    return ConstellationAnchorOverlay(
      anchors: projection.anchors,
      pinnedPeers: projection.pinnedPeers,
      pinnedRequests: visiblePinnedRequests,
      supportPeers: const [],
      supportEdges: const [],
      serverFilteredPinnedBeaconIds: projection.serverFilteredBeaconIds.toSet(),
    );
  }

  final mergedEdges = [
    ...automatic.edges.map(
      (edge) => (src: edge.src, dst: edge.dst, tier: edge.tier),
    ),
    ...projection.supportEdges.map(
      (edge) => (src: edge.src, dst: edge.dst, tier: edge.tier),
    ),
  ];

  final visiblePeerIds = {
    ...automatic.peers.map((peer) => peer.id),
    ...pinnedPeerIds,
    ...pathHolderIds,
    ...projection.supportPeers.map((peer) => peer.id),
    for (final edge in mergedEdges) edge.src,
    for (final edge in mergedEdges) edge.dst,
  };

  final resolution = resolveConstellationPaths(
    egoId: viewerId,
    visiblePeerIds: visiblePeerIds,
    holderIds: pathHolderIds,
    edges: mergedEdges,
  );

  final ringResidualPeerIds = resolution.ring.difference({
    viewerId,
    ...pinnedPeerIds,
  });

  final neededSupportPeerIds = {
    ...resolution.keep.difference({
      viewerId,
      ...pinnedPeerIds,
    }),
    ...ringResidualPeerIds,
  };

  final automaticPeerIds = automatic.peers.map((peer) => peer.id).toSet();
  final supportPeers = [
    for (final peer in projection.supportPeers)
      if (neededSupportPeerIds.contains(peer.id)) peer,
  ];

  final supportEdges =
      constellationSupportEdges(
            egoId: viewerId,
            resolution: resolution,
            trustEdges: mergedEdges,
          )
          .map(
            (edge) => ConstellationTrustEdgeEntity(
              src: edge.src,
              dst: edge.dst,
              tier: edge.tier,
            ),
          )
          .toList()
        ..sort((a, b) {
          final src = a.src.compareTo(b.src);
          if (src != 0) {
            return src;
          }
          final dst = a.dst.compareTo(b.dst);
          if (dst != 0) {
            return dst;
          }
          return a.tier.compareTo(b.tier);
        });

  // Do not prune automatic copies: support lists only overlay entities.
  for (final peer in projection.supportPeers) {
    if (neededSupportPeerIds.contains(peer.id) &&
        automaticPeerIds.contains(peer.id) &&
        !supportPeers.any((existing) => existing.id == peer.id)) {
      supportPeers
        ..add(peer)
        ..sort((a, b) => a.id.compareTo(b.id));
    }
  }

  return ConstellationAnchorOverlay(
    anchors: projection.anchors,
    pinnedPeers: projection.pinnedPeers,
    pinnedRequests: visiblePinnedRequests,
    supportPeers: supportPeers,
    supportEdges: supportEdges,
    serverFilteredPinnedBeaconIds: projection.serverFilteredBeaconIds.toSet(),
  );
}

ConstellationLabelDisplayPlan _buildLabelDisplayPlan({
  required String viewerId,
  required ConstellationAutomaticLayer automatic,
  required ConstellationAnchorOverlay anchorOverlay,
  required ConstellationFilters localFilters,
  required DateTime asOfUtc,
  required ConstellationLabelBudget labelBudget,
  required Set<String> expandedSatelliteAuthorIds,
  required Set<String> locallyFilteredPinnedBeaconIds,
  required Set<String> authorEligibleIds,
  List<ConstellationPost> activePosts = const [],
  Set<String> pinnedPostIds = const {},
  Set<String> searchRevealedBeaconIds = const {},
}) {
  final allByAuthor = <String, List<String>>{};
  for (final request in automatic.requests) {
    allByAuthor.putIfAbsent(request.authorId, () => <String>[]).add(request.id);
  }
  for (final request in anchorOverlay.pinnedRequests) {
    if (!request.isPlaceholder) {
      allByAuthor
          .putIfAbsent(request.authorId, () => <String>[])
          .add(request.id);
    }
  }
  // Posts are satellites of their author, like Requests.
  for (final post in activePosts) {
    allByAuthor.putIfAbsent(post.authorId, () => <String>[]).add(post.id);
  }
  final lastActivityAtById = {
    for (final request in automatic.requests)
      request.id: request.lastActivityAt,
    for (final request in anchorOverlay.pinnedRequests)
      request.id: request.lastActivityAt,
    for (final post in activePosts) post.id: post.lastActivityAt,
  };
  for (final entry in allByAuthor.entries) {
    sortConstellationBeaconIdsByRecency(entry.value, lastActivityAtById);
  }

  final activityRecencyExemptIds = {
    for (final request in anchorOverlay.pinnedRequests) request.id,
    ...pinnedPostIds,
    ...searchRevealedBeaconIds,
  };

  final filteredIds = filterRequestIds(
    requests:
        [
              ...automatic.requests,
              ...anchorOverlay.pinnedRequests,
            ]
            .map(
              (request) => (
                id: request.id,
                needs: request.needs.toSet(),
                primaryNeedSlug: request.primaryNeedSlug,
                startAt: request.startAt,
                endAt: request.endAt,
                lastActivityAt: request.lastActivityAt,
                addressLabel: request.addressLabel,
                hasCoordinates: request.hasCoordinates,
              ),
            )
            .followedBy(
              activePosts.map(
                (post) => (
                  id: post.id,
                  needs: const <String>{},
                  primaryNeedSlug: null,
                  startAt: null,
                  endAt: null,
                  lastActivityAt: post.lastActivityAt,
                  addressLabel: null,
                  hasCoordinates: false,
                ),
              ),
            ),
    filters: localFilters,
    asOfUtc: asOfUtc,
    activityRecencyExemptIds: activityRecencyExemptIds,
  );
  final mergedFilteredIds = {
    ...filteredIds,
    ...searchRevealedBeaconIds,
  };

  final pinnedRequestIds = {
    for (final request in anchorOverlay.pinnedRequests) request.id,
    ...pinnedPostIds,
  };

  final filteredByAuthor = <String, List<String>>{};
  final authorDroppedOverflow = <String, int>{};
  for (final entry in allByAuthor.entries) {
    final authorId = entry.key;
    final authorKept = authorEligibleIds.contains(authorId);
    final ids = [
      for (final id in entry.value)
        if (mergedFilteredIds.contains(id) &&
            !pinnedRequestIds.contains(id) &&
            authorKept)
          id,
    ];
    if (!authorKept) {
      final dropped = [
        for (final id in entry.value)
          if (mergedFilteredIds.contains(id) && !pinnedRequestIds.contains(id))
            id,
      ];
      if (dropped.isNotEmpty) {
        authorDroppedOverflow[authorId] = dropped.length;
      }
    }
    if (ids.isNotEmpty) {
      filteredByAuthor[authorId] = ids;
    }
  }

  final allocated = allocateVisibleRequests(
    requestIdsByAuthor: filteredByAuthor,
    budget: labelBudget,
  );

  final drawn = <String>{...pinnedRequestIds};
  final overflow = <String, int>{...authorDroppedOverflow};
  final expandedExtra = <String, int>{};

  for (final entry in filteredByAuthor.entries) {
    final authorId = entry.key;
    final automaticIds = entry.value;
    final visibleIds = List<String>.from(allocated[authorId] ?? const []);
    if (expandedSatelliteAuthorIds.contains(authorId)) {
      visibleIds
        ..clear()
        ..addAll(automaticIds);
      final allocatedCount = (allocated[authorId] ?? const []).length;
      final extra = automaticIds.length - allocatedCount;
      if (extra > 0) {
        expandedExtra[authorId] = extra;
      }
    }
    final hidden = automaticIds.length - visibleIds.length;
    if (hidden > 0) {
      overflow[authorId] = (overflow[authorId] ?? 0) + hidden;
    }
    drawn.addAll(visibleIds);
  }

  for (final request in anchorOverlay.pinnedRequests) {
    if (mergedFilteredIds.contains(request.id)) {
      drawn.add(request.id);
    }
  }
  for (final post in activePosts) {
    if (pinnedPostIds.contains(post.id)) {
      drawn.add(post.id);
    }
  }
  drawn.addAll(searchRevealedBeaconIds);

  return ConstellationLabelDisplayPlan(
    drawnRequestIds: drawn,
    layoutRequestsByAuthor: allByAuthor,
    egoOwnRequestIds: {
      for (final id in allByAuthor[viewerId] ?? const <String>[]) id,
    },
    overflowHiddenCountByAuthor: overflow,
    pinnedRequestIds: pinnedRequestIds,
    expandedExtraCountByAuthor: expandedExtra,
  );
}

bool _requestMatchesLocalFilters(
  ConstellationRequest request,
  ConstellationFilters filters,
  DateTime asOfUtc,
) {
  if (request.isPlaceholder) return true;
  return filterRequestIds(
    requests: [
      (
        id: request.id,
        needs: request.needs.toSet(),
        primaryNeedSlug: request.primaryNeedSlug,
        startAt: request.startAt,
        endAt: request.endAt,
        lastActivityAt: request.lastActivityAt,
        addressLabel: request.addressLabel,
        hasCoordinates: request.hasCoordinates,
      ),
    ],
    filters: filters,
    asOfUtc: asOfUtc,
    activityRecencyExemptIds: {request.id},
  ).contains(request.id);
}

Map<String, ConstellationAnchor> constellationAnchorsByNodeId(
  Iterable<ConstellationAnchor> anchors,
) {
  return {
    for (final anchor in anchors) anchor.target.graphNodeId: anchor,
  };
}
