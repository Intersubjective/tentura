import 'package:tentura_server/domain/entity/room_latest_activity.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/beacon_activity_event_record.dart';
import 'package:tentura_server/domain/entity/room_read_watermark_record.dart';

/// Reserves a reusable room file path through publication. If the collector
/// already claimed the path, the upload receives a fresh path instead.
abstract interface class RoomFileUploadReservationPort
    implements BeaconRoomRepositoryPort {
  Future<T> withReservedFilePath<T>(
    String key,
    Future<T> Function(String path) uploadAndPublish,
  );
}

abstract class BeaconRoomRepositoryPort {
  Future<Map<String, String>> attachmentsJsonByMessageIds(
    Iterable<String> messageIds,
  );

  Future<String?> beaconAuthorUserId(String beaconId);

  Future<int> countAttachmentsForMessage(String messageId);

  Future<int> countRoomMessagesAfter({
    required String beaconId,
    DateTime? after,
    String? excludeAuthorId,
  });

  /// Count room messages authored by [authorId] within the trailing [window]
  /// (spam-control rate limiting; spans all beacons and threads).
  Future<int> countRecentMessagesByAuthor({
    required String authorId,
    required Duration window,
  });

  /// Delete an authorized message and retire unreferenced media atomically,
  /// joining the caller's transaction when open. Post roots use their parent
  /// lifecycle.
  Future<void> deleteRoomMessage({required String messageId});

  Future<BeaconParticipantRecord?> findParticipant({
    required String beaconId,
    required String userId,
  });

  Future<BeaconRoomStateRecord?> getBeaconRoomState(String beaconId);

  /// U087 — last activity + latest member message of each Request's main
  /// room, keyed by beacon id, read in one query. Callers pass only Requests
  /// [viewerUserId] may read; ids with no room rows still get an entry with
  /// null fields. A new help offer counts as activity only when the viewer is
  /// the Request's author or a steward (the people who decide on offers).
  Future<Map<String, RoomLatestActivity>> latestRoomActivities(
    Iterable<String> beaconIds, {
    required String viewerUserId,
  });

  /// Those of [beaconIds] whose room [viewerId] may use, read in one
  /// statement. Never wider than `RoomAccessPolicy.canUseRoom`; a block with
  /// the author closes a Request's room here too. Unknown ids are left out.
  Future<Set<String>> fetchUsableRoomBeaconIds({
    required String viewerId,
    required Iterable<String> beaconIds,
  });

  /// [RoomViewerFacts] for the beacons in [beaconIds] whose content
  /// [viewerUserId] can read, keyed by beacon id, read in one query.
  Future<Map<String, RoomViewerFacts>> roomViewerFacts(
    Iterable<String> beaconIds, {
    required String viewerUserId,
  });

  /// Unread messages for Request cards, keyed by beacon id, in one query.
  /// Includes discussion and Questions the viewer may read, each with its own
  /// watermark. Posts have only discussion. Self and system lines add nothing.
  Future<Map<String, int>> unreadMainRoomMessageCounts(
    Iterable<String> beaconIds, {
    required String viewerUserId,
  });

  /// Both unread counts and the room holding the oldest unread message of each
  /// Request, read by one statement so they describe the same moment. Same room
  /// access, cursors and message rules as [unreadMainRoomMessageCounts]; every
  /// requested id is present.
  Future<Map<String, RoomUnreadSummary>> unreadRoomSummaries(
    Iterable<String> beaconIds, {
    required String viewerUserId,
  });

  /// Root labels for readable Posts, including Posts the viewer has left.
  Future<Map<String, String>> postRootExcerpts(
    Iterable<String> beaconIds, {
    required String viewerUserId,
  });

  Future<DateTime?> getMainRoomLastSeen({
    required String beaconId,
    required String userId,
  });

  Future<BeaconRoomMessageAttachmentRecord?> getRoomMessageAttachmentById(
    String attachmentId,
  );

  Future<BeaconRoomMessageRecord?> getRoomMessageById(String messageId);

  Future<BeaconRoomMessageRecord?> getRoomMessageByLinkedPollingId(
    String pollingId,
  );

  Future<Map<String, String?>> helpTypesByUserId(String beaconId);

  /// Active help-offer fields keyed by user id. Key present ⇒ active offer.
  /// [roleLabel] is never null when the key is present (`''` if unset in DB).
  Future<Map<String, ({String? helpType, String roleLabel})>>
  activeHelpOfferHintsByUserId(String beaconId);

