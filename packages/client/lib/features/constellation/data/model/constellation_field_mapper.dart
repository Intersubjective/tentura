import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura/data/gql/_g/image_model_v2.data.gql.dart';
import 'package:tentura/data/gql/_g/schema.schema.gql.dart';
import 'package:tentura/data/gql/calendar_date_serializer.dart';
import 'package:tentura/data/model/image_model_v2.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/phantoms/domain/entity/phantom.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import '../../domain/entity/constellation_anchor_projection.dart';
import '../../domain/entity/constellation_field.dart';
import '../gql/_g/beacon_member_webs.data.gql.dart';
import '../gql/_g/constellation_anchors_apply.data.gql.dart';
import '../gql/_g/constellation_anchors_fetch.data.gql.dart';
import '../gql/_g/constellation_field_fetch.data.gql.dart';
import '../gql/_g/constellation_field_requests_fetch.data.gql.dart';

CoverIcon? _coverIconFromWire(String? id) =>
    id == null ? null : CoverIcon.values.asNameMap()[id];

CoverColor? _coverColorFromWire(String? id) =>
    id == null ? null : CoverColor.values.asNameMap()[id];

List<ConstellationRequest> mapConstellationFieldRequestsFetch(
  Iterable<GConstellationFieldRequestsFetchData_constellationFieldRequests>
  requests,
) => [
  for (final request in requests)
    _mapRequestFields(
      id: request.id,
      authorId: request.authorId,
      title: request.title,
      status: request.status,
      startAt: request.startAt,
      endAt: request.endAt,
      deadlineDate: request.deadlineDate,
      lastActivityAt: request.lastActivityAt,
      addressLabel: request.addressLabel,
      hasCoordinates: request.hasCoordinates,
      isMine: request.isMine,
      viewerHasActiveHelpOffer: request.viewerHasActiveHelpOffer,
      viewerIsRoomParticipant: request.viewerIsRoomParticipant,
      viewerHasForwardEdge: request.viewerHasForwardEdge,
      forwardedById: request.forwardedById,
      forwardedByName: request.forwardedByName,
      helpOfferCount: request.helpOfferCount,
      coverSource: request.coverSource,
      coverThumb: request.coverThumb as ImageModelV2?,
      coverImage: request.coverImage,
      heroIconId: request.heroIconId,
      heroColorId: request.heroColorId,
      parentBeaconId: request.parentBeaconId,
      hasUnread: request.has_unread ?? false,
    ),
];

