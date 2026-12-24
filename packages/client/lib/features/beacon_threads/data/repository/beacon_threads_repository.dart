import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:built_collection/built_collection.dart';

import 'package:injectable/injectable.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/data/gql/tentura_v2_upload.dart';
import 'package:tentura/domain/contacts/contact_name_overlay.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/entity/room_typing_signal.dart';
import 'package:tentura/data/gql/_g/schema.schema.gql.dart'
    show Gv2_RoomBatonCandidateInput;
import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/data/service/remote_api_client/remote_api_client_web.dart';
import 'package:tentura/data/service/remote_api_service.dart'
    show ErrorHandler, LinkResponse, OperationRequest;
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/quoted_fact.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/domain/entity/room_message_attachment.dart';
import 'package:tentura/domain/entity/room_message_mention_span.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/realtime_sync_port.dart';

import '../../domain/use_case/room_send_outbox.dart';
import '../gql/_g/beacon_participant_list.req.gql.dart';
import '../gql/_g/beacon_room_read_watermarks.req.gql.dart';
import '../gql/_g/beacon_update_seen_by.req.gql.dart';
import '../gql/_g/beacon_threads_list.req.gql.dart';
import '../gql/_g/mark_thread_seen.req.gql.dart';
import '../gql/_g/mark_beacon_update_seen.req.gql.dart';
import '../gql/_g/room_message_mark_semantic_done.req.gql.dart';
import '../gql/_g/beacon_participant_offer_help.req.gql.dart';
import '../gql/_g/beacon_room_state_get.req.gql.dart';
import '../gql/_g/beacon_steward_promote.req.gql.dart';
import '../gql/_g/room_message_attachment_add.req.gql.dart';
import '../gql/_g/room_message_create.req.gql.dart';
import '../gql/_g/room_message_delete.req.gql.dart';
import '../gql/_g/room_message_edit.req.gql.dart';
import '../gql/_g/room_message_list.data.gql.dart';
import '../gql/_g/room_message_list.req.gql.dart';
import '../gql/_g/room_message_reaction_toggle.req.gql.dart';
import '../gql/_g/room_message_target.req.gql.dart';
import '../gql/_g/room_message_target.data.gql.dart';
import '../gql/_g/room_baton_cancel.req.gql.dart';
import '../gql/_g/room_baton_create.req.gql.dart';
import '../gql/_g/room_baton_partner_respond.req.gql.dart';
import '../gql/_g/room_baton_respond.req.gql.dart';
import '../gql/_g/room_baton_update.req.gql.dart';
import '../gql/_g/room_baton_select.req.gql.dart';
import '../gql/_g/room_poll_create.req.gql.dart';
import '../gql/_g/room_now_line_update.req.gql.dart';

import '../model/request_thread_model.dart';

@Singleton(env: [Environment.dev, Environment.prod])
class BeaconThreadsRepository {
  BeaconThreadsRepository(
    this._remoteApiService,
    RealtimeSyncPort realtimeSync,
  ) {
    _roomInvSub = realtimeSync.entityChanges
        .map(BeaconRoomInvalidation.fromRealtimeChange)
        .where((invalidation) => invalidation != null)
        .cast<BeaconRoomInvalidation>()
        .listen(_onRoomInvalidation);
  }

  static const _label = 'BeaconRoom';

  final RemoteApiClient _remoteApiService;

  late final StreamSubscription<BeaconRoomInvalidation> _roomInvSub;

  final _roomRefreshController = StreamController<String>.broadcast();

  final _roomInvalidationController =
      StreamController<BeaconRoomInvalidation>.broadcast();

  /// Beacon ids whose authoritative room state changed.
  Stream<String> get beaconRoomRefresh => _roomRefreshController.stream;

  /// Room projection invalidations adapted from the shared realtime boundary.
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _roomInvalidationController.stream;

  void _onRoomInvalidation(BeaconRoomInvalidation inv) {
    if (!_roomInvalidationController.isClosed) {
      _roomInvalidationController.add(inv);
    }
    if (_roomRefreshController.isClosed) return;
    if (inv.entityType == BeaconRoomEntityType.roomMessage ||
        inv.entityType == BeaconRoomEntityType.roomReaction ||
        inv.entityType == BeaconRoomEntityType.roomPoll ||
        inv.entityType == BeaconRoomEntityType.roomBaton ||
        inv.entityType == BeaconRoomEntityType.participant ||
        inv.entityType == BeaconRoomEntityType.factCard ||
        inv.entityType == BeaconRoomEntityType.coordinationItem ||
        inv.entityType == BeaconRoomEntityType.helpOffer) {
      _roomRefreshController.add(inv.beaconId);
    }
  }

