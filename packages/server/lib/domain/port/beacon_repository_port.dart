import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/post_summary.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/beacon_media_state.dart';
import 'package:tentura_server/domain/entity/post_draft_attachment.dart';
import 'package:tentura_server/domain/entity/uploaded_room_attachment.dart';

abstract class BeaconRepositoryPort {
  /// Open Post conversations visible to this viewer.
  Future<List<PostSummary>> myPosts(String viewerId);

  /// The viewer's conversation row for one Post; null when the viewer is not
  /// in it (left, not admitted, or the Post is gone).
  Future<PostSummary?> postSummary({
    required String viewerId,
    required String beaconId,
  });

  /// Creates the beacon row, attaches [imageIds] in order, then sets the
  /// cover last in the same transaction (so the composite membership FK sees
  /// the attachment row first). [coverImageId] must be a member of
  /// [imageIds] when given; when null and [imageIds] is non-empty, the first
  /// image becomes cover.
  Future<BeaconEntity> createBeacon({
    required String authorId,
    required String title,
    String? description,
    String? context,
    List<String>? imageIds,
    double? latitude,
    double? longitude,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    Set<String>? tags,
    Set<String>? needs,
    int ticker = 0,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? coverImageId,
    BeaconCoverSource coverSource = BeaconCoverSource.photo,
    BeaconStatus? status,
    String? addressLabel,
    String? lineageParentBeaconId,
    String? lineageRootBeaconId,
    bool? isDiscoverable,
    BeaconKind kind = BeaconKind.request,
    BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
    String? clientOpId,
  });

  /// Creates a nested child beacon with immutable [parentBeaconId].
  ///
  /// Draft children keep [publishedAt] null; direct publication sets it.
  Future<BeaconEntity> createChildBeacon({
    required String authorId,
    required String parentBeaconId,
    required String title,
    required String description,
    required bool draft,
    String? context,
    double? latitude,
    double? longitude,
    DateTime? startAt,
    DateTime? endAt,
    Set<String>? tags,
    Set<String>? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool isDiscoverable = true,
  });

  Future<BeaconEntity> getBeaconById({
    required String beaconId,
    String? filterByUserId,
  });