  Future<void> insertActivityEvent({
    required String beaconId,
    required int visibility,
    required int type,
    required String actorId,
    String? targetUserId,
    String? sourceMessageId,
    String? factCardId,
    Map<String, Object?>? diff,
  });

  Future<Map<String, Object?>> insertAndEnrichPollMessage({
    required String beaconId,
    required String authorId,
    required String linkedPollingId,
    required String viewerUserId,
  });

  Future<Map<String, Object?>?> roomMessageTarget({
    required String beaconId,
    required String messageId,
    required String viewerUserId,
  });

  /// Attribute only the targeted room write: the client send key for an
  /// insert, the room ID for a poll or Baton, or the message ID for an edit.
  Future<T> withAgentMessageWrite<T>({
    required String grantId,
    required ({String id, bool isEdit}) target,
    required Future<T> Function() write,
  });

  // DORMANT(item-threads): threadItemId on room-message port methods; always null in production (General is thread_item_id IS NULL).
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<BeaconRoomMessageRecord> insertRoomMessage({
    required String beaconId,
    required String authorId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    String? linkedParticipantId,
    String? linkedPollingId,
    int? semanticMarker,
    Map<String, Object?>? systemPayload,
    List<String> mentions = const [],
    List<Map<String, Object?>> mentionSpans = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    String? clientMessageId,
  });

  /// The message [authorId] already sent with [clientMessageId] (#654).
  Future<BeaconRoomMessageRecord?> getRoomMessageByClientId({
    required String authorId,
    required String clientMessageId,
  });

  Future<void> insertRoomMessageAttachmentFile({
    required String attachmentId,
    required String messageId,
    required int position,
    required String storagePath,
    required String mime,
    required int sizeBytes,
    required String displayName,
    required String mutatingUserId,
  });

  Future<void> insertRoomMessageAttachmentImage({
    required String attachmentId,
    required String messageId,
    required int position,
    required String imageId,
    required String mime,
    required int sizeBytes,
    required String displayName,
    required String mutatingUserId,
  });

  /// Admits [offerUserId] with [authorUserId] (the confirming author, author
  /// or steward) recorded as the join actor. Runs in a mutating unit for
  /// [mutatingUserId] (default: [authorUserId]); pass the authenticated actor
  /// when it differs from the confirming author (Arch §5.3).
  Future<void> inviteOfferUserToBeaconRoom({
    required String beaconId,
    required String offerUserId,
    required String authorUserId,
    String admissionReason = 'accept',
    String? mutatingUserId,
  });

  Future<bool> isBeaconAuthor({
    required String beaconId,
    required String userId,
  });

  Future<bool> isBeaconSteward({
    required String beaconId,
    required String userId,
  });

  Future<List<MyWorkLastActivityEventRow>> latestActivityEventsByBeaconIds({
    required List<String> beaconIds,
    required String viewerUserId,
  });

  Future<DateTime?> latestMainRoomMessageCreatedAt(String beaconId);

  Future<bool> canReadContent({
    required String beaconId,
    required String viewerId,
  });

  Future<List<Map<String, Object?>>> listActivityEvents({
    required String beaconId,
    int limit = 200,
  });

  Future<List<String>> listAdmittedUserIds(String beaconId);

  Future<List<AdmittedRoomMentionParticipant>> listAdmittedMentionParticipants(
    String beaconId,
  );

  /// Discussion messages that carry an active Baton or a Poll, by message id.
  Future<List<RoomLink>> roomLinks({
    required String beaconId,
    required String viewerId,
    required RoomLinkKind kind,
    required int limit,
    String? after,
  });

  Future<List<Map<String, Object?>>> listMessageHistory({
    required String beaconId,
    required String viewerUserId,
    String? threadItemId,
    RoomMessageCursor? before,
    String? messageId,
    int limit = 50,
  });

  Future<List<Map<String, Object?>>> listMessagesEnriched({
    required String beaconId,
    required String viewerUserId,
    String? threadItemId,
    DateTime? before,
    int limit = 50,
  });

  Future<List<BeaconParticipantRecord>> listParticipants(String beaconId);

  /// [listParticipants] of each of [beaconIds], keyed by beacon id, read in
  /// one query; a Request without participants has no entry.
  Future<Map<String, List<BeaconParticipantRecord>>>
  listParticipantsByBeaconIds(Iterable<String> beaconIds);

  Future<List<String>> listStewardUserIds(String beaconId);

  Future<Map<String, DateTime>> mainRoomLastSeenByUserIds({
    required String beaconId,
    required List<String> userIds,
  });

  Future<List<RoomReadWatermarkRecord>> mainRoomReadWatermarks(String beaconId);