ConstellationField mapConstellationFieldFromFieldFetch(
  GConstellationFieldFetchData_constellationField payload,
) => ConstellationField(
  loadedAt: DateTime.parse(payload.loadedAt),
  context: payload.context,
  peers: [for (final peer in payload.peers) _mapFieldFetchPerson(peer)],
  edges: [for (final edge in payload.edges) _mapFieldFetchEdge(edge)],
  requests: [
    for (final request in payload.requests) _mapFieldFetchRequest(request),
  ],
  posts: [
    for (final post in payload.posts)
      ConstellationPost(
        id: post.id,
        authorId: post.authorId,
        rootExcerpt: post.rootExcerpt,
        lastActivityAt: DateTime.parse(post.lastActivityAt),
        expiresAt: post.expiresAt == null
            ? null
            : DateTime.parse(post.expiresAt!).toUtc(),
        status: post.status,
        isPinned: post.isPinned,
        hiddenReachCount: post.hiddenReachCount,
        coverThumb: (post.coverThumb as ImageModelV2?)?.asEntity,
        hasUnread: post.has_unread,
      ),
  ],
  memberWebs: [
    for (final web in payload.memberWebs)
      _memberWeb(
        beaconId: web.beaconId,
        personId: web.personId,
        state: web.state,
      ),
  ],
  peersCapped: payload.peersCapped,
  requestsCapped: payload.requestsCapped,
  directContactIds: payload.directContactIds.toList(growable: false),
  phantoms:
      payload.phantoms?.map(_mapPhantom).toList(growable: false) ?? const [],
  foreignPhantoms: [
    if (payload.foreignPhantoms case final entries?)
      for (final entry in entries)
        if (entry.attribution.visibleOwners.firstOrNull case final owner?)
          SharedPhantom(
            id: entry.id,
            displayName: entry.displayName,
            owner: (id: owner.id, displayName: owner.displayName),
            additionalVisibleOwners: [
              for (final other in entry.attribution.visibleOwners.skip(1))
                (id: other.id, displayName: other.displayName),
            ],
            otherOwnerCount: entry.attribution.otherOwnerCount,
          ),
  ],
  ownTieIds: {
    if (payload.ties case final ties?)
      for (final tie in ties)
        // Before explicit attribution only an owned, unresolved source
        // unambiguously identifies the author. A linked account does not.
        if (tie.isMine ??
            (payload.phantoms?.any((p) => p.id == tie.fromId) ?? false))
          tie.id,
  },
  ties: [
    if (payload.ties case final ties?)
      for (final tie in ties)
        if (PhantomTieKind.fromValue(tie.kind) case final kind?)
          (id: tie.id, fromId: tie.fromId, toId: tie.toId, kind: kind),
  ],
  linkHints:
      payload.linkHints
          ?.map((hint) => (phantomId: hint.phantomId, userId: hint.userId))
          .toList(growable: false) ??
      const [],
  anchorProjection: _mapFieldFetchAnchorProjection(payload.anchorProjection),
);

Phantom _mapPhantom(
  GConstellationFieldFetchData_constellationField_phantoms row,
) {
  final pinState = row.pinState;
  final inviteState = PhantomInviteState.values.byName(row.inviteState);
  final inviteCreatedAt = row.inviteCreatedAt;
  return Phantom(
    id: row.id,
    ownerId: row.ownerId,
    pendingLinkUserId: row.pendingLinkUserId,
    removalRequested: row.removalRequested,
    removalRequests: [
      if (row.removalRequests case final requests?)
        for (final request in requests)
          (
            askerId: request.askerId,
            askerDisplayName: request.askerDisplayName,
          ),
    ],
    displayName: row.displayName,
    emails: row.emails?.toList(growable: false) ?? const [],
    phones: row.phones?.toList(growable: false) ?? const [],
    emoji: row.emoji,
    hasPrivateAvatar: row.hasPrivateAvatar,
    privateAvatarObjectKey: row.hasPrivateAvatar
        ? row.privateAvatarObjectKey
        : null,
    ownTagIds: row.ownTagIds.toList(growable: false),
    pinState: pinState == null ? null : PhantomPinState.values.byName(pinState),
    inviteState: inviteState,
    inviteCreatedAt:
        inviteState == PhantomInviteState.live && inviteCreatedAt != null
        ? DateTime.parse(inviteCreatedAt).toUtc()
        : null,
    createdAt: DateTime.parse(row.createdAt).toUtc(),
  );
}

List<ConstellationMemberWeb> mapBeaconMemberWebs(
  Iterable<GBeaconMemberWebsData_beaconMemberWebs> webs,
) => [
  for (final web in webs)
    _memberWeb(
      beaconId: web.beaconId,
      personId: web.personId,
      state: web.state,
    ),
];

ConstellationMemberWeb _memberWeb({
  required String beaconId,
  required String personId,
  required Gv2_ConstellationMemberWebState state,
}) => ConstellationMemberWeb(
  beaconId: beaconId,
  personId: personId,
  state: switch (state) {
    Gv2_ConstellationMemberWebState.FORWARDED =>
      ConstellationMemberWebState.forwarded,
    _ => ConstellationMemberWebState.inside,
  },
);

