import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/capability/capability_tag.dart';

import 'beacon_identity.dart';
import 'beacon_kind.dart';
import 'coordinates.dart';
import 'image_entity.dart';
import 'likable.dart';
import 'profile.dart';
import 'pending_help_offer.dart';
import 'scorable.dart';
import 'room_pending_upload.dart';

part 'beacon.freezed.dart';

enum CoverIcon { gear, sparkle, sun, heart, music }

enum CoverColor { blue, green, orange, purple, yellow }

@freezed
abstract class Beacon with _$Beacon implements Likable, Scorable {
  const factory Beacon({
    required DateTime createdAt,
    required DateTime updatedAt,
    @Default('') String id,
    @Default('') String title,
    @Default('') String context,
    @Default('') String description,
    @Default(false) bool isPinned,
    @Default(BeaconStatus.open) BeaconStatus status,
    DateTime? statusChangedAt,
    @Default(0) double rScore,
    @Default(0) double score,
    @Default(0) int myVote,
    @Default(Profile()) Profile author,
    @Default({}) Set<String> tags,
    @Default({}) Set<String> needs,
    @Default([]) List<ImageEntity> images,
    Coordinates? coordinates,
    String? addressLabel,
    DateTime? startAt,
    DateTime? endAt,

    /// Selected calendar day at UTC midnight, when the author picked a date.
    DateTime? deadlineDate,

    /// Rows in `beacon_help_offer` for this beacon (from GraphQL aggregate when fetched).
    @Default(0) int helpOfferCount,

    /// Active help offers with no author coordination response (list fetch aggregate).
    @Default(0) int unansweredHelpOfferCount,

    /// Active help-offer user profiles when `help_offers` relation is fetched (My Work).
    @Default([]) List<Profile> helpOfferUsers,

    /// Per-offer decision inputs from the desk read; null outside that read.
    Map<String, HelpOfferDecision>? helpOfferDecisions,

    /// Capability slug driving symbol identity; null iff [needs] is empty.
    String? primaryNeedSlug,
    CoverIcon? heroIcon,
    CoverColor? heroColor,

    /// Author-selected cover image id; null when no image is attached.
    String? coverImageId,

    /// Author preference between photo and symbol presentation.
    @Default(BeaconCoverSource.photo) BeaconCoverSource coverSource,

    /// Cropped square for card identity only; not in [images] gallery.
    ImageEntity? coverThumb,

    /// Lineage fork: immediate parent beacon id (nullable).
    String? lineageParentBeaconId,

    /// Lineage fork: root beacon id (nullable).
    String? lineageRootBeaconId,

    /// Hasura computed field: viewer may read beacon content (open / commit surfaces).
    @Default(true) bool canReadContent,

    /// Hasura computed field: viewer may see who is involved
    @Default(true) bool canReadInvolvement,

    /// Hasura computed field: viewer may list admitted helpers (level ≤ 2).
    @Default(true) bool canReadAdmittedHelpers,

    /// Hasura computed field: viewer's access level. Null only for locally
    /// built values (create flows, fixtures); every server fetch sets it.
    BeaconAccessLevel? accessLevel,

    /// Hasura computed field: bitmask of [BeaconAccessReason] values.
    @Default(0) int accessReasons,

    /// Whether the request may appear in others' constellation field (opt-out).
    @Default(true) bool isDiscoverable,

    /// Preview of admitted-helper profiles (author excluded) when fetched.
    @Default([]) List<Profile> admittedHelperUsers,

    /// Total admitted helpers (non-author); used for face-pile overflow.
    @Default(0) int admittedHelperCount,

    /// Create only: client operation id making a repeated create idempotent.
    String? clientOpId,

    /// Request (0) or Post (1).
    @Default(BeaconKind.request) BeaconKind kind,

    /// Forward policy; Posts may be closed to forwarding.
    @Default(BeaconForwardPolicyValue.open)
    BeaconForwardPolicyValue forwardPolicy,

    /// Last room activity (Posts); null when none recorded.
    DateTime? lastActivityAt,

    /// Draft settings and attachments; publication starts the chosen lifetime.
    int? postLifetimeHours,
    @Default([]) List<RoomPendingUpload> postDraftAttachments,

    /// Fixed Post publication deadline; null for Requests and drafts.
    DateTime? expiresAt,

    /// The author's first room message of a Post.
    String? postRootMessageId,

    /// Hasura computed field: viewer may forward this beacon.
    @Default(false) bool viewerCanForward,
  }) = _Beacon;

  const Beacon._();

  /// Non-closed listing (open-family, DRAFT, WRAPPING UP); profile filters and author controls.
  bool get isListed => status.isActiveSection;

