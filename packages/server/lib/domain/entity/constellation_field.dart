import 'package:meta/meta.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'constellation_anchor_projection.dart';
import 'gql_public/image_public_record.dart';

typedef ConstellationAdmittedHelpers = ({
  int total,
  List<BeaconHierarchyOwnerSummary> people,
});

typedef ConstellationLinkHint = ({String phantomId, String userId});

@immutable
class ConstellationFieldSnapshot {
  ConstellationFieldSnapshot({
    required this.loadedAt,
    required this.context,
    required this.peers,
    required this.edges,
    required this.requests,
    required this.peersCapped,
    required this.requestsCapped,
    this.admittedHelpers = const {},
    this.peerPopulation = 0,
    this.posts = const [],
    this.memberWebs = const [],
    this.directContactIds = const [],
    this.linkHints = const [],
    this.phantoms = const [],
    this.foreignPhantoms = const [],
    this.ties = const [],
    this.ownTieIds = const {},
    ConstellationAnchorProjection? anchorProjection,
  }) : anchorProjection =
           anchorProjection ?? ConstellationAnchorProjection.empty;

  final DateTime loadedAt;
  final String context;
  final List<ConstellationPeerRecord> peers;
  final List<ConstellationEdgeRecord> edges;
  final List<ConstellationRequestRecord> requests;

  /// Viewer-visible summaries keyed by live Request ID, never by pin.
  final Map<String, ConstellationAdmittedHelpers> admittedHelpers;
  final bool peersCapped;

  /// Distinct peers before the Field budget is applied, excluding the viewer.
  final int peerPopulation;
  final bool requestsCapped;
  final List<ConstellationPostRecord> posts;
  final List<ConstellationMemberWebRecord> memberWebs;

  /// Everyone the viewer trusts directly (positive explicit trust), with no
  /// block in either direction, in id order (#246). Each has a node in
  /// [peers]; none of them counts against [peersCapped]. Empty in an
  /// ANCHORS read.
  final List<String> directContactIds;
  final List<ConstellationLinkHint> linkHints;
  final List<PhantomRecord> phantoms;
  final List<ForeignPhantomRecord> foreignPhantoms;
  final List<PhantomTie> ties;
  final Set<String> ownTieIds;
  final ConstellationAnchorProjection anchorProjection;
}

enum PhantomPinState { pinned }

enum PhantomInviteState { none, live }

/// An active, private entry on its owner's Field.
@immutable
class PhantomRecord {
  const PhantomRecord({
    required this.id,
    required this.displayName,
    required this.emoji,
    required this.ownTagIds,
    required this.pinState,
    required this.inviteCreatedAt,
    required this.createdAt,
    this.privateAvatarObjectKey,
    this.emails = const [],
    this.phones = const [],
    this.removalRequested = false,
    this.removalRequests = const [],
    this.pendingLinkUserId,
  });

  final String id;
  final String displayName;
  final String? emoji;
  final List<String> emails;
  final List<String> phones;
  final List<String> ownTagIds;
  final PhantomPinState? pinState;
  final DateTime? inviteCreatedAt;
  final DateTime createdAt;
  final String? privateAvatarObjectKey;
  final bool removalRequested;
  final List<({String askerId, String askerDisplayName})> removalRequests;

  /// The account a pending manual link waits for.
  final String? pendingLinkUserId;

  bool get hasPrivateAvatar => privateAvatarObjectKey != null;

  PhantomInviteState get inviteState => inviteCreatedAt == null
      ? PhantomInviteState.none
      : PhantomInviteState.live;
}

/// A shared entry attributed to its visible owner.
@immutable
class ForeignPhantomRecord {
  const ForeignPhantomRecord({
    required this.id,
    required this.displayName,
    required this.ownerId,
    required this.ownerDisplayName,
  });

  final String id;
  final String displayName;
  final String ownerId;
  final String ownerDisplayName;
}

@immutable
class ConstellationPostRecord {
  const ConstellationPostRecord({
    required this.id,
    required this.authorId,
    required this.lastActivityAt,
    required this.rootExcerpt,
    required this.isPinned,
    required this.hiddenReachCount,
    required this.expiresAt,
    required this.status,
    this.hasUnread = false,
    this.coverThumb,
  });

  final String id;
  final String authorId;
  final DateTime lastActivityAt;
  final String rootExcerpt;
  final bool isPinned;
  final DateTime? expiresAt;
  final int status;
  final bool hasUnread;
  final ImagePublicRecord? coverThumb;