ConstellationField mapConstellationFieldFromAnchorsFetch(
  GConstellationAnchorsFetchData_constellationField payload,
) => ConstellationField(
  loadedAt: DateTime.parse(payload.loadedAt),
  context: payload.context,
  peers: [for (final peer in payload.peers) _mapAnchorsFetchPerson(peer)],
  edges: [for (final edge in payload.edges) _mapAnchorsFetchEdge(edge)],
  requests: [
    for (final request in payload.requests) _mapAnchorsFetchRequest(request),
  ],
  peersCapped: payload.peersCapped,
  requestsCapped: payload.requestsCapped,
  anchorProjection: _mapAnchorsFetchAnchorProjection(payload.anchorProjection),
);

ConstellationPerson _mapPersonFields({
  required String id,
  String? displayName,
  String? pinState,
  String? handle,
  ImageModelV2? image,
  bool visible = true,
  bool contactOnly = false,
  String? presence,
  String? temporaryBeaconId,
  Iterable<({String beaconId, String title})> bondContexts = const [],
  Iterable<int>? autoTagKinds,
  bool isNew = false,
  ({String id, bool removalRequested})? mergedPhantom,
  String? privateAvatarObjectKey,
}) => ConstellationPerson(
  id: id,
  pinState: pinState,
  visible: visible,
  contactOnly: contactOnly,
  fieldMembership: _membershipFromWire(presence),
  temporaryBeaconId: temporaryBeaconId,
  bondContexts: [
    for (final context in bondContexts)
      ConstellationBondContext(
        beaconId: context.beaconId,
        title: context.title,
      ),
  ],
  displayName: displayName,
  handle: handle,
  image: image?.asEntity,
  autoTagKinds: {
    if (autoTagKinds != null) ...[
      if (autoTagKinds.contains(PersonAutoTagKind.mutualContact.smallintValue))
        ConstellationAutoTagKind.mutualContact,
      if (autoTagKinds.contains(PersonAutoTagKind.iTrust.smallintValue))
        ConstellationAutoTagKind.iTrust,
      if (autoTagKinds.contains(PersonAutoTagKind.trustsMe.smallintValue))
        ConstellationAutoTagKind.trustsMe,
    ],
  },
  isNew: isNew,
  mergedPhantom: mergedPhantom,
  privateAvatarObjectKey: privateAvatarObjectKey,
);

ConstellationFieldMembership _membershipFromWire(String? presence) =>
    ConstellationFieldMembership.values.firstWhere(
      (membership) => membership.name == presence,
      orElse: () => ConstellationFieldMembership.visible,
    );

ConstellationPerson _mapFieldFetchPerson(
  GConstellationFieldFetchData_constellationField_peers peer,
) => _mapPersonFields(
  id: peer.id,
  pinState: peer.pinState,
  contactOnly: peer.contactOnly,
  mergedPhantom: switch (peer.mergedPhantomId) {
    final id? => (id: id, removalRequested: peer.removalRequested ?? false),
    null => null,
  },
  privateAvatarObjectKey: peer.hasPrivateAvatar == true
      ? peer.privateAvatarObjectKey
      : null,
  visible: !peer.contactOnly,
  presence: peer.presence,
  temporaryBeaconId: peer.temporaryBeaconId,
  bondContexts: [
    for (final context in peer.bondContexts)
      (beaconId: context.beaconId, title: context.title),
  ],
  displayName: peer.displayName,
  handle: peer.handle,
  image: peer.image as ImageModelV2?,
  autoTagKinds: peer.autoTagKinds,
  isNew: peer.isNew ?? false,
);

ConstellationPerson _mapAnchorsFetchPerson(
  GConstellationAnchorsFetchData_constellationField_peers peer,
) => _mapPersonFields(
  id: peer.id,
  pinState: peer.pinState,
  displayName: peer.displayName,
  handle: peer.handle,
  image: peer.image as ImageModelV2?,
);

ConstellationTrustEdgeEntity _mapEdgeFields({
  required String src,
  required String dst,
  required int tier,
}) {
  _assertValidTier(tier);
  return ConstellationTrustEdgeEntity(
    src: src,
    dst: dst,
    tier: tier,
  );
}

