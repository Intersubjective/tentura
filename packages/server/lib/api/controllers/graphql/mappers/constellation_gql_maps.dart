import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_root/domain/deadline_date.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/port/constellation_field_events_port.dart';

import 'gql_public_user_maps.dart';
import 'gql_v2_dto_maps.dart' show beaconHierarchyOwnerSummaryToGqlMap;

Map<String, Object> phantomTieToGqlMap(PhantomTie tie, {bool isMine = true}) =>
    {
      'isMine': isMine,
      'id': tie.id,
      'fromId': tie.fromId,
      'toId': tie.toId,
      'kind': tie.kind.value,
    };

Map<String, dynamic> constellationFieldToGqlMap(
  ConstellationFieldSnapshot snapshot, {
  String? viewerId,
}) => {
  'loadedAt': snapshot.loadedAt.toIso8601String(),
  'context': snapshot.context,
  'peers': snapshot.peers.map(_peerToGqlMap).toList(growable: false),
  'edges': snapshot.edges.map(_edgeToGqlMap).toList(growable: false),
  'requests': [
    for (final request in snapshot.requests)
      {
        ..._requestToGqlMap(request),
        'admittedHelpers': switch (snapshot.admittedHelpers[request.id]) {
          final helpers? when !request.isPlaceholder => {
            'total': helpers.total,
            'people': helpers.people
                .map(beaconHierarchyOwnerSummaryToGqlMap)
                .toList(growable: false),
          },
          _ => null,
        },
      },
  ],
  'peersCapped': snapshot.peersCapped,
  'requestsCapped': snapshot.requestsCapped,
  'directContactIds': List<String>.from(
    snapshot.directContactIds,
    growable: false,
  ),
  'linkHints': [
    for (final hint in snapshot.linkHints)
      {'phantomId': hint.phantomId, 'userId': hint.userId},
  ],
  'phantoms': [
    for (final phantom in snapshot.phantoms)
      {
        'id': phantom.id,
        'ownerId': viewerId,
        'displayName': phantom.displayName,
        'emails': phantom.emails,
        'phones': phantom.phones,
        'emoji': phantom.emoji,
        'hasPrivateAvatar': phantom.hasPrivateAvatar,
        'privateAvatarObjectKey': phantom.privateAvatarObjectKey,
        'ownTagIds': phantom.ownTagIds,
        'pinState': phantom.pinState?.name,
        'inviteState': phantom.inviteState.name,
        'inviteCreatedAt': phantom.inviteCreatedAt?.toIso8601String(),
        'createdAt': phantom.createdAt.toIso8601String(),
        'removalRequested': phantom.removalRequested,
        'pendingLinkUserId': phantom.pendingLinkUserId,
        'removalRequests': [
          for (final request in phantom.removalRequests)
            {
              'askerId': request.askerId,
              'askerDisplayName': request.askerDisplayName,
            },
        ],
      },
  ],
  'foreignPhantoms': [
    for (final phantom in snapshot.foreignPhantoms)
      {
        'id': phantom.id,
        'displayName': phantom.displayName,
        'attribution': {
          'visibleOwners': [
            {
              'id': phantom.ownerId,
              'displayName': phantom.ownerDisplayName,
            },
          ],
          // Each entry has one owner, whose visibility was checked on read.
          'otherOwnerCount': 0,
        },
      },
  ],
  'ties': [
    for (final tie in snapshot.ties)
      phantomTieToGqlMap(tie, isMine: snapshot.ownTieIds.contains(tie.id)),
  ],
  'posts': snapshot.posts.map(_postToGqlMap).toList(growable: false),
  'memberWebs': snapshot.memberWebs
      .map(constellationMemberWebToGqlMap)
      .toList(growable: false),
  'anchorProjection': constellationAnchorProjectionToGqlMap(
    snapshot.anchorProjection,
  ),
};

Map<String, dynamic> constellationAnchorProjectionToGqlMap(
  ConstellationAnchorProjection projection,
) => {
  'revision': projection.revision.toDecimalString(),
  'anchors': projection.anchors
      .map(constellationAnchorToGqlMap)
      .toList(growable: false),
  'pinnedPeers': projection.pinnedPeers
      .map(_peerToGqlMap)
      .toList(growable: false),
  'pinnedRequests': projection.pinnedRequests
      .map(_requestToGqlMap)
      .toList(growable: false),
  'supportPeers': projection.supportPeers
      .map(_peerToGqlMap)
      .toList(growable: false),
  'supportEdges': projection.supportEdges
      .map(_edgeToGqlMap)
      .toList(growable: false),
  'serverFilteredBeaconIds': List<String>.from(
    projection.serverFilteredBeaconIds,
    growable: false,
  ),
  'serverFilteredBeaconCount': projection.serverFilteredBeaconCount,
};