  /// Members of the Post outside the viewer's visible peer set.
  final int hiddenReachCount;
}

/// `inside`: the author, or an admitted member who opened the Post;
/// `forwarded`: a recipient of an active forward edge who has not opened it.
enum ConstellationMemberWebState { forwarded, inside }

@immutable
class ConstellationMemberWebRecord {
  const ConstellationMemberWebRecord({
    required this.beaconId,
    required this.personId,
    required this.state,
  });

  final String beaconId;
  final String personId;
  final ConstellationMemberWebState state;
}

/// Wire value of `pinState` for a pin whose target was deleted.
const kConstellationPinStateTombstone = 'tombstone';

/// Why a person is on the field; precedence when categories overlap is
/// `visible > bond > temporary > contactOnly > pinnedOnly`. Only
/// `contactOnly` strips content.
enum ConstellationPeerPresence {
  visible,
  bond,
  temporary,
  contactOnly,
  pinnedOnly,
}

/// A Request the viewer shares with a bond peer.
@immutable
class ConstellationBondContext {
  const ConstellationBondContext({required this.beaconId, required this.title});

  final String beaconId;
  final String title;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConstellationBondContext &&
          other.beaconId == beaconId &&
          other.title == title;

  @override
  int get hashCode => Object.hash(beaconId, title);
}

@immutable
class ConstellationPeerRecord {
  const ConstellationPeerRecord({
    required this.id,
    this.displayName,
    this.handle,
    this.image,
    this.pinState,
    this.visible = true,
    this.contactOnly = false,
    this.presence = ConstellationPeerPresence.visible,
    this.temporaryBeaconId,
    this.bondContexts = const [],
    this.ownTagIds = const [],
    this.autoTagKinds = const [],
    this.firstSeenAt,
    this.mergedPhantom,
    this.privateAvatarObjectKey,
  });

  /// Placeholder for a pinned person whose account was deleted.
  const ConstellationPeerRecord.tombstone(this.id)
    : displayName = null,
      handle = null,
      image = null,
      pinState = kConstellationPinStateTombstone,
      visible = true,
      contactOnly = false,
      presence = ConstellationPeerPresence.pinnedOnly,
      temporaryBeaconId = null,
      bondContexts = const [],
      ownTagIds = const [],
      autoTagKinds = const [],
      firstSeenAt = null,
      mergedPhantom = null,
      privateAvatarObjectKey = null;

  final String id;

  /// The snapshot owner's current linked entry and its removal status.
  final ({String id, bool removalRequested})? mergedPhantom;
  final String? privateAvatarObjectKey;
  final String? displayName;
  final String? handle;
  final ImagePublicRecord? image;

  /// Null for a live target, [kConstellationPinStateTombstone] when deleted.
  final String? pinState;

  /// False for a pinned person outside the viewer's visible peer set.
  final bool visible;

  /// A contact node without content (#246, Q5): someone the viewer trusts
  /// directly who is outside the viewer's visible peer set. The record holds
  /// identity only (id, display name, avatar; no handle), and the snapshot
  /// carries no edge of theirs but the viewer's own trust edge to them, and
  /// none of their Requests or Posts through discovery. A Post or Request of
  /// theirs appears only when the viewer can read it on its own terms (the
  /// viewer was admitted to it, or pinned it).
  final bool contactOnly;

  final ConstellationPeerPresence presence;

  /// The forwarded Request that makes this person temporarily visible.
  final String? temporaryBeaconId;

  /// Requests shared with the viewer, for a bond peer.
  final List<ConstellationBondContext> bondContexts;

  /// Ids of the viewer's own people tags on this person (never another
  /// owner's).
  final List<String> ownTagIds;

  /// Kinds of the automatic people tags the viewer has for this person.
  final List<int> autoTagKinds;

  /// The existing automatic New tag accounts for age and acknowledgement.
  bool get isNew =>
      autoTagKinds.contains(PersonAutoTagKind.newOnField.smallintValue);

  /// When the viewer first saw this person on the Field; null for people
  /// seen before first-seen tracking began, or not recorded yet.
  final DateTime? firstSeenAt;