  /// Who the server says is typing, parsed from `room_typing` socket frames
  /// (`{beacon_id, user_id, typing}`); malformed frames are dropped.
  Stream<RoomTypingSignal> get roomTypingSignals => _remoteApiService
      .webSocketMessages
      .map(_parseTypingFrame)
      .where((signal) => signal != null)
      .cast<RoomTypingSignal>();

  static RoomTypingSignal? _parseTypingFrame(Map<String, dynamic> frame) {
    if (frame['type'] != 'subscription' || frame['path'] != 'room_typing') {
      return null;
    }
    final payload = frame['payload'];
    if (payload is! Map) return null;
    final beaconId = payload['beacon_id'];
    final userId = payload['user_id'];
    final typing = payload['typing'];
    if (beaconId is! String ||
        beaconId.isEmpty ||
        userId is! String ||
        userId.isEmpty ||
        typing is! bool) {
      return null;
    }
    return RoomTypingSignal(beaconId: beaconId, userId: userId, typing: typing);
  }

  /// Tells the room's other members the viewer started (or refreshed) or
  /// stopped typing. Best effort: dropped while the socket is not signed in.
  void sendRoomTyping({required String beaconId, required bool typing}) =>
      _remoteApiService.webSocketSend(
        jsonEncode({
          'type': 'message',
          'path': 'room_typing',
          'payload': {
            'intent': typing ? 'start' : 'stop',
            'beacon_id': beaconId,
          },
        }),
      );

  /// Local echo so RoomCubit refreshes participants after actor edits
  /// (e.g. role label) when the actor is not in `realtime_beacon_recipients`.
  void notifyLocalInvalidation(BeaconRoomInvalidation inv) {
    _onRoomInvalidation(inv);
  }