  /// Viewer may open this beacon (matches server `beacon_can_read_content`).
  bool get canOpenAsViewer => canReadContent;

  bool get isRequest => kind == BeaconKind.request;

  bool isPostArchivedAt(DateTime now) =>
      kind == BeaconKind.post &&
      (status == BeaconStatus.closed ||
          BeaconPostLifetime.isExpired(
            kind: kind.value,
            status: status,
            expiresAt: expiresAt,
            now: now,
          ));

  /// Forward / invite UI for a Post must respect [isPostArchivedAt]; Requests
  /// use Hasura [viewerCanForward] only.
  bool viewerCanForwardAt(DateTime now) =>
      viewerCanForward && !isPostArchivedAt(now);

  /// Viewer may commit (offer help) when readable and beacon is open-family.
  bool get canCommitAsViewer =>
      isRequest && canReadContent && status.isOpenFamily;

  /// Non-author may offer help only when status is open-family (matches server).
  bool get allowsNewHelpOfferAsNonAuthor => isRequest && status.isOpenFamily;

  /// Help offerer may withdraw in every non-final status, Wrapping up included.
  bool get allowsWithdrawWhileHelpOffered =>
      isRequest && status.allowsCoordination;

  bool get allowsCoordination => isRequest && status.allowsCoordination;

  /// Gate for an author or steward ending a helper's participation: a
  /// Request in every non-final status, Wrapping up included (#489).
  /// Admitting new offers stays open-only. Single source for the People tab
  /// and the help offer sheet. The Request part changes nothing reachable:
  /// the server takes help offers on Requests only, and both callers need a
  /// live help offer.
  bool get allowsEndParticipation => allowsCoordination;

  /// Status and role gate for ending participation: the viewer must be the
  /// author or a steward, and the target must be neither the author nor the
  /// viewer. Callers still check that a live help offer stands behind it.
  bool canEndParticipationOf({
    required bool targetIsAuthor,
    required bool targetIsViewer,
    required bool viewerIsAuthorOrSteward,
  }) =>
      allowsEndParticipation &&
      viewerIsAuthorOrSteward &&
      !targetIsAuthor &&
      !targetIsViewer;

  bool get allowsForward => isRequest && status.allowsForward;

  bool get isFinished => status.isFinished;

  @override
  int get votes => myVote;

  @override
  double get reverseScore => rScore;

  bool get hasPicture => images.isNotEmpty;
  bool get hasNoPicture => images.isEmpty;

  /// Attached image matching [coverImageId]; null when absent or stale.
  ///
  /// Matching uses [ImageEntity.key] so an in-flight local selection resolves
  /// the same way a persisted server id does.
  ImageEntity? get coverImage {
    final selected = coverImageId;
    if (selected == null || selected.isEmpty) return null;
    for (final image in images) {
      if (image.key == selected) return image;
    }
    return null;
  }

  /// Card identity thumb when the author adjusted crop; not in [images].
  ImageEntity? get coverThumbImage => coverThumb;

  /// The only identity decision point. [allowPhoto] is false for image-error
  /// fallbacks so a broken photo degrades to symbol or neutral.
  BeaconIdentity resolveIdentity({required bool allowPhoto}) {
    if (!canReadContent) return const BeaconIdentityNeutral();

    if (allowPhoto && coverSource == BeaconCoverSource.photo) {
      final thumb = coverThumb;
      if (thumb != null) return BeaconIdentityPhoto(thumb);
      final selected = coverImage;
      if (selected != null) return BeaconIdentityPhoto(selected);
    }

    final slug = primaryNeedSlug;
    if (slug != null && needs.contains(slug)) {
      final tag = CapabilityTag.fromSlug(slug);
      if (tag != null) return BeaconIdentitySymbol(tag);
    }
    return const BeaconIdentityNeutral();
  }

  BeaconIdentity get identity => resolveIdentity(allowPhoto: true);

  /// Gallery order: valid selected cover first, then persisted order.
  List<ImageEntity> get displayImages {
    final selected = coverImage;
    if (selected == null) return images;
    return [
      selected,
      for (final image in images)
        if (image.key != selected.key) image,
    ];
  }

  /// URLs aligned index-for-index with [displayImages].
  List<String> get displayImageUrls => [
    for (final img in displayImages) urlForImage(img),
  ];

  /// Image owner comes from the image itself when known, so an image can be
  /// addressed without a fully hydrated [author] (create/edit form previews).
  String urlForImage(ImageEntity image) {
    final owner = image.authorId.isNotEmpty ? image.authorId : author.id;
    return serverImageUrl(authorId: owner, imageId: image.id);
  }

  static final empty = Beacon(
    createdAt: DateTime.fromMillisecondsSinceEpoch(0),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );
}