  /// This record carrying the viewer's own Field details.
  ConstellationPeerRecord withFieldDetails({
    required List<String> ownTagIds,
    required List<int> autoTagKinds,
    required DateTime? firstSeenAt,
    ({String id, bool removalRequested})? mergedPhantom,
    String? privateAvatarObjectKey,
  }) => ConstellationPeerRecord(
    id: id,
    displayName: displayName,
    handle: handle,
    image: image,
    pinState: pinState,
    visible: visible,
    contactOnly: contactOnly,
    presence: presence,
    temporaryBeaconId: temporaryBeaconId,
    bondContexts: bondContexts,
    ownTagIds: ownTagIds,
    autoTagKinds: autoTagKinds,
    firstSeenAt: firstSeenAt,
    mergedPhantom: mergedPhantom,
    privateAvatarObjectKey: privateAvatarObjectKey,
  );

  /// This record with its field presence set.
  ConstellationPeerRecord withPresence(
    ConstellationPeerPresence presence, {
    String? temporaryBeaconId,
    List<ConstellationBondContext> bondContexts = const [],
  }) => ConstellationPeerRecord(
    id: id,
    displayName: displayName,
    handle: handle,
    image: image,
    pinState: pinState,
    visible: visible,
    contactOnly: contactOnly,
    presence: presence,
    temporaryBeaconId: temporaryBeaconId,
    bondContexts: bondContexts,
  );

  /// This record marked inside or outside the viewer's visible set; outside
  /// it, the record is identity only (no handle).
  ConstellationPeerRecord withVisible({
    required bool visible,
    String? pinState,
  }) => ConstellationPeerRecord(
    id: id,
    displayName: displayName,
    handle: visible ? handle : null,
    image: image,
    pinState: pinState ?? this.pinState,
    visible: visible,
    contactOnly: contactOnly,
    presence: presence,
    temporaryBeaconId: temporaryBeaconId,
    bondContexts: bondContexts,
  );

  /// The identity-only form of this record for a contact node (#246).
  ConstellationPeerRecord asContactOnly() => ConstellationPeerRecord(
    id: id,
    displayName: displayName,
    image: image,
    pinState: pinState,
    visible: false,
    contactOnly: true,
    presence: ConstellationPeerPresence.contactOnly,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConstellationPeerRecord &&
          other.visible == visible &&
          other.contactOnly == contactOnly &&
          other.id == id &&
          other.displayName == displayName &&
          other.handle == handle &&
          other.image == image &&
          other.pinState == pinState;

  @override
  int get hashCode => Object.hash(
    id,
    displayName,
    handle,
    image,
    pinState,
    visible,
    contactOnly,
  );
}

@immutable
class ConstellationEdgeRecord {
  const ConstellationEdgeRecord({
    required this.src,
    required this.dst,
    required this.tier,
  });

  final String src;
  final String dst;
  final int tier;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConstellationEdgeRecord &&
          other.src == src &&
          other.dst == dst &&
          other.tier == tier;

  @override
  int get hashCode => Object.hash(src, dst, tier);
}

@immutable
class ConstellationRequestRecord {
  const ConstellationRequestRecord({
    required this.id,
    required this.authorId,
    required this.title,
    required this.status,
    required this.hasCoordinates,
    required this.isMine,
    required this.viewerHasActiveHelpOffer,
    required this.viewerIsRoomParticipant,
    required this.viewerHasForwardEdge,
    required this.helpOfferCount,
    this.startAt,
    this.endAt,
    this.deadlineDate,
    this.addressLabel,
    this.forwardedBy,
    this.pendingHelpOfferUserIds = const [],
    this.kind = 0,
    this.coverSource = 0,
    this.coverThumb,
    this.coverImage,
    this.heroIconId,
    this.heroColorId,
    this.viewerParticipates,
    this.pinState,
    this.parentBeaconId,
    this.hasUnread = false,
    this.viewerMuted = false,
    this.lastActivityAt,
  });

  /// Placeholder for a pinned Request that was deleted: identity only.
  const ConstellationRequestRecord.tombstone(String id)
    : this.placeholder(id, pinState: kConstellationPinStateTombstone);

  /// Identity-only record for an inaccessible pinned Request.
  const ConstellationRequestRecord.placeholder(
    this.id, {
    required this.pinState,
  }) : authorId = '',
       title = '',
       status = 0,
       startAt = null,
       endAt = null,
       deadlineDate = null,
       addressLabel = null,
       hasCoordinates = false,
       isMine = false,
       viewerHasActiveHelpOffer = false,
       viewerIsRoomParticipant = false,
       viewerHasForwardEdge = false,
       forwardedBy = null,
       helpOfferCount = 0,
       pendingHelpOfferUserIds = const [],
       kind = 0,
       coverSource = 0,
       coverThumb = null,
       coverImage = null,
       heroIconId = null,
       heroColorId = null,
       viewerParticipates = null,
       parentBeaconId = null,
       hasUnread = false,
       viewerMuted = false,
       lastActivityAt = null;