ConstellationTrustEdgeEntity _mapFieldFetchEdge(
  GConstellationFieldFetchData_constellationField_edges edge,
) => _mapEdgeFields(src: edge.src, dst: edge.dst, tier: edge.tier);

ConstellationTrustEdgeEntity _mapAnchorsFetchEdge(
  GConstellationAnchorsFetchData_constellationField_edges edge,
) => _mapEdgeFields(src: edge.src, dst: edge.dst, tier: edge.tier);

ConstellationRequest _mapRequestFields({
  required String id,
  required String authorId,
  required String title,
  required int status,
  required bool hasCoordinates,
  required bool isMine,
  required bool viewerHasActiveHelpOffer,
  required bool viewerIsRoomParticipant,
  required bool viewerHasForwardEdge,
  required String? forwardedById,
  required String? forwardedByName,
  FieldAdmittedHelpers? admittedHelpers,
  required int helpOfferCount,
  required int coverSource,
  String? pinState,
  String? startAt,
  String? endAt,
  String? deadlineDate,
  String? lastActivityAt,
  String? addressLabel,
  ImageModelV2? coverThumb,
  GImageModelV2? coverImage,
  String? heroIconId,
  String? heroColorId,
  String? parentBeaconId,
  bool hasUnread = false,
}) => ConstellationRequest(
  id: id,
  pinState: pinState,
  authorId: authorId,
  title: title,
  status: status,
  startAt: startAt == null ? null : DateTime.parse(startAt),
  endAt: endAt == null ? null : DateTime.parse(endAt),
  deadlineDate: deadlineDate == null
      ? null
      : parseStrictUtcCalendarDateString(deadlineDate),
  lastActivityAt: lastActivityAt == null
      ? null
      : DateTime.parse(lastActivityAt),
  addressLabel: addressLabel,
  hasCoordinates: hasCoordinates,
  isMine: isMine,
  viewerHasActiveHelpOffer: viewerHasActiveHelpOffer,
  viewerIsRoomParticipant: viewerIsRoomParticipant,
  viewerHasForwardEdge: viewerHasForwardEdge,
  forwardedBy: switch ((forwardedById, forwardedByName)) {
    (final String id, final displayName) => (id: id, displayName: displayName),
    (null, null) => null,
    _ => throw const FormatException('Missing incoming-forward sender id'),
  },
  admittedHelpers: admittedHelpers,
  helpOfferCount: helpOfferCount,
  coverSource: BeaconCoverSource.fromWireOrPhoto(coverSource),
  coverThumb: coverThumb?.asEntity,
  coverImage: coverImage == null ? null : ImageModelV2(coverImage).asEntity,
  heroIcon: _coverIconFromWire(heroIconId),
  heroColor: _coverColorFromWire(heroColorId),
  parentBeaconId: parentBeaconId,
  hasUnread: hasUnread,
);

ConstellationRequest _mapFieldFetchRequest(
  GConstellationFieldFetchData_constellationField_requests request,
) => _mapRequestFields(
  id: request.id,
  pinState: request.pinState,
  authorId: request.authorId,
  title: request.title,
  status: request.status,
  startAt: request.startAt,
  endAt: request.endAt,
  deadlineDate: request.deadlineDate,
  lastActivityAt: request.lastActivityAt,
  addressLabel: request.addressLabel,
  hasCoordinates: request.hasCoordinates,
  isMine: request.isMine,
  viewerHasActiveHelpOffer: request.viewerHasActiveHelpOffer,
  viewerIsRoomParticipant: request.viewerIsRoomParticipant,
  viewerHasForwardEdge: request.viewerHasForwardEdge,
  forwardedById: request.forwardedById,
  forwardedByName: request.forwardedByName,
  admittedHelpers: switch (request.admittedHelpers) {
    final helpers?
        when helpers.total > 0 &&
            helpers.people.isNotEmpty &&
            helpers.people.first.displayName.trim().isNotEmpty =>
      (
        first: helpers.people.first.displayName.trim(),
        second: helpers.people.elementAtOrNull(1)?.displayName.trim(),
        third: helpers.people.elementAtOrNull(2)?.displayName.trim(),
        total: helpers.total,
      ),
    _ => null,
  },
  helpOfferCount: request.helpOfferCount,
  coverSource: request.coverSource,
  coverThumb: request.coverThumb as ImageModelV2?,
  coverImage: request.coverImage,
  heroIconId: request.heroIconId,
  heroColorId: request.heroColorId,
  parentBeaconId: request.parentBeaconId,
  hasUnread: request.has_unread ?? false,
);