  Future<BeaconEntity> updateDraftBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  });

  /// Updates an open-family or reviewOpen beacon owned by [userId].
  Future<BeaconEntity> updateBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  });

  Future<void> deleteBeaconById(String id, {required String userId});

  /// Storage keys of the files owned by [beaconId]'s copied facts, for the
  /// caller to remove after discarding the draft.
  Future<List<String>> copiedFactFileKeys(String beaconId);

  Future<List<String>> deadlineReminderCandidateIds({
    required DateTime nextUtcDayStart,
    required DateTime followingUtcDayStart,
  });
  Future<BeaconEntity?> lockOpenBeaconForDeadlineReminder({
    required String beaconId,
    required DateTime nextUtcDayStart,
    required DateTime followingUtcDayStart,
  });

  /// Ids of up to [limit] open Posts whose `expires_at` has passed, oldest
  /// expiry first.
  Future<List<String>> postExpiryDueIds({int limit = 100});

  /// Whether [beaconId] is still an open Post whose `expires_at` has passed;
  /// the caller holds the Post lock.
  Future<bool> isPostExpiryDue(String beaconId);

  /// Ids of open, warning-eligible Posts that expire within [window].
  Future<List<String>> postExpiryWarningCandidateIds({
    required Duration window,
  });

  /// Row-locks the Post if it is still a warning candidate and returns its
  /// author id, or null.
  Future<String?> lockPostForExpiryWarning({
    required String beaconId,
    required Duration window,
  });

  /// Row-lock beacon and run [fn] with the locked entity snapshot.
  Future<T> runInBeaconStateTransaction<T>({
    required String beaconId,
    required String userId,
    required Future<T> Function(BeaconEntity locked) fn,
  });

  /// Takes the Post lock sequence (see `PostLockPort`) for [beaconId]; must run
  /// inside the caller's transaction.
  Future<void> lockPostForMutation(String beaconId);

  /// Sets `beacon.forward_policy`; the caller holds the beacon row lock.
  Future<void> setForwardPolicy({
    required String beaconId,
    required BeaconForwardPolicyValue policy,
  });

  /// Persists Post draft composer text, forwarding policy and lifetime hours on
  /// an owned draft or an open Post whose root message has not committed.
  Future<void> updatePostDraft({
    required String beaconId,
    required String userId,
    required String description,
    required BeaconForwardPolicyValue forwardPolicy,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    int? lifetimeHours,
  });

  /// `beacon.post_lifetime_hours` while the Post is still a draft.
  Future<int?> postDraftLifetimeHours(String beaconId);

  /// Clears draft-only composer columns in the transaction that sets the root.
  Future<void> clearPostDraftComposerFields(String beaconId);

  /// Attachments saved on a Post draft, in the order they were added.
  Future<List<PostDraftAttachment>> postDraftAttachments(String beaconId);

  /// What the author wrote in the Post [beaconId]: its text and attachments,
  /// from the draft or, once published, from its root message.
  Future<({String body, List<UploadedRoomAttachment> attachments})> postContent(
    String beaconId,
  );

  /// Saves [upload] after the draft's last attachment; returns its id.
  Future<String> insertPostDraftAttachment({
    required String beaconId,
    required UploadedRoomAttachment upload,
  });

  /// Deletes one draft attachment; null when the draft has no such row.
  Future<PostDraftAttachment?> deletePostDraftAttachment({
    required String beaconId,
    required String attachmentId,
  });

  /// Deletes every draft attachment of [beaconId] (they moved on publish).
  Future<void> deletePostDraftAttachments(String beaconId);

  /// Restamps a just-published Post's `expires_at` to `published_at +
  /// [lifetime]` and sets `expiry_warning_eligible` once (true when [lifetime]
  /// exceeds the warning lead time); the caller holds the beacon row lock.
  Future<void> setPostLifetime({
    required String beaconId,
    required Duration lifetime,
  });

  /// Inserts the kind-5 system message announcing that [postId] was closed.
  /// The payload is `{reason}` (`PostClosedNoticeReason`), plus
  /// `{childBeaconId, title}` when the Post closed by budding into the Request
  /// [childBeaconId] ([title] is a snapshot).
  Future<void> postClosedMessage({
    required String postId,
    required String reason,
    String? childBeaconId,
    String? title,
  });

  /// Pulls an open-or-closing Post's `expires_at` back to `now()` when it is
  /// still in the future, so "when did it end" is readable from the row.
  Future<void> endPostNow(String postId);

  /// Current live invitations for the author's still-pending Post deliveries.
  Future<Map<String, String>> postPendingInviteCodes({
    required String postId,
    required String authorId,
  });

  /// The Post's current `expires_at`, or null when it has none.
  Future<DateTime?> postExpiresAt(String postId);

  /// Moves an open Post's `expires_at` to [expiresAt] without touching
  /// `expiry_warning_eligible`; the caller holds the Post lock and has checked
  /// that this only shortens the lifetime.
  Future<void> setPostExpiresAt({
    required String postId,
    required DateTime expiresAt,
  });

  /// Sets `beacon.post_root_message_id` once; a no-op when already set.
  Future<void> setPostRootMessage({
    required String beaconId,
    required String messageId,
  });

  /// Whether [userId] is an addressee (`role 6`) of [beaconId] other than its
  /// author; the caller holds the Post lock.
  Future<bool> isPostAddressee({
    required String beaconId,
    required String userId,
  });

  /// An addressee steps out: inbox row rejected (declining a pending contact
  /// edge) and `room_access` set to left.
  Future<void> leavePostAsAddressee({
    required String beaconId,
    required String userId,
  });

  /// An addressee comes back: inbox row back to watching and room access
  /// reconciled from the live forward edges.
  Future<void> returnToPostAsAddressee({
    required String beaconId,
    required String userId,
  });

  /// Atomically updates beacon status and inserts a status activity log row.
  Future<void> recordBeaconStatusTransition({
    required String beaconId,
    required BeaconStatus fromStatus,
    required BeaconStatus toStatus,
    required String reason,
    required String? actorId,
  });

  Future<void> addImage({
    required String beaconId,
    required String imageId,
    required int position,
  });

  Future<void> removeImage({
    required String beaconId,
    required String imageId,
  });

  Future<int> getImageCount(String beaconId);

  /// Count beacons created by [userId] within the trailing [window]
  /// (spam-control rate limiting; counts drafts and published rows alike).
  Future<int> countRecentByAuthor({
    required String userId,
    required Duration window,
  });

  Future<void> reorderImages({
    required String beaconId,
    required List<String> imageIds,
  });

  /// Draft → open and emit a `beaconPublished` activity event.
  Future<BeaconEntity> publishDraft({
    required String id,
    required String actorId,
  });

  /// Publishes a nested child draft: sets status/open, [publishedAt], activity.
  Future<BeaconEntity> publishChildDraft({
    required String childBeaconId,
    required String actorId,
  });

  /// Attached (position-ordered) plus this beacon's staged image ids, read
  /// under the caller's already-held row lock.
  Future<BeaconMediaSnapshot> getMediaSnapshot(String beaconId);

  /// Inserts an invisible stage row; the image is not visible to any reader
  /// until [replaceMedia] promotes it.
  Future<void> insertStage({
    required String beaconId,
    required String imageId,
  });

  /// Deletes a stage row for [imageId] (no-op if absent).
  Future<void> deleteStage({required String imageId});

  /// Reconciles attached media to exactly [imageIds] in that order (promoting
  /// any of them still in the stage table), then sets `cover_image_id` /
  /// `cover_source` last. Returns every image id whose row must now be
  /// deleted: attachments omitted from [imageIds] and stages omitted from
  /// [imageIds]. Callers enqueue GC and delete those rows in the same
  /// transaction as this call.
  Future<List<String>> replaceMedia({
    required String beaconId,
    required List<String> imageIds,
    required String? coverImageId,
    required BeaconCoverSource coverSource,
    String? coverThumbImageId,
  });

  /// Sets cover fields directly (legacy add/remove paths that do not run a
  /// full reconciliation).
  Future<void> setCover({
    required String beaconId,
    required String? coverImageId,
    required BeaconCoverSource coverSource,
  });

  /// Stage rows created at or before [olderThan], joined with their beacon's
  /// author, for the 24-hour expiry sweep.
  Future<List<BeaconStageRow>> staleStages({
    required DateTime olderThan,
    int limit = 100,
  });

  Future<int> reviewReopenCount(String beaconId);

  Future<void> incrementReviewReopenCount(String beaconId);
}