  final String id;
  final String authorId;
  final String title;
  final int status;
  final DateTime? startAt;
  final DateTime? endAt;
  final DateTime? deadlineDate;
  final String? addressLabel;
  final bool hasCoordinates;
  final bool isMine;
  final bool viewerHasActiveHelpOffer;
  final bool viewerIsRoomParticipant;
  final bool viewerHasForwardEdge;

  /// The sender of the viewer's most recent active incoming forward.
  final ({String id, String? displayName})? forwardedBy;
  final int helpOfferCount;

  /// Offerers still waiting for the viewer's answer, oldest offer first.
  /// Filled only when the viewer is the author.
  final List<String> pendingHelpOfferUserIds;

  /// Wire: 0 = Request, 1 = Post (matches `beacon.kind`).
  final int kind;

  /// Wire: 0 = photo, 1 = symbol (matches `beacon.cover_source`).
  final int coverSource;
  final ImagePublicRecord? coverThumb;

  /// The selected gallery image, independent of any cropped thumb.
  final ImagePublicRecord? coverImage;

  /// Author-selected symbol cover (`beacon.hero_icon_id`).
  final String? heroIconId;

  /// Author-selected symbol swatch (`beacon.hero_color_id`).
  final String? heroColorId;

  /// When set (pinned batch load), full C2 participation predicate; otherwise null.
  final bool? viewerParticipates;

  /// A lifecycle badge for a readable pin or the reason for a placeholder.
  final String? pinState;

  bool get isPlaceholder => switch (pinState) {
    'noAccess' || 'deleted' || 'tombstone' || 'blockedByMe' => true,
    'unpublished' => !isMine,
    _ => false,
  };

  /// The Post this Request budded from, only when the viewer can read it.
  final String? parentBeaconId;
  final bool hasUnread;

  /// The viewer has an active mute on this item.
  final bool viewerMuted;

  /// Latest activity, falling back to publication or creation. Absent on
  /// identity-only placeholders.
  final DateTime? lastActivityAt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ConstellationRequestRecord &&
          other.id == id &&
          other.authorId == authorId &&
          other.title == title &&
          other.status == status &&
          other.startAt == startAt &&
          other.endAt == endAt &&
          other.deadlineDate == deadlineDate &&
          other.addressLabel == addressLabel &&
          other.hasCoordinates == hasCoordinates &&
          other.isMine == isMine &&
          other.viewerHasActiveHelpOffer == viewerHasActiveHelpOffer &&
          other.viewerIsRoomParticipant == viewerIsRoomParticipant &&
          other.viewerHasForwardEdge == viewerHasForwardEdge &&
          other.forwardedBy == forwardedBy &&
          other.helpOfferCount == helpOfferCount &&
          _stringListEquals(
            other.pendingHelpOfferUserIds,
            pendingHelpOfferUserIds,
          ) &&
          other.kind == kind &&
          other.coverSource == coverSource &&
          other.coverThumb == coverThumb &&
          other.coverImage == coverImage &&
          other.heroIconId == heroIconId &&
          other.heroColorId == heroColorId &&
          other.viewerParticipates == viewerParticipates &&
          other.pinState == pinState &&
          other.parentBeaconId == parentBeaconId &&
          other.hasUnread == hasUnread &&
          other.viewerMuted == viewerMuted &&
          other.lastActivityAt == lastActivityAt;

  @override
  int get hashCode => Object.hashAll([
    id,
    authorId,
    title,
    status,
    startAt,
    endAt,
    deadlineDate,
    addressLabel,
    hasCoordinates,
    isMine,
    viewerHasActiveHelpOffer,
    viewerIsRoomParticipant,
    viewerHasForwardEdge,
    forwardedBy,
    helpOfferCount,
    Object.hashAll(pendingHelpOfferUserIds),
    kind,
    coverSource,
    coverThumb,
    coverImage,
    heroIconId,
    heroColorId,
    viewerParticipates,
    pinState,
    parentBeaconId,
    hasUnread,
    viewerMuted,
    lastActivityAt,
  ]);
}

bool _stringListEquals(List<String> a, List<String> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