ConstellationRequest _mapAnchorsFetchRequest(
  GConstellationAnchorsFetchData_constellationField_requests request,
) => _mapRequestFields(
  id: request.id,
  pinState: request.pinState,
  authorId: request.authorId,
  title: request.title,
  status: request.status,
  startAt: request.startAt,
  endAt: request.endAt,
  deadlineDate: request.deadlineDate,
  lastActivityAt: request.lastActivityAt,
  addressLabel: request.addressLabel,
  hasCoordinates: request.hasCoordinates,
  isMine: request.isMine,
  viewerHasActiveHelpOffer: request.viewerHasActiveHelpOffer,
  viewerIsRoomParticipant: request.viewerIsRoomParticipant,
  viewerHasForwardEdge: request.viewerHasForwardEdge,
  forwardedById: request.forwardedById,
  forwardedByName: request.forwardedByName,
  helpOfferCount: request.helpOfferCount,
  coverSource: request.coverSource,
  coverThumb: request.coverThumb as ImageModelV2?,
  coverImage: request.coverImage,
  heroIconId: request.heroIconId,
  heroColorId: request.heroColorId,
  parentBeaconId: request.parentBeaconId,
);

// The wire projection uses the same record for both beacon kinds. Readable
// Posts come from the full snapshot's typed Post list, not the Request layer.
// A redacted pin has no Post content and remains a generic pin placeholder.
bool _isRequestOrPinPlaceholder(int? kind) => kind != BeaconKind.post.value;

ConstellationAnchorProjection _mapFieldFetchAnchorProjection(
  GConstellationFieldFetchData_constellationField_anchorProjection projection,
) => ConstellationAnchorProjection(
  revision: _parseRevision(projection.revision),
  anchors: [
    for (final anchor in projection.anchors) _mapFieldFetchAnchor(anchor),
  ],
  pinnedPeers: [
    for (final peer in projection.pinnedPeers)
      _mapPersonFields(
        id: peer.id,
        pinState: peer.pinState,
        visible: peer.visible,
        presence: peer.presence,
        temporaryBeaconId: peer.temporaryBeaconId,
        bondContexts: [
          for (final context in peer.bondContexts)
            (beaconId: context.beaconId, title: context.title),
        ],
        displayName: peer.displayName,
        handle: peer.handle,
        image: peer.image as ImageModelV2?,
        isNew: peer.isNew ?? false,
      ),
  ],
  pinnedRequests: [
    for (final request in projection.pinnedRequests)
      if (_isRequestOrPinPlaceholder(request.kind))
        _mapRequestFields(
          id: request.id,
          pinState: request.pinState,
          authorId: request.authorId,
          title: request.title,
          status: request.status,
          startAt: request.startAt,
          endAt: request.endAt,
          deadlineDate: request.deadlineDate,
          lastActivityAt: request.lastActivityAt,
          addressLabel: request.addressLabel,
          hasCoordinates: request.hasCoordinates,
          isMine: request.isMine,
          viewerHasActiveHelpOffer: request.viewerHasActiveHelpOffer,
          viewerIsRoomParticipant: request.viewerIsRoomParticipant,
          viewerHasForwardEdge: request.viewerHasForwardEdge,
          forwardedById: request.forwardedById,
          forwardedByName: request.forwardedByName,
          helpOfferCount: request.helpOfferCount,
          coverSource: request.coverSource,
          coverThumb: request.coverThumb as ImageModelV2?,
          coverImage: request.coverImage,
          heroIconId: request.heroIconId,
          heroColorId: request.heroColorId,
          parentBeaconId: request.parentBeaconId,
          hasUnread: request.has_unread ?? false,
        ),
  ],
  supportPeers: [
    for (final peer in projection.supportPeers)
      _mapPersonFields(
        id: peer.id,
        displayName: peer.displayName,
        handle: peer.handle,
        image: peer.image as ImageModelV2?,
      ),
  ],
  supportEdges: [
    for (final edge in projection.supportEdges)
      _mapEdgeFields(src: edge.src, dst: edge.dst, tier: edge.tier),
  ],
  serverFilteredBeaconIds: projection.serverFilteredBeaconIds.toList(
    growable: false,
  ),
  serverFilteredBeaconCount: projection.serverFilteredBeaconCount,
);