  /// Parses V2 `reactorsJson`: `{ emoji: [{ id, title, hasPicture, imageId, blurHash, picHeight, picWidth }] }`.
  static Map<String, List<Profile>> parseReactorsJson(String? raw) {
    if (raw == null || raw.isEmpty) {
      return const {};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const {};
      }
      final out = <String, List<Profile>>{};
      for (final e in decoded.entries) {
        final key = e.key;
        if (key is! String) {
          continue;
        }
        final listVal = e.value;
        if (listVal is! List) {
          continue;
        }
        final profiles = <Profile>[];
        for (final item in listVal) {
          if (item is! Map) {
            continue;
          }
          final map = Map<String, Object?>.from(item);
          final id = map['id'] as String? ?? '';
          if (id.isEmpty) {
            continue;
          }
          final displayName = map['displayName'] as String? ?? '';
          final hasPicture = map['hasPicture'] as bool? ?? false;
          final imageId = map['imageId'] as String? ?? '';
          final blurHash = map['blurHash'] as String? ?? '';
          final picHeight = (map['picHeight'] as num?)?.toInt() ?? 0;
          final picWidth = (map['picWidth'] as num?)?.toInt() ?? 0;
          profiles.add(
            Profile(
              id: id,
              displayName: displayName,
              contactName: contactNameOf(id),
              image: hasPicture && imageId.isNotEmpty
                  ? ImageEntity(
                      id: imageId,
                      authorId: id,
                      blurHash: blurHash,
                      height: picHeight,
                      width: picWidth,
                    )
                  : null,
            ),
          );
        }
        if (profiles.isNotEmpty) {
          out[key] = profiles;
        }
      }
      return out;
    } on Object catch (_) {
      return const {};
    }
  }

  // DORMANT(item-threads): threadItemId filters item-thread messages; always null in production.
  // See docs/adr/0013-item-thread-plumbing-kept-dormant.md.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) async {
    final data = await _readRoomProjection(
      GRoomMessageListReq(
        (b) => b.vars
          ..beaconId = beaconId
          ..beforeIso = beforeIso
          ..threadItemId = threadItemId,
      ),
      label: 'FetchRoomMessages',
    );
    final raw = data.RoomMessageList?.toList() ?? const [];
    final sorted = [...raw]
      ..sort(
        (a, b) => DateTime.parse(a.createdAt).compareTo(
          DateTime.parse(b.createdAt),
        ),
      );
    return sorted
        .map(
          (m) => _toRoomMessageFields(
            id: m.id,
            beaconId: m.beaconId,
            authorId: m.authorId,
            body: m.body,
            createdAt: m.createdAt,
            editedAt: m.editedAt,
            viaAgent: m.viaAgent,
            authorTitle: m.authorTitle,
            authorHasPicture: m.authorHasPicture,
            authorImageId: m.authorImageId,
            authorBlurHash: m.authorBlurHash,
            authorPicHeight: m.authorPicHeight,
            authorPicWidth: m.authorPicWidth,
            reactionsJson: m.reactionsJson,
            myReaction: m.myReaction,
            reactorsJson: m.reactorsJson,
            semanticMarker: m.semanticMarker,
            systemMessageKind: m.systemMessageKind,
            linkedBlockerId: m.linkedBlockerId,
            linkedFactCardId: m.linkedFactCardId,
            linkedPollingId: m.linkedPollingId,
            promotedChildBeaconId: m.promotedChildBeaconId,
            linkedItemId: m.linkedItemId,
            linkedEventKind: m.linkedEventKind,
            linkedItemKind: m.linkedItemKind,
            linkedItemStatus: m.linkedItemStatus,
            linkedItemTitle: m.linkedItemTitle,
            linkedItemBody: m.linkedItemBody,
            linkedItemCreatorId: m.linkedItemCreatorId,
            linkedItemTargetPersonId: m.linkedItemTargetPersonId,
            linkedItemCreatedAt: m.linkedItemCreatedAt,
            linkedItemUpdatedAt: m.linkedItemUpdatedAt,
            linkedItemLinkedMessageId: m.linkedItemLinkedMessageId,
            linkedItemResolvedAt: m.linkedItemResolvedAt,
            pollDataJson: m.pollDataJson,
            batonDataJson: m.batonDataJson,
            systemPayloadJson: m.systemPayloadJson,
            attachmentsJson: m.attachmentsJson,
            mentionSpansJson: m.mentionSpansJson,
            mentions: m.mentions?.toList() ?? const [],
            threadItemId: m.threadItemId,
            replyToMessageId: m.replyToMessageId,
            replyToAuthorId: m.replyToAuthorId,
            replyToAuthorTitle: m.replyToAuthorTitle,
            replyToBodyExcerpt: m.replyToBodyExcerpt,
            replyToHasAttachments: m.replyToHasAttachments,
            quotedFact: _toQuotedFact(m.quotedFact),
          ),
        )
        .toList();
  }

  static QuotedFact? _toQuotedFact(
    GRoomMessageListData_RoomMessageList_quotedFact? q,
  ) {
    if (q == null) return null;
    return QuotedFact(
      factCardId: q.factCardId,
      seq: q.seq,
      currentSeq: q.currentSeq,
      status: q.status,
      factText: q.text,
      pinnedById: q.pinnedById,
      pinnedByTitle: q.pinnedByTitle,
      visibility: q.visibility,
      attachments: parseRoomMessageAttachmentsJson(q.attachmentsJson),
    );
  }

  /// This V2 query performs the server-side room/thread authorization check.
  /// A null result is deliberately not substituted with an arbitrary message.
  Future<RoomMessage?> fetchMessageTarget({
    required String beaconId,
    required String messageId,
  }) async {
    try {
      final r = await _remoteApiService
          .request(
            GRoomMessageTargetReq(
              (b) => b.vars
                ..beaconId = beaconId
                ..messageId = messageId,
            ),
          )
          .firstLinkResponse(label: _label);
      final target = r.dataOrThrow(label: _label).roomMessageTarget;
      return target == null ? null : _toRoomMessageTarget(target);
    } on RemoteApiException catch (error) {
      // Older servers sent this error for a missing target.
      if (error.code == '1002' &&
          error.message == 'Message is not on this request') {
        return null;
      }
      rethrow;
    }
  }

  static RoomMessage _toRoomMessageTarget(
    GRoomMessageTargetData_roomMessageTarget m,
  ) => _toRoomMessageFields(
    id: m.id,
    beaconId: m.beaconId,
    authorId: m.authorId,
    body: m.body,
    createdAt: m.createdAt,
    editedAt: m.editedAt,
    viaAgent: m.viaAgent,
    authorTitle: m.authorTitle,
    authorHasPicture: m.authorHasPicture,
    authorImageId: m.authorImageId,
    authorBlurHash: m.authorBlurHash,
    authorPicHeight: m.authorPicHeight,
    authorPicWidth: m.authorPicWidth,
    reactionsJson: m.reactionsJson,
    myReaction: m.myReaction,
    reactorsJson: m.reactorsJson,
    semanticMarker: m.semanticMarker,
    systemMessageKind: m.systemMessageKind,
    linkedBlockerId: m.linkedBlockerId,
    linkedFactCardId: m.linkedFactCardId,
    linkedPollingId: m.linkedPollingId,
    promotedChildBeaconId: m.promotedChildBeaconId,
    linkedItemId: m.linkedItemId,
    linkedEventKind: m.linkedEventKind,
    linkedItemKind: m.linkedItemKind,
    linkedItemStatus: m.linkedItemStatus,
    linkedItemTitle: m.linkedItemTitle,
    linkedItemBody: m.linkedItemBody,
    linkedItemCreatorId: m.linkedItemCreatorId,
    linkedItemTargetPersonId: m.linkedItemTargetPersonId,
    linkedItemCreatedAt: m.linkedItemCreatedAt,
    linkedItemUpdatedAt: m.linkedItemUpdatedAt,
    linkedItemLinkedMessageId: m.linkedItemLinkedMessageId,
    linkedItemResolvedAt: m.linkedItemResolvedAt,
    pollDataJson: m.pollDataJson,
    batonDataJson: m.batonDataJson,
    systemPayloadJson: m.systemPayloadJson,
    attachmentsJson: m.attachmentsJson,
    mentionSpansJson: m.mentionSpansJson,
    mentions: m.mentions?.toList() ?? const [],
    threadItemId: m.threadItemId,
    replyToMessageId: m.replyToMessageId,
    replyToAuthorId: m.replyToAuthorId,
    replyToAuthorTitle: m.replyToAuthorTitle,
    replyToBodyExcerpt: m.replyToBodyExcerpt,
    replyToHasAttachments: m.replyToHasAttachments,
  );

  static RoomMessage _toRoomMessageFields({
    required String id,
    required String beaconId,
    required String authorId,
    required String body,
    required String createdAt,
    required String? editedAt,
    required bool viaAgent,
    required String authorTitle,
    required bool authorHasPicture,
    required String authorImageId,
    required String authorBlurHash,
    required int authorPicHeight,
    required int authorPicWidth,
    required String? reactionsJson,
    required String? myReaction,
    required String? reactorsJson,
    required int? semanticMarker,
    required int? systemMessageKind,
    required String? linkedBlockerId,
    required String? linkedFactCardId,
    required String? linkedPollingId,
    required String? promotedChildBeaconId,
    required String? linkedItemId,
    required int? linkedEventKind,
    required int? linkedItemKind,
    required int? linkedItemStatus,
    required String? linkedItemTitle,
    required String? linkedItemBody,
    required String? linkedItemCreatorId,
    required String? linkedItemTargetPersonId,
    required String? linkedItemCreatedAt,
    required String? linkedItemUpdatedAt,
    required String? linkedItemLinkedMessageId,
    required String? linkedItemResolvedAt,
    required String? pollDataJson,
    required String? batonDataJson,
    required String? systemPayloadJson,
    required String attachmentsJson,
    required String mentionSpansJson,
    required List<String> mentions,
    required String? threadItemId,
    String? replyToMessageId,
    String? replyToAuthorId,
    String? replyToAuthorTitle,
    String? replyToBodyExcerpt,
    bool? replyToHasAttachments,
    QuotedFact? quotedFact,
  }) {
    final reactionCounts = <String, int>{};
    final rawJson = reactionsJson;
    if (rawJson != null && rawJson.isNotEmpty) {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        for (final e in decoded.entries) {
          final k = e.key;
          final v = e.value;
          if (k is String && v is num) {
            reactionCounts[k] = v.toInt();
          }
        }
      }
    }
    final author = Profile(
      id: authorId,
      displayName: authorTitle,
      contactName: contactNameOf(authorId),
      image: authorHasPicture && authorImageId.isNotEmpty
          ? ImageEntity(
              id: authorImageId,
              authorId: authorId,
              blurHash: authorBlurHash,
              height: authorPicHeight,
              width: authorPicWidth,
            )
          : null,
    );
    return RoomMessage(
      id: id,
      beaconId: beaconId,
      authorId: authorId,
      body: body,
      createdAt: DateTime.parse(createdAt),
      editedAt: editedAt != null ? DateTime.parse(editedAt) : null,
      viaAgent: viaAgent,
      author: author,
      reactionCounts: reactionCounts,
      myReaction: myReaction,
      reactors: BeaconThreadsRepository.parseReactorsJson(reactorsJson),
      semanticMarker: semanticMarker,
      systemMessageKind: systemMessageKind,
      linkedBlockerId: linkedBlockerId,
      linkedFactCardId: linkedFactCardId,
      linkedPollingId: linkedPollingId,
      promotedChildBeaconId: promotedChildBeaconId,
      linkedItemId: linkedItemId,
      linkedEventKind: linkedEventKind,
      linkedItemKind: linkedItemKind,
      linkedItemStatus: linkedItemStatus,
      linkedItemTitle: linkedItemTitle,
      linkedItemBody: linkedItemBody,
      linkedItemCreatorId: linkedItemCreatorId,
      linkedItemTargetPersonId: linkedItemTargetPersonId,
      linkedItemCreatedAt: linkedItemCreatedAt != null
          ? DateTime.parse(linkedItemCreatedAt)
          : null,
      linkedItemUpdatedAt: linkedItemUpdatedAt != null
          ? DateTime.parse(linkedItemUpdatedAt)
          : null,
      linkedItemLinkedMessageId: linkedItemLinkedMessageId,
      linkedItemResolvedAt: linkedItemResolvedAt != null
          ? DateTime.parse(linkedItemResolvedAt)
          : null,
      pollDataJson: pollDataJson,
      baton: RoomBatonData.tryParse(batonDataJson),
      systemPayloadJson: systemPayloadJson,
      attachments: parseRoomMessageAttachmentsJson(attachmentsJson),
      mentionSpans: parseRoomMessageMentionSpansJson(mentionSpansJson),
      mentions: mentions,
      threadItemId: threadItemId,
      replyToMessageId: replyToMessageId,
      replyToAuthorId: replyToAuthorId,
      replyToAuthorTitle: replyToAuthorTitle,
      replyToBodyExcerpt: replyToBodyExcerpt,
      replyToHasAttachments: replyToHasAttachments ?? false,
      quotedFact: quotedFact,
    );
  }

  Future<BeaconRoomState> fetchBeaconRoomState(String beaconId) async {
    final r = await _remoteApiService
        .request(GBeaconRoomStateGetReq((b) => b.vars.beaconId = beaconId))
        .firstLinkResponse(label: _label);
    final row = r.dataOrThrow(label: _label).BeaconRoomStateGet;
    return BeaconRoomState(
      beaconId: row.beaconId,
      currentLine: row.currentLine,
      currentLineRevision: row.currentLineRevision,
      openBlockerId: row.openBlockerId,
      openBlockerTitle: row.openBlockerTitle,
      lastRoomMeaningfulChange: row.lastRoomMeaningfulChange,
      updatedAt: DateTime.parse(row.updatedAt),
      updatedBy: row.updatedBy,
    );
  }

  // DORMANT(item-threads): non-general threadId marks item-thread seen watermarks.
  // See docs/adr/0013-item-thread-plumbing-kept-dormant.md.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<DateTime> markThreadSeen({
    required String beaconId,
    required String threadId,
    required DateTime readThroughAt,
  }) async {
    final readThroughIso = readThroughAt.toUtc().toIso8601String();
    final row = await _remoteApiService
        .request(
          GMarkThreadSeenReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..threadId = threadId
              ..readThroughAt = readThroughIso,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).MarkThreadSeen);
    return DateTime.parse(row.seenAt).toUtc();
  }

  /// Saves the next step on top of [baseRevision]; throws
  /// `NowLineChangedException` when the server has a newer one (#517).
  Future<BeaconRoomState> updateRoomNowLine({
    required String beaconId,
    required String text,
    required int baseRevision,
  }) async {
    final row = await _remoteApiService
        .request(
          GRoomNowLineUpdateReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..text = text
              ..baseRevision = baseRevision,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).BeaconRoomNowLineUpdate);
    return BeaconRoomState(
      beaconId: row.beaconId,
      currentLine: row.currentLine,
      currentLineRevision: row.currentLineRevision,
      openBlockerId: row.openBlockerId,
      openBlockerTitle: row.openBlockerTitle,
      lastRoomMeaningfulChange: row.lastRoomMeaningfulChange,
      updatedAt: DateTime.parse(row.updatedAt),
      updatedBy: row.updatedBy,
    );
  }

  Future<bool> markMessageSemanticDone({
    required String beaconId,
    required String messageId,
  }) async {
    final ok = await _remoteApiService
        .request(
          GRoomMessageMarkSemanticDoneReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..messageId = messageId,
          ),
        )
        .firstLinkResponse(label: _label)
        .then(
          (r) => r.dataOrThrow(label: _label).RoomMessageMarkSemanticDone,
        );
    return ok;
  }

  Future<List<RequestThread>> fetchThreads(String beaconId) async {
    final r = await _remoteApiService
        .request(
          GBeaconThreadsListReq((b) => b.vars.beaconId = beaconId),
        )
        .firstLinkResponse(label: _label);
    final rows =
        r.dataOrThrow(label: _label).beaconThreads?.toList() ?? const [];
    return rows.map((row) => RequestThreadRowModel(row).toEntity()).toList();
  }

  Future<List<RoomReadWatermark>> fetchMainRoomReadWatermarks(
    String beaconId,
  ) async {
    final r = await _remoteApiService
        .request(
          GBeaconRoomReadWatermarksReq((b) => b.vars.beaconId = beaconId),
        )
        .firstLinkResponse(label: _label);
    final rows =
        r.dataOrThrow(label: _label).BeaconRoomReadWatermarks?.toList() ??
        const [];
    return rows
        .map(
          (row) => RoomReadWatermark(
            userId: row.userId,
            lastSeenAt: DateTime.parse(row.lastSeenAt).toUtc(),
            userTitle: row.userTitle,
            userHasPicture: row.userHasPicture,
            userImageId: row.userImageId,
            userBlurHash: row.userBlurHash,
            userPicHeight: row.userPicHeight,
            userPicWidth: row.userPicWidth,
          ),
        )
        .toList();
  }

  Future<void> markBeaconUpdateSeen(String beaconId) async {
    final response = await _remoteApiService
        .request(GMarkBeaconUpdateSeenReq((b) => b.vars.beaconId = beaconId))
        .firstLinkResponse(label: _label);
    response.dataOrThrow(label: _label);
  }

  /// #766: who has seen the Request's latest next step / status update.
  /// The server answers an empty list unless the viewer may know. Each
  /// reader's `lastSeenAt` is when they opened the Request after the update.
  Future<List<RoomReadWatermark>> fetchLatestUpdateReaders(
    String beaconId,
  ) async {
    final r = await _remoteApiService
        .request(GBeaconUpdateSeenByReq((b) => b.vars.beaconId = beaconId))
        .firstLinkResponse(label: _label);
    return r
        .dataOrThrow(label: _label)
        .beaconUpdateSeenBy
        .map(
          (row) => RoomReadWatermark(
            userId: row.userId,
            lastSeenAt: DateTime.parse(row.seenAt).toUtc(),
            userTitle: row.userTitle,
            userHasPicture: row.userHasPicture,
            userImageId: row.userImageId,
            userBlurHash: row.userBlurHash,
            userPicHeight: row.userPicHeight,
            userPicWidth: row.userPicWidth,
          ),
        )
        .toList();
  }

  Future<TData> _readRoomProjection<TData, TVars>(
    OperationRequest<TData, TVars> request, {
    required String label,
  }) async {
    try {
      final response = await _remoteApiService
          .request(request)
          .firstLinkResponse(label: label);
      return response.dataOrThrow(label: label);
    } on RemoteApiRetryLaterException catch (error, stackTrace) {
      // Preserve the typed cause and the failed read for support, even when
      // a parallel room load wraps the failure again.
      Error.throwWithStackTrace(
        GraphQLException(label: label, error: error),
        stackTrace,
      );
    }
  }

  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) async {
    final data = await _readRoomProjection(
      GBeaconParticipantListReq((b) => b.vars.beaconId = beaconId),
      label: 'BeaconParticipantList',
    );
    final rows = data.BeaconParticipantList?.toList() ?? const [];
    return rows
        .map(
          (p) => BeaconParticipant(
            id: p.id,
            beaconId: p.beaconId,
            userId: p.userId,
            role: p.role,
            status: p.status,
            roomAccess: p.roomAccess,
            createdAt: DateTime.parse(p.createdAt),
            updatedAt: DateTime.parse(p.updatedAt),
            userTitle: p.userTitle,
            handle: p.userHandle ?? '',
            userHasPicture: p.userHasPicture,
            userPicHeight: p.userPicHeight,
            userPicWidth: p.userPicWidth,
            userBlurHash: p.userBlurHash,
            userImageId: p.userImageId,
            offerNote: p.offerNote ?? '',
            nextMoveText: p.nextMoveText,
            nextMoveStatus: p.nextMoveStatus,
            nextMoveSource: p.nextMoveSource,
            linkedMessageId: p.linkedMessageId,
            helpType: p.helpType,
            roleLabel: p.roleLabel,
            broughtById: p.broughtById,
            broughtByName: p.broughtBy?.displayName,
            broughtHow: p.broughtHow,
            lastSeenRoomAt:
                p.lastSeenRoomAt == null || p.lastSeenRoomAt!.isEmpty
                ? null
                : DateTime.parse(p.lastSeenRoomAt!),
            opened: p.opened,
          ),
        )
        .toList();
  }

  // DORMANT(item-threads): threadItemId targets item-thread scope; always null in production.
  // See docs/adr/0013-item-thread-plumbing-kept-dormant.md.
  // Rooms are General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is always NULL for new rows. Do not design for this path. See #192.
  Future<String> createMessage({
    required String beaconId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    RoomPendingUpload? firstAttachment,
    List<String> explicitMentionUserIds = const [],
    List<int> explicitMentionOffsets = const [],
    List<int> explicitMentionLengths = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    String? clientMessageId,
  }) async {
    assert(
      (quotedFactCardId == null) == (quotedFactRevisionSeq == null),
      'quotedFactCardId and quotedFactRevisionSeq go together',
    );
    final multipart = firstAttachment == null
        ? null
        : TenturaV2Upload.fromPending(
            firstAttachment,
            abortTrigger: RoomSendAttempt.current?.abortTrigger,
          );
    final r = await _remoteApiService
        .request(
          GRoomMessageCreateReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..body = body
              ..replyToMessageId = replyToMessageId
              ..threadItemId = threadItemId
              ..file = multipart
              ..explicitMentionUserIds = ListBuilder(explicitMentionUserIds)
              ..explicitMentionOffsets = ListBuilder(explicitMentionOffsets)
              ..explicitMentionLengths = ListBuilder(explicitMentionLengths)
              ..quotedFactCardId = quotedFactCardId
              ..quotedFactRevisionSeq = quotedFactRevisionSeq
              ..clientMessageId = clientMessageId,
          ),
        )
        .firstLinkResponse(label: _label);
    final id = r.dataOrThrow(label: _label).RoomMessageCreate.id;
    return id;
  }

  Future<void> addMessageAttachment({
    required String beaconId,
    required String messageId,
    required RoomPendingUpload upload,
  }) async {
    final file = TenturaV2Upload.fromPending(
      upload,
      abortTrigger: RoomSendAttempt.current?.abortTrigger,
    );
    await _remoteApiService
        .request(
          GRoomMessageAttachmentAddReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..messageId = messageId
              ..file = file,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).RoomMessageAttachmentAdd);
  }

  Future<void> editMessage({
    required String beaconId,
    required String messageId,
    required String body,
  }) async {
    await _remoteApiService
        .request(
          GRoomMessageEditReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..messageId = messageId
              ..body = body,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).RoomMessageEdit);
  }

  Future<void> deleteMessage({
    required String beaconId,
    required String messageId,
  }) async {
    await _remoteApiService
        .request(
          GRoomMessageDeleteReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..messageId = messageId,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).RoomMessageDelete);
  }

  Future<Uint8List> downloadRoomAttachmentBytes(String attachmentId) =>
      _remoteApiService.fetchAuthenticatedBytes(
        Uri.parse('$kServerName$kPathRoomAttachmentDownload/$attachmentId'),
      );

  Future<bool> participantOfferHelp({
    required String beaconId,
    required String note,
  }) async {
    final ok = await _remoteApiService
        .request(
          GBeaconParticipantOfferHelpReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..body = note,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).BeaconParticipantOfferHelp);
    return ok;
  }

  Future<bool> promoteSteward({
    required String beaconId,
    required String stewardUserId,
  }) async {
    final ok = await _remoteApiService
        .request(
          GBeaconStewardPromoteReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..stewardUserId = stewardUserId,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).BeaconStewardPromote);
    return ok;
  }

  Future<bool> toggleReaction({
    required String beaconId,
    required String messageId,
    required String emoji,
  }) async {
    final ok = await _remoteApiService
        .request(
          GRoomMessageReactionToggleReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..messageId = messageId
              ..emoji = emoji,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).RoomMessageReactionToggle);
    return ok;
  }

  Future<void> createPoll({
    required String beaconId,
    required String question,
    required List<String> variants,
    String pollType = 'single',
    bool isAnonymous = true,
    bool allowRevote = true,
  }) async {
    await _remoteApiService
        .request(
          GRoomPollCreateReq(
            (b) => b.vars
              ..beaconId = beaconId
              ..question = question
              ..variants.replace(variants)
              ..pollType = pollType
              ..isAnonymous = isAnonymous
              ..allowRevote = allowRevote,
          ),
        )
        .firstLinkResponse(label: _label)
        .then((r) => r.dataOrThrow(label: _label).RoomPollCreate);
  }

  /// Posts a new «Who'll take it?» message in [beaconId]'s room; returns its
  /// id.
  Future<String> batonCreate({
    required String beaconId,
    required String text,
    required List<({String userId, int tier})> candidates,
    String? replyToMessageId,
  }) => _remoteApiService
      .request(
        GRoomBatonCreateReq(
          (b) => b.vars
            ..beaconId = beaconId
            ..text = text
            ..replyToMessageId = replyToMessageId
            ..candidates.replace([
              for (final c in candidates)
                Gv2_RoomBatonCandidateInput(
                  (i) => i
                    ..userId = c.userId
                    ..tier = c.tier,
                ),
            ]),
        ),
      )
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).roomBatonCreate);

  /// Records the viewer's answer; returns their updated view.
  Future<RoomBatonData?> batonRespond({
    required String batonId,
    required bool canHelp,
    String? partnerUserId,
  }) => _remoteApiService
      .request(
        GRoomBatonRespondReq(
          (b) => b.vars
            ..batonId = batonId
            ..canHelp = canHelp
            ..partnerUserId = partnerUserId,
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => RoomBatonData.tryParse(
          r.dataOrThrow(label: _label).roomBatonRespond,
        ),
      );

  /// Accept or decline a «together» invitation; returns the partner view.
  Future<RoomBatonData?> batonPartnerRespond({
    required String batonId,
    required String inviterUserId,
    required bool accept,
  }) => _remoteApiService
      .request(
        GRoomBatonPartnerRespondReq(
          (b) => b.vars
            ..batonId = batonId
            ..inviterUserId = inviterUserId
            ..accept = accept,
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => RoomBatonData.tryParse(
          r.dataOrThrow(label: _label).roomBatonPartnerRespond,
        ),
      );

  /// The author's edit of a collecting baton; returns their updated view.
  Future<RoomBatonData?> batonUpdate({
    required String batonId,
    required String text,
    required List<({String userId, int tier})> candidates,
  }) => _remoteApiService
      .request(
        GRoomBatonUpdateReq(
          (b) => b.vars
            ..batonId = batonId
            ..text = text
            ..candidates.replace([
              for (final c in candidates)
                Gv2_RoomBatonCandidateInput(
                  (i) => i
                    ..userId = c.userId
                    ..tier = c.tier,
                ),
            ]),
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => RoomBatonData.tryParse(
          r.dataOrThrow(label: _label).roomBatonUpdate,
        ),
      );

  /// Picks the taker: [userId] manually, or null to let the server choose.
  Future<RoomBatonData?> batonSelect({
    required String batonId,
    String? userId,
  }) => _remoteApiService
      .request(
        GRoomBatonSelectReq(
          (b) => b.vars
            ..batonId = batonId
            ..userId = userId,
        ),
      )
      .firstLinkResponse(label: _label)
      .then(
        (r) => RoomBatonData.tryParse(
          r.dataOrThrow(label: _label).roomBatonSelect,
        ),
      );

  Future<bool> batonCancel({required String batonId}) => _remoteApiService
      .request(GRoomBatonCancelReq((b) => b.vars.batonId = batonId))
      .firstLinkResponse(label: _label)
      .then((r) => r.dataOrThrow(label: _label).roomBatonCancel);

  @disposeMethod
  Future<void> dispose() async {
    await _roomInvSub.cancel();
    await _roomInvalidationController.close();
    await _roomRefreshController.close();
  }
}
