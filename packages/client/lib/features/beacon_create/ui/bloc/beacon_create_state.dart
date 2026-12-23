import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_creation_context.dart';
import 'package:tentura_root/domain/entity/beacon_promotion_source.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/coordinates.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import 'post_bud_form.dart';

export 'post_bud_form.dart';

part 'beacon_create_state.freezed.dart';

/// First missing field that blocks the Publish action on create / draft flows.
enum BeaconPublishBlocker {
  title,
  description,
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class BeaconCreateState extends StateBase with _$BeaconCreateState {
  const factory BeaconCreateState({
    @Default('') String title,
    @Default('') String description,
    @Default(BeaconForwardPolicyValue.open)
    BeaconForwardPolicyValue postForwardPolicy,
    @Default(72) int postLifetimeHours,
    @Default([]) List<RoomPendingUpload> postAttachments,
    @Default('') String location,
    @Default({}) Set<String> tags,
    @Default({}) Set<String> needs,
    @Default([]) List<ImageEntity> images,
    Coordinates? coordinates,
    DateTime? startAt,
    DateTime? endAt,

    /// Selected calendar day at UTC midnight, when the author picked a date.
    DateTime? deadlineDate,

    /// Local-only cached timing values so switching timing kind doesn't destroy
    /// the user's inputs while the editor is open.
    DateTime? cachedDeadlineAt,
    DateTime? cachedDeadlineDate,
    DateTime? cachedEventStartAt,
    DateTime? cachedEventEndAt,

    /// Capability slug driving symbol identity; must be a member of [needs].
    String? primaryNeedSlug,

    /// [ImageEntity.key] of the selected cover; null when there are no images.
    String? coverKey,

    /// Cropped card thumb; separate from gallery [images].
    ImageEntity? coverThumb,

    /// Author preference between photo and symbol presentation.
    @Default(BeaconCoverSource.photo) BeaconCoverSource coverSource,

    /// Server draft beacon id when editing a draft; null otherwise.
    String? draftId,

    /// Server beacon id when editing a published (open) beacon; null otherwise.
    String? editId,
    String? lineageParentBeaconId,

    /// Title of the request a «Create from this request» copy was made from
    /// (#493); empty for any other editor.
    @Default('') String forkSourceTitle,

    /// Source facts ticked on the fork sheet (`fork_facts`); the lazy fork
    /// brings them into the copy. Empty for any other editor.
    @Default(<String>[]) List<String> forkFactIds,

    /// Facts shown in «Facts you're bringing»: the ticked source facts before
    /// the lazy fork, the draft's own facts after it and for any draft.
    @Default(<BeaconFactCard>[]) List<BeaconFactCard> broughtFacts,

    /// How many ticked facts did not arrive in the fork; 0 when all did.
    @Default(0) int factsNotBrought,
    @Default({}) Set<String> initialServerImageIds,
    @Default(false) bool canTryToPublish,

    /// True after [BeaconCreateCubit.makeLive] in this create session.
    @Default(false) bool isLive,

    /// Quiet draft persist (must not use [StateStatus.isLoading]).
    @Default(false) bool isAutosaving,
    DateTime? lastAutosavedAt,

    /// Show title/description errors after blur or Next, not on every keystroke.
    @Default(false) bool showValidationHints,

    /// Non-null when composing a nested child request (plan §3.4).
    BeaconCreationContext? creationContext,

    /// Title of the Request a new child request will belong to, for the
    /// «Child request of …» line (#735); empty outside a child composer, for
    /// a Post bud, or when the parent cannot be read.
    @Default('') String childParentTitle,

    /// Idempotent create command identity; null for restored server drafts.
    String? clientCommandId,

    /// Composer-only promotion preview; never submitted as child content.
    BeaconPromotionSource? promotionSource,

    /// Set when [BeaconChildCommandOutcome.alreadyPromoted] is returned.
    @Default(false) bool childPromotionConflict,
    String? existingPromotedChildBeaconId,

    /// Set when the parent is a Post: the form buds a Request from a Post
    /// message instead of saving a child draft (plan D1).
    PostBudForm? postBud,

    /// Whether the request may appear in others' constellation field (opt-out).
    @Default(true) bool isDiscoverable,

    @Default(StateIsSuccess()) StateStatus status,
  }) = _BeaconCreateState;

  const BeaconCreateState._();

  bool get isChildMode => creationContext != null;

  bool get isPostBud => postBud != null;

  bool get isEditMode => editId != null;

  /// A new, standalone form with nothing of the author's own in it yet, so
  /// replacing it with a copy of something else loses nothing.
  bool get isBlankNew =>
      !isLoading &&
      draftId == null &&
      editId == null &&
      creationContext == null &&
      lineageParentBeaconId == null &&
      title.isEmpty &&
      description.isEmpty &&
      images.isEmpty &&
      postAttachments.isEmpty;

  /// First missing field that blocks Save changes in the edit-request editor.
  BeaconPublishBlocker? get editSaveBlocker {
    if (!isEditMode) return null;
    final t = title.trim();
    if (t.length < kTitleMinLength || t.length > kBeaconTitleMaxLength) {
      return BeaconPublishBlocker.title;
    }
    return null;
  }

  /// First missing field that blocks Publish on create / draft flows.
  BeaconPublishBlocker? get publishBlocker {
    if (isEditMode) {
      return null;
    }
    final t = title.trim();
    if (t.length < kTitleMinLength || t.length > kBeaconTitleMaxLength) {
      return BeaconPublishBlocker.title;
    }
    final d = description.trim();
    if (d.isEmpty || d.length > kBeaconDescriptionMaxLength) {
      return BeaconPublishBlocker.description;
    }
    return null;
  }

  bool get meetsPublishFormRequirements {
    return publishBlocker == null;
  }

  /// Selected cover among [images], matched by [ImageEntity.key].
  ImageEntity? get coverImage {
    final selected = coverKey;
    if (selected == null) return null;
    for (final image in images) {
      if (image.key == selected) return image;
    }
    return null;
  }

  /// Capability behind [primaryNeedSlug] when it is still a member of [needs].
  CapabilityTag? get primaryCapability {
    final slug = primaryNeedSlug;
    if (slug == null || !needs.contains(slug)) return null;
    return CapabilityTag.fromSlug(slug);
  }

  /// Symbol presentation needs a resolvable capability to show anything.
  bool get canSelectSymbolSource => primaryCapability != null;

  /// Draft projection so the form preview goes through
  /// [Beacon.resolveIdentity] instead of re-deciding identity in the UI.
  Beacon get coverPreview => Beacon.empty.copyWith(
    title: title,
    needs: needs,
    images: images,
    primaryNeedSlug: primaryNeedSlug,
    coverImageId: coverKey,
    coverSource: coverSource,
    coverThumb: coverThumb,
  );
}