ConstellationAnchorProjection _mapAnchorsFetchAnchorProjection(
  GConstellationAnchorsFetchData_constellationField_anchorProjection projection,
) => ConstellationAnchorProjection(
  revision: _parseRevision(projection.revision),
  anchors: [
    for (final anchor in projection.anchors) _mapAnchorsFetchAnchor(anchor),
  ],
  pinnedPeers: [
    for (final peer in projection.pinnedPeers)
      _mapPersonFields(
        id: peer.id,
        pinState: peer.pinState,
        visible: peer.visible,
        displayName: peer.displayName,
        handle: peer.handle,
        image: peer.image as ImageModelV2?,
      ),
  ],
  pinnedRequests: [
    for (final request in projection.pinnedRequests)
      if (_isRequestOrPinPlaceholder(request.kind))
        _mapRequestFields(
          id: request.id,
          pinState: request.pinState,
          authorId: request.authorId,
          title: request.title,
          status: request.status,
          startAt: request.startAt,
          endAt: request.endAt,
          deadlineDate: request.deadlineDate,
          lastActivityAt: request.lastActivityAt,
          addressLabel: request.addressLabel,
          hasCoordinates: request.hasCoordinates,
          isMine: request.isMine,
          viewerHasActiveHelpOffer: request.viewerHasActiveHelpOffer,
          viewerIsRoomParticipant: request.viewerIsRoomParticipant,
          viewerHasForwardEdge: request.viewerHasForwardEdge,
          forwardedById: request.forwardedById,
          forwardedByName: request.forwardedByName,
          helpOfferCount: request.helpOfferCount,
          coverSource: request.coverSource,
          coverThumb: request.coverThumb as ImageModelV2?,
          coverImage: request.coverImage,
          heroIconId: request.heroIconId,
          heroColorId: request.heroColorId,
          parentBeaconId: request.parentBeaconId,
        ),
  ],
  supportPeers: [
    for (final peer in projection.supportPeers)
      _mapPersonFields(
        id: peer.id,
        displayName: peer.displayName,
        handle: peer.handle,
        image: peer.image as ImageModelV2?,
      ),
  ],
  supportEdges: [
    for (final edge in projection.supportEdges)
      _mapEdgeFields(src: edge.src, dst: edge.dst, tier: edge.tier),
  ],
  serverFilteredBeaconIds: projection.serverFilteredBeaconIds.toList(
    growable: false,
  ),
  serverFilteredBeaconCount: projection.serverFilteredBeaconCount,
);

ConstellationAnchor mapApplyAnchor(
  GConstellationAnchorsApplyData_constellationAnchorsApply_results_anchor
  anchor,
) => _mapWireAnchor(
  targetKind: anchor.targetKind,
  targetId: anchor.targetId,
  xUnits: anchor.xUnits,
  yUnits: anchor.yUnits,
  coordinateSpaceVersion: anchor.coordinateSpaceVersion,
  revision: anchor.revision,
  placedAt: anchor.placedAt,
);