  /// #766: [userId] opened the Request view now (server clock). Monotonic;
  /// returns the stored time.
  Future<DateTime> markBeaconUpdateSeen({
    required String userId,
    required String beaconId,
  });

  /// #766: members who opened the Request at or after its latest next-step
  /// update, newest first. The update's author is not listed; a Request
  /// without an update has no readers.
  Future<List<RoomReadWatermarkRecord>> latestUpdateReaders(String beaconId);

  /// Records a Post recipient's first General fetch, at the newest message
  /// on the returned page. Leaves an existing watermark alone and publishes
  /// a participant update only if the recipient was not already opened.
  Future<void> recordPostFirstOpen({
    required String beaconId,
    required String userId,
    required DateTime at,
  });

  Future<DateTime> markBeaconRoomSeen({
    required String userId,
    required String beaconId,
    required String? threadItemId,
    required DateTime at,
  });

  Future<void> markRoomMessageSemanticDone({
    required String messageId,
    required String actingUserId,
  });

  Future<void> participantOfferHelp({
    required String beaconId,
    required String userId,
    required String note,
  });

  Future<List<String>> resolveMentionUserIdsForBeacon({
    required String beaconId,
    required String body,
  });

  Future<void> revokeOfferUserBeaconRoomAccess({
    required String beaconId,
    required String offerUserId,
    required String authorUserId,
  });

  /// A helper who is in the room leaves it by withdrawing: post the
  /// `participantLeft` system line (reason key + optional, trimmed note) and
  /// the matching `participantLeft` activity event linked to that line, so
  /// the others see who left and why. The caller decides who qualifies
  /// (`HelpOfferCase.withdraw`: admitted, not a Post addressee).
  /// Call before [revokeOfferUserBeaconRoomAccess] (B084).
  Future<void> recordParticipantLeft({
    required String beaconId,
    required String userId,
    required String withdrawReason,
    String note = '',
  });

  /// The author ended an admitted helper's participation: post the neutral
  /// `participantRemoved` system line (`systemPayload` carries only
  /// `removedUserId`; no actor, no reason, per U41) so the others see the
  /// helper is no longer in the request. The removal reason stays on the
  /// author-side records (`CoordinationRepositoryPort.removeFromRoom`). The
  /// caller decides who qualifies (`CoordinationCase.releaseCommitment`:
  /// admitted, once per release) (#489).
  Future<void> recordParticipantRemoved({
    required String beaconId,
    required String userId,
  });

  /// #528: locks the Request's next-step row for this transaction (creating
  /// an empty one, revision 0, if there is none yet) and returns the line as
  /// it stands, so the edit line records the serialised "before" value and
  /// the #517 revision check below runs against that same locked row.
  Future<String> lockCurrentLine(String beaconId);

  /// Writes the next step if its revision is still [baseRevision] (#517).
  /// Returns the saved row, or null when someone changed the line meanwhile
  /// (nothing is written then).
  Future<BeaconRoomStateRecord?> setBeaconRoomCurrentLine({
    required String beaconId,
    required String text,
    required String updatedBy,
    required int baseRevision,
  });

  Future<void> setBeaconSteward({
    required String beaconId,
    required String stewardUserId,
    required String authorUserId,
  });

  /// Returns whether the reaction was added (`false`: it was removed).
  Future<bool> toggleReaction({
    required String messageId,
    required String userId,
    required String emoji,
  });

  /// Claims the member's first response to a Post (`kind` 1: message, 2:
  /// reaction; [sourceId] the message or reaction id). `true` only for the
  /// winning call; `false` for the Post's author, a Request, or a member who
  /// already holds the claim.
  Future<bool> claimPostFirstResponse({
    required String beaconId,
    required String userId,
    required int kind,
    required String sourceId,
  });

  Future<void> updateMessage({
    required String messageId,
    required String newBody,
    required List<String> mentions,
    required List<Map<String, Object?>> mentionSpans,
  });

  Future<Map<String, String>> userHandlesByIds(Iterable<String> userIds);

  Future<
    Map<
      String,
      ({
        bool hasPicture,
        int picHeight,
        int picWidth,
        String blurHash,
        String imageId,
      })
    >
  >
  userPicMetaByIds(Iterable<String> userIds);

  Future<Map<String, String>> userTitlesByIds(Iterable<String> userIds);

  /// Title, handle and picture meta per user id, read together.
  Future<
    Map<
      String,
      ({
        String title,
        String handle,
        bool hasPicture,
        int picHeight,
        int picWidth,
        String blurHash,
        String imageId,
      })
    >
  >
  userProfilesByIds(Iterable<String> userIds);
}