Map<String, dynamic> constellationAnchorToGqlMap(ConstellationAnchor anchor) =>
    {
      'targetKind': anchor.target.kind.wireValue,
      'targetId': anchor.target.id,
      'xUnits': anchor.position.xUnits,
      'yUnits': anchor.position.yUnits,
      'coordinateSpaceVersion': anchor.position.coordinateSpaceVersion,
      'revision': anchor.revision.toDecimalString(),
      'placedAt': anchor.placedAt.toIso8601String(),
    };

Map<String, dynamic> constellationAnchorsApplyResultToGqlMap(
  AnchorApplyBatchResult result,
) => {
  'beforeRevision': result.beforeRevision.toDecimalString(),
  'afterRevision': result.afterRevision.toDecimalString(),
  'results': result.results
      .map(
        (r) => {
          'clientOpId': r.clientOpId,
          'status': r.status.wireValue,
          'reason': r.reason,
          'resultingTargetRevision': r.resultingTargetRevision
              ?.toDecimalString(),
          'anchor': r.anchor == null
              ? null
              : constellationAnchorToGqlMap(r.anchor!),
          'replayed': r.replayed,
        },
      )
      .toList(growable: false),
};

Map<String, dynamic> constellationAnchorsResetResultToGqlMap(
  AnchorResetResult result,
) => {
  'beforeRevision': result.beforeRevision.toDecimalString(),
  'afterRevision': result.afterRevision.toDecimalString(),
  'clearedCount': result.clearedCount,
  'replayed': result.replayed,
};

Map<String, dynamic> _peerToGqlMap(ConstellationPeerRecord peer) => {
  'id': peer.id,
  'mergedPhantomId': peer.mergedPhantom?.id,
  if (peer.pinState != kConstellationPinStateTombstone) ...{
    'removalRequested': peer.mergedPhantom?.removalRequested ?? false,
    'hasPrivateAvatar': peer.privateAvatarObjectKey != null,
    'privateAvatarObjectKey': peer.privateAvatarObjectKey,
  },
  'pinState': peer.pinState,
  'visible': peer.visible,
  'contactOnly': peer.contactOnly,
  'autoTagKinds': peer.pinState == kConstellationPinStateTombstone
      ? null
      : _fieldTagKinds(peer.autoTagKinds),
  'isNew': peer.pinState == kConstellationPinStateTombstone ? null : peer.isNew,
  'presence': peer.presence.name,
  'temporaryBeaconId': peer.temporaryBeaconId,
  'bondContexts': [
    for (final c in peer.bondContexts)
      {'beaconId': c.beaconId, 'title': c.title},
  ],
  'displayName': peer.displayName,
  'handle': peer.handle,
  'image': peer.image == null ? null : imagePublicToGqlMap(peer.image!),
};

// People groups mutual contacts separately. The Field chips overlap, just
// as they do when a viewer relation changes while the Field is open.
List<int> _fieldTagKinds(List<int> kinds) {
  if (!kinds.contains(PersonAutoTagKind.mutualContact.smallintValue)) {
    return kinds;
  }
  return {
    ...kinds,
    PersonAutoTagKind.iTrust.smallintValue,
    PersonAutoTagKind.trustsMe.smallintValue,
  }.toList()..sort();
}

Map<String, dynamic> _edgeToGqlMap(ConstellationEdgeRecord edge) => {
  'src': edge.src,
  'dst': edge.dst,
  'tier': edge.tier,
};

Map<String, dynamic> _requestToGqlMap(ConstellationRequestRecord request) => {
  // Empty non-null defaults keep existing Ferry clients parseable. Always
  // construct the identity-only form before serializing an inaccessible pin.
  ..._liveRequestToGqlMap(
    request.isPlaceholder
        ? ConstellationRequestRecord.placeholder(
            request.id,
            pinState: request.pinState,
          )
        : request,
  ),
  if (request.pinState != null) 'pinState': request.pinState,
};

Map<String, dynamic> constellationActivityToGqlMap({
  required DateTime asOf,
  required List<ConstellationActivityEvent> events,
}) => {
  'asOf': asOf.toIso8601String(),
  'events': [
    for (final event in events)
      {
        'personId': event.personId,
        'beaconId': event.beaconId,
        'slot': event.slot.toIso8601String(),
      },
  ],
};

/// One live Request row, as the field's `requests` list carries it.
Map<String, dynamic> constellationRequestToGqlMap(
  ConstellationRequestRecord request,
) => _liveRequestToGqlMap(request);