ConstellationAnchor _mapFieldFetchAnchor(
  GConstellationFieldFetchData_constellationField_anchorProjection_anchors
  anchor,
) => _mapWireAnchor(
  targetKind: anchor.targetKind,
  targetId: anchor.targetId,
  xUnits: anchor.xUnits,
  yUnits: anchor.yUnits,
  coordinateSpaceVersion: anchor.coordinateSpaceVersion,
  revision: anchor.revision,
  placedAt: anchor.placedAt,
);

ConstellationAnchor _mapAnchorsFetchAnchor(
  GConstellationAnchorsFetchData_constellationField_anchorProjection_anchors
  anchor,
) => _mapWireAnchor(
  targetKind: anchor.targetKind,
  targetId: anchor.targetId,
  xUnits: anchor.xUnits,
  yUnits: anchor.yUnits,
  coordinateSpaceVersion: anchor.coordinateSpaceVersion,
  revision: anchor.revision,
  placedAt: anchor.placedAt,
);

ConstellationAnchor mapWireAnchor({
  required Gv2_ConstellationAnchorTargetKind targetKind,
  required String targetId,
  required double xUnits,
  required double yUnits,
  required int coordinateSpaceVersion,
  required String revision,
  required String placedAt,
}) => _mapWireAnchor(
  targetKind: targetKind,
  targetId: targetId,
  xUnits: xUnits,
  yUnits: yUnits,
  coordinateSpaceVersion: coordinateSpaceVersion,
  revision: revision,
  placedAt: placedAt,
);

ConstellationAnchor _mapWireAnchor({
  required Gv2_ConstellationAnchorTargetKind targetKind,
  required String targetId,
  required double xUnits,
  required double yUnits,
  required int coordinateSpaceVersion,
  required String revision,
  required String placedAt,
}) {
  final target = mapWireAnchorTarget(targetKind, targetId);
  final positionValidation = ConstellationAnchorPosition.validate(
    xUnits: xUnits,
    yUnits: yUnits,
    coordinateSpaceVersion: coordinateSpaceVersion,
  );
  if (positionValidation is! ConstellationAnchorPositionValid) {
    throw const FormatException('Malformed constellation anchor coordinates');
  }
  return ConstellationAnchor(
    target: target,
    position: positionValidation.position,
    revision: _parseRevision(revision),
    placedAt: DateTime.parse(placedAt),
  );
}

ConstellationAnchorRevision _parseRevision(String wire) {
  final parsed = ConstellationAnchorRevision.parseDecimalString(wire);
  if (parsed is! ConstellationAnchorRevisionParsed) {
    throw FormatException('Malformed constellation anchor revision: $wire');
  }
  return parsed.revision;
}

void _assertValidTier(int tier) {
  if (tier != 1 && tier != 2) {
    throw FormatException('Invalid constellation edge tier: $tier');
  }
}

Gv2_ConstellationProjection projectionToWire(
  ConstellationProjection projection,
) => switch (projection) {
  ConstellationProjection.full => Gv2_ConstellationProjection.FULL,
  ConstellationProjection.anchors => Gv2_ConstellationProjection.ANCHORS,
};

Gv2_ConstellationAnchorTargetKind targetKindToWire(
  ConstellationAnchorTargetKind kind,
) => Gv2_ConstellationAnchorTargetKind.valueOf(kind.wireValue);

ConstellationAnchorTarget mapWireAnchorTarget(
  Gv2_ConstellationAnchorTargetKind kind,
  String id,
) =>
    ConstellationAnchorTarget.tryFromWire(kindWire: kind.name, targetId: id) ??
    (throw FormatException(
      'Malformed constellation anchor target kind: ${kind.name}',
    ));