Map<String, dynamic> _liveRequestToGqlMap(ConstellationRequestRecord request) =>
    {
      'id': request.id,
      'authorId': request.authorId,
      'title': request.title,
      'status': request.status,
      'lastActivityAt': request.lastActivityAt?.toUtc().toIso8601String(),
      'startAt': request.startAt?.toIso8601String(),
      'endAt': request.endAt?.toIso8601String(),
      'deadlineDate': switch (request.deadlineDate) {
        final date? => calendarDateToWire(date),
        null => null,
      },
      'addressLabel': request.addressLabel,
      'hasCoordinates': request.hasCoordinates,
      'isMine': request.isMine,
      'viewerHasActiveHelpOffer': request.viewerHasActiveHelpOffer,
      'viewerIsRoomParticipant': request.viewerIsRoomParticipant,
      'viewerHasForwardEdge': request.viewerHasForwardEdge,
      'forwardedById': request.forwardedBy?.id,
      'forwardedByName': request.forwardedBy?.displayName,
      'helpOfferCount': request.helpOfferCount,
      'pendingHelpOfferUserIds': request.pendingHelpOfferUserIds,
      'kind': request.kind,
      'has_unread': request.isPlaceholder ? null : request.hasUnread,
      'viewerMuted': request.viewerMuted,
      'coverSource': request.coverSource,
      'coverThumb': request.coverThumb == null
          ? null
          : imagePublicToGqlMap(request.coverThumb!),
      'coverImage': switch (request.coverImage) {
        final image? => imagePublicToGqlMap(image),
        null => null,
      },
      'heroIconId': request.heroIconId,
      'heroColorId': request.heroColorId,
      'parentBeaconId': request.parentBeaconId,
    };

Map<String, dynamic> _postToGqlMap(ConstellationPostRecord post) => {
  'id': post.id,
  'authorId': post.authorId,
  'lastActivityAt': post.lastActivityAt.toIso8601String(),
  'expiresAt': post.expiresAt?.toIso8601String(),
  'status': post.status,
  'has_unread': post.hasUnread,
  'rootExcerpt': post.rootExcerpt,
  'coverThumb': switch (post.coverThumb) {
    final image? => imagePublicToGqlMap(image),
    null => null,
  },
  'isPinned': post.isPinned,
  'hiddenReachCount': post.hiddenReachCount,
};

Map<String, dynamic> constellationMemberWebToGqlMap(
  ConstellationMemberWebRecord web,
) => {
  'beaconId': web.beaconId,
  'personId': web.personId,
  'state': web.state.name.toUpperCase(),
};

Map<String, dynamic> constellationLayoutSnapshotToGqlMap(
  ConstellationLayoutSnapshot snapshot,
) => {
  'id': snapshot.id,
  'kind': snapshot.kind.index,
  'reason': snapshot.reason.index,
  'anchorCount': snapshot.anchorCount,
  'anchors': [
    for (final a in snapshot.anchors)
      {
        'targetKind': a.targetKind.name.toUpperCase(),
        'targetId': a.targetId,
        'xUnits': a.x,
        'yUnits': a.y,
        'coordinateSpaceVersion': a.coordinateSpaceVersion,
      },
  ],
  'magnets': [
    for (final m
        in snapshot.magnets ?? const <ConstellationLayoutSnapshotMagnet>[])
      {'tagId': m.tagId, 'xUnits': m.xUnits, 'yUnits': m.yUnits},
  ],
  'createdAt': snapshot.createdAt.toIso8601String(),
};

Map<String, Object> constellationFieldEventsToGqlMap(
  ConstellationFieldEvents<ImagePublicRecord> page,
) => {
  'capped': page.capped,
  'events': page.events.map(_fieldEventToGqlMap).toList(growable: false),
};

Map<String, Object?> dashboardEventSnapshotToGqlMap(
  DashboardEventSnapshot page,
) => {
  'events': page.events.map(_fieldEventToGqlMap).toList(growable: false),
  'totalUnread': page.totalUnread,
  'openNew': page.openNew,
  'unreadRequestIds': page.unreadRequestIds.toList(growable: false),
  'selection': page.selection,
  'continuation': page.continuation,
};

Map<String, Object?> _fieldEventToGqlMap(
  ConstellationFieldEvent<ImagePublicRecord> event,
) => {
  'key': event.key,
  'type': event.type.name,
  'beaconId': event.beaconId,
  'title': event.title,
  'occurredAt': event.occurredAt.toUtc().toIso8601String(),
  'authorId': event.authorId,
  'authorName': event.authorName,
  'authorImage': switch (event.authorImage) {
    final image? => imagePublicToGqlMap(image),
    null => null,
  },
};
