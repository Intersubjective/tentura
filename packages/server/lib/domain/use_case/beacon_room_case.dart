import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:tentura_server/domain/entity/beacon_fact_room_access.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/beacon_thread_record.dart';
import 'package:tentura_server/domain/entity/coordination_item_record.dart';
import 'package:tentura_server/domain/entity/questions_access.dart';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/port/beacon_fact_card_repository_port.dart';

import 'package:tentura_server/domain/port/beacon_hierarchy_repository_port.dart';
import 'package:tentura_server/domain/use_case/room_write_guard.dart';
import 'package:tentura_server/domain/use_case/room_message_rate_limit.dart';
import 'package:tentura_server/domain/policy/room_access_policy.dart';
import 'package:tentura_server/domain/policy/text_length_policy.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_lobby_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/discussion_product_policy_port.dart';
import 'package:tentura_server/domain/policy/beacon_kind_policy.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/request_change_log_port.dart';
import 'package:tentura_server/domain/port/user_block_repository_port.dart';
import 'package:tentura_server/domain/port/coordination_item_repository_port.dart';
import 'package:tentura_server/domain/port/polling_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/upload_quota_repository_port.dart';
import 'package:tentura_server/domain/entity/beacon_activity_event_record.dart';
import 'package:tentura_server/domain/entity/room_read_watermark_record.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/entity/uploaded_room_attachment.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/consts/coordination_item_consts.dart';
import 'package:tentura_server/domain/exception.dart';

import 'package:tentura_root/domain/entity/beacon_parent_reference.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/utils/infer_image_mime_from_bytes.dart';
import 'package:tentura_root/utils/attachment_mime.dart';
import 'package:tentura_root/domain/mention_span_validation.dart';

import 'package:tentura_server/domain/room/attachment_filename.dart';
import 'package:tentura_server/domain/room/room_attachment_storage_key.dart';
import 'package:tentura_server/domain/util/room_reply_excerpt.dart';
import 'package:tentura_server/utils/id.dart';
import 'package:tentura_server/utils/read_uint8_stream_with_limit.dart';
import 'package:tentura_server/domain/room/room_mention_utils.dart';
import 'package:tentura_server/domain/use_case/attention_intent_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';

import 'coordination_room_access.dart';
import '_use_case_base.dart';

export 'package:tentura_server/domain/entity/uploaded_room_attachment.dart';

/// `post_first_response.source_kind`: the claim was won by a message.
const _firstResponseByMessage = 1;

/// `post_first_response.source_kind`: the claim was won by a reaction.
const _firstResponseByReaction = 2;

/// Room coordination: admission, steward, messages (server-side rules).
// TODO(contract): tighten permissions with visibility / forward graph —
// current checks are author-or-steward or admitted-member only.
//
// `order: 3`: its optional collaborators (`BeaconCase`, `BeaconPlanCase`) are
// nullable, and injectable ignores nullable dependencies when ordering a
// same-`order` group, so only a later group (the order, not the sort) puts
// them first.
@Singleton(order: 3)
class BeaconRoomCase extends UseCaseBase {
  BeaconRoomCase(
    this._room,
    this._items,
    this._factCards,
    this._imageRepository,
    this._tasksRepository,
    this._remoteStorage,
    this._pollingRepository,
    this._uploadQuota,
    this._userBlockRepository,
    this._unitOfWork,
    this._hierarchyRepository,
    this._discussionPolicy, {
    BeaconRepositoryPort? beaconRepository,
    BeaconCase? beaconCase,
    PostLockPort? postLock,
    AttentionIntentCase? attentionIntents,
    TransactionalAttentionCase? attention,
    this._beaconPlan,
    this._lobby,
    this._changeLog,
    required super.env,
    required super.logger,
  }) : _beaconRepository = beaconRepository,
       _beaconCase = beaconCase,
       _postLock = postLock,
       _attentionIntents = attentionIntents,
       _attention = attention;

  final BeaconRepositoryPort? _beaconRepository;
  final BeaconCase? _beaconCase;

  /// #528 — the next-step line in General; nullable for test construction.
  final RequestChangeLogPort? _changeLog;
  final PostLockPort? _postLock;

  /// Request plan slices on the inbox batch (#220 §4.9); nullable for test
  /// construction.
  final BeaconPlanCase? _beaconPlan;

  /// U088 — the Request lobby (an item-thread scope); nullable for test
  /// construction, where the lobby is simply unavailable.
  final BeaconLobbyRepositoryPort? _lobby;

  /// Rejects a Post for the Request-only room mutations.
  Future<void> _requireRequest(String beaconId) async {
    final beacon = await _beaconRepository?.getBeaconById(beaconId: beaconId);
    if (beacon != null) BeaconKindPolicy.requireRequest(beacon);
  }

  final BeaconRoomRepositoryPort _room;

  final CoordinationItemRepositoryPort _items;

  final BeaconFactCardRepositoryPort _factCards;

  final AttentionIntentCase? _attentionIntents;

  final TransactionalAttentionCase? _attention;

  final ImageRepositoryPort _imageRepository;

  final TaskRepositoryPort _tasksRepository;

  final RemoteStoragePort _remoteStorage;

  final PollingRepositoryPort _pollingRepository;

  final UploadQuotaRepositoryPort _uploadQuota;

  final UserBlockRepositoryPort _userBlockRepository;

  final MutatingUnitOfWorkPort _unitOfWork;

  final BeaconHierarchyRepositoryPort _hierarchyRepository;

  final DiscussionProductPolicyPort _discussionPolicy;

  void _rejectDisabledDiscussionScope(String? threadScopeId) {
    if (!_discussionPolicy.isDiscussionScopeEnabled(
      threadScopeId: threadScopeId,
    )) {
      throw const DiscussionScopeDisabledException();
    }
  }

  /// [_rejectDisabledDiscussionScope], except that the Request's own
  /// Questions scope (internally the lobby, U088) is an enabled scope.
  Future<void> _rejectDisabledScope({
    required String beaconId,
    required String? threadScopeId,
  }) async {
    if (await _isLobbyOf(beaconId: beaconId, threadScopeId: threadScopeId)) {
      return;
    }
    _rejectDisabledDiscussionScope(threadScopeId);
  }

  Future<bool> _isLobbyOf({
    required String beaconId,
    required String? threadScopeId,
  }) async {
    final lobby = _lobby;
    final tid = threadScopeId?.trim();
    if (lobby == null || tid == null || tid.isEmpty) return false;
    return await lobby.lobbyBeaconId(tid) == beaconId;
  }

  /// Request Questions — THE access policy for one person: the server-owned
  /// `questions_access_levels` (m0254), never a Dart re-implementation.
  /// Readable Request AND addressed audience AND not banned / blocked;
  /// write only with current standing on an open Request. See
  /// `docs/features/beacon_questions.md`.
  Future<QuestionsAccess> _questionsAccess({
    required String beaconId,
    required String userId,
  }) async {
    final lobby = _lobby;
    if (lobby == null) return QuestionsAccess.none;
    final levels = await lobby.accessLevels(
      beaconId: beaconId,
      userIds: [userId],
    );
    return levels[userId] ?? QuestionsAccess.none;
  }

  /// In Questions, keeps only those of [userIds] the policy lets read it (one
  /// set query); any other scope keeps everyone. Mentions and directed
  /// notices carry the message text, so Questions text must not reach anyone
  /// outside its audience (e.g. a banned or blocked person).
  Future<Set<String>> _onlyLobbyMembersIn({
    required String beaconId,
    required String? threadScopeId,
    required Iterable<String> userIds,
  }) async {
    final ids = userIds.toSet();
    if (ids.isEmpty ||
        !await _isLobbyOf(beaconId: beaconId, threadScopeId: threadScopeId)) {
      return ids;
    }
    final levels = await _lobby!.accessLevels(
      beaconId: beaconId,
      userIds: ids,
    );
    return {
      for (final e in levels.entries)
        if (e.value.canRead) e.key,
    };
  }

  /// Request Questions — who can be @mentioned there: the whole audience the
  /// policy lets read it, minus people blocked either way with the sender.
  Future<List<AdmittedRoomMentionParticipant>> _questionsMentionCandidates({
    required String beaconId,
    required String? actorUserId,
  }) async {
    final audience = await _lobby!.audience(beaconId);
    final hidden = actorUserId == null
        ? const <String>{}
        : await _userBlockRepository.hiddenPeerIds(
            viewerId: actorUserId,
            peerIds: [for (final m in audience) m.userId],
          );
    return [
      for (final m in audience)
        if (!hidden.contains(m.userId))
          AdmittedRoomMentionParticipant(
            userId: m.userId,
            displayName: m.displayName,
            handle: m.handle,
          ),
    ];
  }

  Future<
    ({
      String lobbyId,
      String authorId,
      QuestionsAccess access,
      BeaconLobbyRepositoryPort lobby,
    })
  >
  _openQuestions({
    required String beaconId,
    required String userId,
    required bool write,
  }) async {
    final lobby = _lobby;
    await _requireRequest(beaconId);
    final access = await _questionsAccess(beaconId: beaconId, userId: userId);
    if (lobby == null || !(write ? access.canWrite : access.canRead)) {
      throw const BeaconLobbyAccessException();
    }
    final authorId = await _room.beaconAuthorUserId(beaconId);
    if (authorId == null || authorId.isEmpty) {
      throw IdNotFoundException(id: beaconId, description: 'Request not found');
    }
    final lobbyId = await lobby.ensureLobby(
      beaconId: beaconId,
      authorId: authorId,
    );
    return (lobbyId: lobbyId, authorId: authorId, access: access, lobby: lobby);
  }

  /// Request Questions — opens it for [userId] (creating the scope on first
  /// use) and says what they may do there. The author also gets the people
  /// they removed, with names.
  Future<Map<String, Object?>> beaconLobby({
    required String beaconId,
    required String userId,
  }) async {
    final (:lobbyId, :authorId, :access, :lobby) = await _openQuestions(
      beaconId: beaconId,
      userId: userId,
      write: false,
    );
    final isAuthor = authorId == userId;
    final banned = isAuthor
        ? await lobby.bannedUsers(beaconId)
        : const <QuestionsBannedUser>[];
    final lifecycleBlocks = await _lifecycleBlocksOrdinaryWrites(beaconId);
    final standing = await lobby.standingFacts(
      beaconId: beaconId,
      userId: userId,
    );
    return {
      'beaconId': beaconId,
      'lobbyId': lobbyId,
      'isAuthor': isAuthor,
      // For the header: who is reading and whether offering is still
      // possible (#657).
      'isHelper': standing.helper,
      'takesOffers': standing.takesOffers,
      // The Request author, so every reader can tell the author's answers
      // from the questions (#657). Not secret: the Request names its author.
      'authorId': authorId,
      // Read-only standing, or a closed / cancelled Request (the policy
      // already folds the lifecycle in; the lifecycle check stays as the
      // same rule the post path enforces).
      'canPost': access.canWrite && !lifecycleBlocks,
      'readOnlyReason': _questionsLimitReason(
        standing,
        access: access,
        lifecycleBlocks: lifecycleBlocks,
      ),
      'bannedUserIds': [for (final b in banned) b.userId],
      'banned': [
        for (final b in banned) {'userId': b.userId, 'title': b.displayName},
      ],
    };
  }

  /// Request Questions — whether the entry row is shown, without creating
  /// the scope. Never throws for "no access": [userId] learns only their own
  /// standing.
  Future<Map<String, Object?>> beaconLobbyAccess({
    required String beaconId,
    required String userId,
  }) async {
    final lobby = _lobby;
    final access = await _questionsAccess(beaconId: beaconId, userId: userId);
    var counts = (messageCount: 0, unreadCount: 0);
    if (lobby != null && access.canRead) {
      final lobbyId = await lobby.findLobby(beaconId);
      if (lobbyId != null) {
        counts = await lobby.countVisibleMessages(
          lobbyId: lobbyId,
          viewerId: userId,
        );
      }
    }
    final lifecycleBlocks = await _lifecycleBlocksOrdinaryWrites(beaconId);
    final standing = lobby == null
        ? const QuestionsStandingFacts()
        : await lobby.standingFacts(beaconId: beaconId, userId: userId);
    return {
      'beaconId': beaconId,
      'canRead': access.canRead,
      'canPost': access.canWrite && !lifecycleBlocks,
      'messageCount': counts.messageCount,
      'unreadCount': counts.unreadCount,
      'readOnlyReason': _questionsLimitReason(
        standing,
        access: access,
        lifecycleBlocks: lifecycleBlocks,
      ),
      // For the entry row's line: who is reading and whether offering is
      // still possible (#657). Only ever about the caller.
      'isHelper': standing.helper,
      'takesOffers': standing.takesOffers,
    };
  }

  /// Request Questions — why the caller in [facts] reads only, or cannot open it (#657):
  /// their own "Can't help", a withdrawn or declined offer, a closed Request,
  /// or the author's removal. Null when they write or no reason applies.
  /// Only ever about the caller themselves.
  String? _questionsLimitReason(
    QuestionsStandingFacts facts, {
    required QuestionsAccess access,
    required bool lifecycleBlocks,
  }) {
    if (access.canWrite && !lifecycleBlocks) return null;
    return facts
        .reasonFor(access, lifecycleBlocksWrites: lifecycleBlocks)
        ?.wire;
  }

  /// Request Questions — the author removes [bannedUserId]: they can no
  /// longer read or post there. Offering help again does not lift it.
  Future<bool> banFromLobby({
    required String beaconId,
    required String userId,
    required String bannedUserId,
  }) async {
    final lobby = await _requireLobbyAuthor(beaconId: beaconId, userId: userId);
    final target = bannedUserId.trim();
    if (target.isEmpty || target == userId) {
      throw const IdWrongException(
        description: 'The author cannot be removed from Questions',
      );
    }
    final banned = await lobby.ban(
      beaconId: beaconId,
      userId: target,
      bannedBy: userId,
    );
    if (!banned) {
      throw IdNotFoundException(id: target, description: 'User not found');
    }
    return true;
  }

  /// Request Questions — the author lets [bannedUserId] back in.
  Future<bool> unbanFromLobby({
    required String beaconId,
    required String userId,
    required String bannedUserId,
  }) async {
    final lobby = await _requireLobbyAuthor(beaconId: beaconId, userId: userId);
    await lobby.unban(beaconId: beaconId, userId: bannedUserId.trim());
    return true;
  }

  Future<BeaconLobbyRepositoryPort> _requireLobbyAuthor({
    required String beaconId,
    required String userId,
  }) async {
    final lobby = _lobby;
    await _requireRequest(beaconId);
    if (lobby == null ||
        !await _room.isBeaconAuthor(beaconId: beaconId, userId: userId)) {
      throw const UnauthorizedException(
        description: 'Only the author manages Questions',
      );
    }
    return lobby;
  }

  Future<void> _rejectOrdinaryUserWritesForLifecycle(String beaconId) =>
      _hierarchyRepository.rejectIfRoomReadOnly(beaconId);

  Future<bool> _lifecycleBlocksOrdinaryWrites(String beaconId) =>
      _hierarchyRepository.isRoomReadOnly(beaconId);

  Future<T> _translateRoomWriteError<T>(Future<T> Function() action) =>
      _hierarchyRepository.translateRoomWriteError(action);

  Future<void> _guardMessageMutation({
    required String beaconId,
    required BeaconRoomMessageRecord msg,
  }) async {
    await _rejectDisabledScope(
      beaconId: beaconId,
      threadScopeId: msg.threadItemId,
    );
    await _rejectOrdinaryUserWritesForLifecycle(beaconId);
  }

  /// A Post member admitted through somebody else's forward keeps their
  /// participant row when blocked by the author, so the room gate must deny
  /// them itself (the block half of `beacon_can_read_content`). Requests are
  /// unaffected.
  Future<bool> _isBlockedFromPost({
    required String beaconId,
    required String userId,
  }) async {
    final beacon = await _beaconRepository?.getBeaconById(beaconId: beaconId);
    if (beacon == null || beacon.kind != BeaconKind.post) return false;
    return _userBlockRepository.isBlockedPair(a: beacon.author.id, b: userId);
  }

  /// The author of the beacon when it is a Post, else `null`.
  Future<String?> _postAuthorId(String beaconId) async {
    final beacon = await _beaconRepository?.getBeaconById(beaconId: beaconId);
    return beacon != null && beacon.kind == BeaconKind.post
        ? beacon.author.id
        : null;
  }

  Future<bool> _canUseRoom({
    required String beaconId,
    required String userId,
  }) => RoomAccessPolicy.canUseRoom(
    isAuthor: () => _room.isBeaconAuthor(beaconId: beaconId, userId: userId),
    isBlockedFromPost: () =>
        _isBlockedFromPost(beaconId: beaconId, userId: userId),
    isSteward: () => _room.isBeaconSteward(beaconId: beaconId, userId: userId),
    roomAccess: () async => (await _room.findParticipant(
      beaconId: beaconId,
      userId: userId,
    ))?.roomAccess,
  );

  // DORMANT(item-threads): item-thread participant access helper.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a Request lobby (U088). See #192.
  bool _isItemParticipant(CoordinationItemRecord item, String userId) =>
      item.creatorId == userId ||
      item.targetPersonId == userId ||
      item.acceptedById == userId;

  Future<void> _rejectPlanItemThread(String threadItemId) async {
    final item = await _items.getById(threadItemId);
    if (item != null && item.kind == CoordinationItemKind.plan.smallintValue) {
      throw const IdWrongException(
        description: 'Plan items do not support item discussion threads',
      );
    }
  }

  // DORMANT(item-threads): item-thread access gate (non-room members).
  // See docs/adr/0013-item-thread-plumbing-kept-dormant.md.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a Request lobby (U088). See #192.
  ///
  /// Thread scope access for non-null [threadItemId].
  ///
  /// **Live:** when [threadItemId] is the request's Questions lobby item (kind 7,
  /// U088), delegates to `questions_access_levels` via [_questionsAccess].
  ///
  /// **Dormant:** otherwise, room members pass; non-members pass only if they
  /// are item participants ([_isItemParticipant]). Under production
  /// [DiscussionProductPolicyPort.generalOnly], non-lobby scopes never reach the
  /// participant branch. See `docs/adr/0013-item-thread-plumbing-kept-dormant.md`.
  Future<bool> _canAccessThread({
    required String beaconId,
    required String userId,
    required String threadItemId,
    bool write = false,
  }) async {
    final lobbyBeaconId = await _lobby?.lobbyBeaconId(threadItemId);
    if (lobbyBeaconId != null) {
      if (lobbyBeaconId != beaconId) return false;
      final access = await _questionsAccess(
        beaconId: beaconId,
        userId: userId,
      );
      return write ? access.canWrite : access.canRead;
    }
    if (_discussionPolicy.generalOnly) {
      return false;
    }
    if (await _canUseRoom(beaconId: beaconId, userId: userId)) {
      return true;
    }
    final item = await _items.getById(threadItemId);
    if (item == null || item.beaconId != beaconId) {
      return false;
    }
    return _isItemParticipant(item, userId);
  }

  Future<void> _rejectIfBlockedFromBeaconAuthor({
    required String beaconId,
    required String userId,
  }) async {
    final authorId = await _room.beaconAuthorUserId(beaconId);
    if (authorId == null || authorId.isEmpty) return;
    if (await _userBlockRepository.isBlockedPair(a: userId, b: authorId)) {
      throw const UnauthorizedException(
        description: 'Blocked user cannot send room messages',
      );
    }
  }

  /// [write] false is for reads keyed by a message (attachment download).
  Future<bool> _canMutateMessage({
    required String beaconId,
    required String userId,
    required BeaconRoomMessageRecord msg,
    bool write = true,
  }) async {
    final tid = msg.threadItemId;
    if (tid == null || tid.isEmpty) {
      return _canUseRoom(beaconId: beaconId, userId: userId);
    }
    await _rejectPlanItemThread(tid);
    final allowed = await _canAccessThread(
      beaconId: beaconId,
      userId: userId,
      threadItemId: tid,
      write: write,
    );
    if (!allowed) return false;
    // Questions crosses blocks: a message whose author and the viewer
    // blocked each other is hidden from the viewer, so it cannot be acted on.
    final authorId = msg.authorId;
    return authorId == null ||
        authorId == userId ||
        !await _userBlockRepository.isBlockedPair(a: userId, b: authorId);
  }

  /// Loads [messageId] (must belong to [beaconId], and to [scope] when given)
  /// and checks [userId] may mutate it; with [authorOnlyAction] the caller
  /// must also be its author (the action names the refusal: "Only the message
  /// author can …").
  Future<BeaconRoomMessageRecord> _requireMutableMessage({
    required String beaconId,
    required String messageId,
    required String userId,
    String? authorOnlyAction,
    RoomHistoryScope? scope,
  }) async {
    final msg = await _room.getRoomMessageById(messageId);
    if (msg == null || msg.beaconId != beaconId) {
      throw IdNotFoundException(
        id: messageId,
        description: 'Room message not found',
      );
    }
    if (scope != null &&
        (scope == RoomHistoryScope.discussion) != (msg.threadItemId == null)) {
      throw const UnauthorizedException(
        description: 'Wrong discussion scope',
      );
    }
    final allowed = await _canMutateMessage(
      beaconId: beaconId,
      userId: userId,
      msg: msg,
    );
    if (!allowed) {
      throw const UnauthorizedException(description: 'Room access required');
    }
    if (authorOnlyAction != null && msg.authorId != userId) {
      throw UnauthorizedException(
        description: 'Only the message author can $authorOnlyAction',
      );
    }
    return msg;
  }

  Future<({List<String> ids, List<Map<String, Object?>> spans})>
  _resolveMentions({
    required String beaconId,
    required String body,
    required List<String> explicitMentionUserIds,
    required List<int> explicitMentionOffsets,
    required List<int> explicitMentionLengths,
    List<ValidatedMentionSpan> preservedMentionSpans = const [],
    String? threadScopeId,
    String? actorUserId,
  }) async {
    final admitted =
        await _isLobbyOf(beaconId: beaconId, threadScopeId: threadScopeId)
        ? await _questionsMentionCandidates(
            beaconId: beaconId,
            actorUserId: actorUserId,
          )
        : await _room.listAdmittedMentionParticipants(beaconId);
    final byId = {
      for (final participant in admitted) participant.userId: participant,
    };
    final handles = <String, Set<String>>{};
    for (final participant in admitted) {
      final handle = participant.handle.trim().toLowerCase();
      if (handle.isNotEmpty) {
        (handles[handle] ??= {}).add(participant.userId);
      }
    }
    final regexIds = {
      for (final token in extractMentionHandleTokens(body)) ...?handles[token],
    };
    final n = min(
      kMaxExplicitMentionsPerRoomMessage,
      min(
        explicitMentionUserIds.length,
        min(explicitMentionOffsets.length, explicitMentionLengths.length),
      ),
    );
    final validated = validateExplicitMentionSpans(
      body: body,
      proposals: [
        for (var i = 0; i < n; i++)
          (
            userId: explicitMentionUserIds[i].trim(),
            offset: explicitMentionOffsets[i],
            length: explicitMentionLengths[i],
          ),
      ],
      acceptableTokensForUserId: (userId) {
        final participant = byId[userId];
        if (participant == null) return const {};
        return {
          if (participant.displayName.trim().isNotEmpty)
            '@${participant.displayName.trim()}',
          if (participant.handle.trim().isNotEmpty)
            '@${participant.handle.trim()}',
        };
      },
    );
    final admittedPreserved = [
      for (final span in preservedMentionSpans)
        if (byId.containsKey(span.userId)) span,
    ];
    final allSpans = [...admittedPreserved, ...validated];
    return (
      ids: {...regexIds, for (final span in allSpans) span.userId}.toList(),
      spans: [
        for (final span in allSpans)
          {
            'userId': span.userId,
            'offset': span.offset,
            'length': span.length,
          },
      ],
    );
  }

  /// Use the same send path as the app, resolving Questions on the server.
  Future<String> createAgentMessage({
    required String beaconId,
    required String userId,
    required RoomHistoryScope scope,
    required String body,
    required String clientMessageId,
    required String grantId,
    String? replyToMessageId,
    ({String id, int seq})? quotedFact,
    List<ExplicitMentionProposal> mentions = const [],
    List<UploadedRoomAttachment> savedAttachments = const [],
  }) async {
    if (quotedFact != null) {
      final access = await _factCards.loadRoomAccess(
        beaconId: beaconId,
        userId: userId,
      );
      if (!access.canUseRoom || access.isDraft) throw kRoomReadOnlyException;
    }
    final threadId = switch (scope) {
      RoomHistoryScope.discussion => null,
      RoomHistoryScope.questions => (await _openQuestions(
        beaconId: beaconId,
        userId: userId,
        write: true,
      )).lobbyId,
    };
    final message = await _room.withAgentMessageWrite(
      grantId: grantId,
      target: (id: clientMessageId, isEdit: false),
      write: () => createMessage(
        beaconId: beaconId,
        userId: userId,
        body: body,
        replyToMessageId: replyToMessageId,
        quotedFactCardId: quotedFact?.id,
        quotedFactRevisionSeq: quotedFact?.seq,
        threadItemId: threadId,
        clientMessageId: clientMessageId,
        savedAttachments: savedAttachments,
        explicitMentionUserIds: [for (final m in mentions) m.userId],
        explicitMentionOffsets: [for (final m in mentions) m.offset],
        explicitMentionLengths: [for (final m in mentions) m.length],
      ),
    );
    if (message['id'] case final String id) return id;
    throw StateError('Room send returned no message ID');
  }

  // DORMANT(item-threads): optional threadItemId; the only live item-thread scope is the Request lobby (U088, coordination_item kind 7). Every other item thread stays disabled.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a lobby. See #192.
  /// Persists a message. [savedAttachments] are uploads already stored and
  /// owned elsewhere (a Post draft): they are attached at positions 0..n,
  /// never uploaded, hashed or compensated here.
  Future<Map<String, Object?>> createMessage({
    required String beaconId,
    required String userId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    Stream<Uint8List>? attachmentBytes,
    String? attachmentFilename,
    String? attachmentMimeType,
    List<UploadedRoomAttachment> savedAttachments = const [],
    List<String> explicitMentionUserIds = const [],
    List<int> explicitMentionOffsets = const [],
    List<int> explicitMentionLengths = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    Set<String> suppressMentionNotifyFor = const {},
    String? clientMessageId,
  }) async {
    return _translateRoomWriteError(() async {
      if ((quotedFactCardId == null) != (quotedFactRevisionSeq == null)) {
        throw const IdWrongException(
          description:
              'quotedFactCardId and quotedFactRevisionSeq must be set together',
        );
      }
      final clientId = clientMessageId?.trim();
      final sendKey = clientId == null || clientId.isEmpty ? null : clientId;
      if (sendKey != null && sendKey.length > 64) {
        throw const IdWrongException(
          description: 'clientMessageId must be at most 64 characters',
        );
      }
      final tid = threadItemId?.trim();
      final inThread = tid != null && tid.isNotEmpty;
      await _rejectDisabledScope(
        beaconId: beaconId,
        threadScopeId: inThread ? tid : null,
      );
      await _rejectOrdinaryUserWritesForLifecycle(beaconId);
      CoordinationItemRecord? threadItem;
      if (inThread) {
        await _rejectPlanItemThread(tid);
        final allowed = await _canAccessThread(
          beaconId: beaconId,
          userId: userId,
          threadItemId: tid,
          write: true,
        );
        if (!allowed) {
          throw const UnauthorizedException(
            description: 'Room or item thread access required',
          );
        }
        final item = await _items.getById(tid);
        if (item == null || item.beaconId != beaconId) {
          throw IdNotFoundException(
            id: tid,
            description: 'Coordination item not found',
          );
        }
        threadItem = item;
        await _rejectIfBlockedFromBeaconAuthor(
          beaconId: beaconId,
          userId: userId,
        );
        // Facts belong to the General room's audience; quoting one into
        // Questions would show it to people outside that room.
        if (quotedFactCardId != null) {
          throw const IdWrongException(
            description: 'Facts cannot be quoted in this thread',
          );
        }
        // Room images are served from the shared image store, which is not
        // gated by the Questions policy: no attachments in Questions.
        if (attachmentBytes != null || savedAttachments.isNotEmpty) {
          throw const IdWrongException(
            description: 'Attachments are not available in this thread',
          );
        }
      } else {
        final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
        if (!allowed) {
          throw const UnauthorizedException(
            description: 'Room access required',
          );
        }
        await _rejectIfBlockedFromBeaconAuthor(
          beaconId: beaconId,
          userId: userId,
        );
      }
      // A retry of a send that was saved (its answer timed out) gets the saved
      // message back instead of posting it twice (#654). Checked after access,
      // so a retry can not outlive a block or a removal.
      if (sendKey != null) {
        final sent = await _room.getRoomMessageByClientId(
          authorId: userId,
          clientMessageId: sendKey,
        );
        if (sent != null) return _alreadySent(sent, beaconId: beaconId);
      }
      BeaconRoomMessageRecord? repliedMessage;
      if (replyToMessageId != null && replyToMessageId.isNotEmpty) {
        repliedMessage = await _room.getRoomMessageById(replyToMessageId);
        if (repliedMessage == null ||
            repliedMessage.beaconId != beaconId ||
            repliedMessage.threadItemId != (inThread ? tid : null)) {
          throw const IdWrongException(
            description:
                'Reply must reference a message in the same thread scope',
          );
        }
        // Questions hides authors blocked either way; one cannot reply to a
        // message one cannot see.
        final repliedAuthor = repliedMessage.authorId;
        if (inThread &&
            repliedAuthor != null &&
            repliedAuthor != userId &&
            await _userBlockRepository.isBlockedPair(
              a: userId,
              b: repliedAuthor,
            )) {
          throw const IdWrongException(
            description:
                'Reply must reference a message in the same thread scope',
          );
        }
      }
      await _room.enforceMessageRateLimit(
        userId: userId,
        env: env,
        logger: logger,
      );
      final trimmed = body.trim();
      TextLengthPolicy.assertRoomBodyWithinLimit(trimmed);
      Uint8List? payload;
      if (attachmentBytes != null) {
        payload = await readUint8StreamWithLimit(
          attachmentBytes,
          kMaxRoomMessageAttachmentBytes,
        );
        if (payload.isEmpty) {
          payload = null;
        }
      }
      if (trimmed.isEmpty &&
          payload == null &&
          savedAttachments.isEmpty &&
          quotedFactCardId == null) {
        throw const BeaconCreateException(
          description: 'Message text, attachment or quoted fact required',
        );
      }
      final resolvedMentions = await _resolveMentions(
        beaconId: beaconId,
        body: trimmed,
        explicitMentionUserIds: explicitMentionUserIds,
        explicitMentionOffsets: explicitMentionOffsets,
        explicitMentionLengths: explicitMentionLengths,
        threadScopeId: inThread ? tid : null,
        actorUserId: userId,
      );
      final mentionIds = resolvedMentions.ids;
      final mentionRecipientIds = {
        for (final id in mentionIds)
          if (id.isNotEmpty &&
              id != userId &&
              !suppressMentionNotifyFor.contains(id))
            id,
      };
      // Request Questions: the author hears about every question, directed or
      // not (#543 review), as an ordinary room-message attention item.
      final questionsAuthorId =
          inThread &&
              threadItem?.kind == CoordinationItemKind.lobby.smallintValue
          ? await _room.beaconAuthorUserId(beaconId)
          : null;
      // Questions is plain chat: its messages raise the unread counter only,
      // never a per-message card update (#904).
      final otherDirectedIds = questionsAuthorId != null
          ? const <String>{}
          : await _onlyLobbyMembersIn(
              beaconId: beaconId,
              threadScopeId: inThread ? tid : null,
              userIds:
                  <String>{
                      ?repliedMessage?.authorId,
                      ?threadItem?.targetPersonId,
                    }
                    ..removeWhere((id) => id.isEmpty || id == userId)
                    ..removeAll(mentionRecipientIds),
            );

      final hasDirected =
          mentionRecipientIds.isNotEmpty || otherDirectedIds.isNotEmpty;
      final postAuthorId = await _postAuthorId(beaconId);

      Future<Map<String, Object?>> persist(
        AttentionTransaction? transaction,
        UploadedRoomAttachment? attachment,
      ) async {
        // Questions: re-check the policy right before the insert (a ban or a
        // withdrawal may have landed since the first check).
        if (questionsAuthorId != null &&
            !(await _questionsAccess(
              beaconId: beaconId,
              userId: userId,
            )).canWrite) {
          throw const UnauthorizedException(
            description: 'Room or item thread access required',
          );
        }
        final row = await _room.insertRoomMessage(
          beaconId: beaconId,
          authorId: userId,
          body: trimmed,
          replyToMessageId: replyToMessageId,
          threadItemId: inThread ? tid : null,
          mentions: mentionIds,
          mentionSpans: resolvedMentions.spans,
          quotedFactCardId: quotedFactCardId,
          quotedFactRevisionSeq: quotedFactRevisionSeq,
          clientMessageId: sendKey,
        );
        final attachments = [?attachment, ...savedAttachments];
        for (final (position, uploaded) in attachments.indexed) {
          await _insertUploadedAttachment(
            messageId: row.id,
            mutatingUserId: userId,
            attachment: uploaded,
            position: position,
          );
        }
        if (transaction != null) {
          final excerpt = trimmed.isEmpty ? 'Shared an attachment' : trimmed;
          if (mentionRecipientIds.isNotEmpty) {
            await transaction.record(
              await _attentionIntents!.roomMentioned(
                beaconId: beaconId,
                messageId: row.id,
                actorUserId: userId,
                recipientUserIds: mentionRecipientIds,
                excerpt: excerpt,
                threadItemId: inThread ? tid : null,
                questionsScope: questionsAuthorId != null,
                sourceEventKey: 'room_mention:${row.id}',
              ),
            );
          }
          if (otherDirectedIds.isNotEmpty) {
            await transaction.record(
              await _attentionIntents!.roomMessagePosted(
                beaconId: beaconId,
                messageId: row.id,
                actorUserId: userId,
                recipientUserIds: otherDirectedIds,
                excerpt: excerpt,
                threadItemId: inThread ? tid : null,
                sourceEventKey: 'room_message:${row.id}',
              ),
            );
          }
          if (postAuthorId != null &&
              postAuthorId != userId &&
              await _room.claimPostFirstResponse(
                beaconId: beaconId,
                userId: userId,
                kind: _firstResponseByMessage,
                sourceId: row.id,
              )) {
            await transaction.record(
              await _attentionIntents!.postFirstResponse(
                beaconId: beaconId,
                messageId: row.id,
                actorUserId: userId,
                authorUserId: postAuthorId,
                excerpt: excerpt,
                sourceEventKey: 'post_first_response:$beaconId:$userId',
              ),
            );
          }
        }
        return {'id': row.id, 'beaconId': row.beaconId};
      }

      Future<Map<String, Object?>> persistWithUpload(
        UploadedRoomAttachment? attachment,
      ) async {
        final Map<String, Object?> result;
        try {
          // One transaction for the message and its first attachment, so a
          // retry that finds the message by its key never misses the attachment
          // (#654).
          result = !hasDirected && postAuthorId == null
              ? await _unitOfWork.run(
                  actorUserId: userId,
                  action: () => persist(null, attachment),
                )
              : await _attention!.runAction(
                  actorUserId: userId,
                  action: (transaction) => persist(transaction, attachment),
                );
        } on RoomMessageClientIdTakenException {
          // The retry raced the first send, which committed first; this one
          // rolled back whole (#654).
          final sent = await _room.getRoomMessageByClientId(
            authorId: userId,
            clientMessageId: sendKey!,
          );
          if (sent == null) rethrow;
          return _alreadySent(sent, beaconId: beaconId);
        } catch (error) {
          if (attachment != null &&
              _hierarchyRepository.isReadOnlyRoomWriteError(error)) {
            await _compensateAttachment(
              attachment,
              userId,
              uniqueFile: postAuthorId != null,
            );
          }
          rethrow;
        }
        // TaskWorker commits independently, so enqueue only after message commit.
        await scheduleAttachmentHash(attachment);
        return result;
      }

      // Complete object-store I/O before opening the attention transaction.
      if (payload == null) return persistWithUpload(null);
      return _uploadAttachment(
        userId: userId,
        bytes: payload,
        uploadFilename: attachmentFilename,
        uploadMimeType: attachmentMimeType,
        uniqueFile: postAuthorId != null,
        onUploaded: persistWithUpload,
      );
    });
  }

  static Map<String, Object?> _alreadySent(
    BeaconRoomMessageRecord sent, {
    required String beaconId,
  }) {
    if (sent.beaconId != beaconId) {
      throw const IdWrongException(
        description: 'clientMessageId was already used in another Request',
      );
    }
    return {'id': sent.id, 'beaconId': sent.beaconId};
  }

  // DORMANT(item-threads): itemParticipantsOnly path for non-room item-thread viewers.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a Request lobby (U088). See #192.
  Future<List<BeaconThreadRecord>> listThreads({
    required String beaconId,
    required String userId,
  }) async {
    final roomMember = await _canUseRoom(beaconId: beaconId, userId: userId);
    var rows = await _items.listThreads(
      beaconId: beaconId,
      viewerUserId: userId,
      includeGeneral: roomMember,
      itemParticipantsOnly: !roomMember,
      excerptCharacters: 140,
    );
    if (_discussionPolicy.generalOnly) {
      rows = rows.where((row) => row.threadKind == 'general').toList();
    }
    if (!roomMember && rows.isEmpty) {
      throw const UnauthorizedException(
        description: 'Room or item thread access required',
      );
    }
    return rows;
  }

  // DORMANT(item-threads): optional threadItemId; the only live item-thread scope is the Request lobby (U088, coordination_item kind 7). Every other item thread stays disabled.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a lobby. See #192.
  Future<List<Map<String, Object?>>> listMessages({
    required String beaconId,
    required String userId,
    String? beforeIso,
    String? threadItemId,
  }) async {
    final tid = threadItemId?.trim();
    final inThread = tid != null && tid.isNotEmpty;
    await _rejectDisabledScope(
      beaconId: beaconId,
      threadScopeId: inThread ? tid : null,
    );
    if (inThread) {
      await _rejectPlanItemThread(tid);
      final allowed = await _canAccessThread(
        beaconId: beaconId,
        userId: userId,
        threadItemId: tid,
      );
      if (!allowed) {
        throw const UnauthorizedException(
          description: 'Room or item thread access required',
        );
      }
    } else {
      final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
      if (!allowed) {
        throw const UnauthorizedException(
          description: 'Room access required',
        );
      }
    }
    final before = beforeIso != null ? DateTime.tryParse(beforeIso) : null;
    final messages = await _room.listMessagesEnriched(
      beaconId: beaconId,
      viewerUserId: userId,
      threadItemId: inThread ? tid : null,
      before: before,
    );
    if (!inThread && before == null) {
      await _recordPostFirstOpen(
        beaconId: beaconId,
        userId: userId,
        page: messages,
      );
    }
    return messages;
  }

  /// A Post recipient's first open of its General room is what «Opened»
  /// means. The watermark goes only to the newest message on the page that
  /// was read, so a reply that arrived meanwhile stays unread. Requests, the
  /// author, refetches and older pages write nothing: reading is otherwise
  /// acknowledged only through [markBeaconRoomSeen].
  Future<void> _recordPostFirstOpen({
    required String beaconId,
    required String userId,
    required List<Map<String, Object?>> page,
  }) async {
    if (page.isEmpty) return;
    final postAuthorId = await _postAuthorId(beaconId);
    if (postAuthorId == null || postAuthorId == userId) return;
    final newest = page
        .map((message) => DateTime.parse(message['createdAt']! as String))
        .reduce((a, b) => a.isAfter(b) ? a : b);
    await _room.recordPostFirstOpen(
      beaconId: beaconId,
      userId: userId,
      at: newest,
    );
  }

  /// Checks the requested Chat's access before looking up a message ID.
  Future<Map<String, Object?>?> roomMessageTarget({
    required String beaconId,
    required String messageId,
    required String userId,
  }) async {
    const denied = UnauthorizedException(
      description: 'Room or item thread access required',
    );
    final bool roomMember;
    try {
      roomMember = await _canUseRoom(beaconId: beaconId, userId: userId);
    } on IdNotFoundException {
      // The Post block check loads the beacon while deciding room access.
      throw denied;
    }
    // Questions readers may have access independently of the General Chat.
    if (!roomMember &&
        !(await _questionsAccess(beaconId: beaconId, userId: userId)).canRead) {
      throw denied;
    }
    final message = await _room.getRoomMessageById(messageId);
    if (message == null || message.beaconId != beaconId) {
      if (!roomMember) throw denied;
      return null;
    }
    final threadItemId = message.threadItemId?.trim();
    final inThread = threadItemId != null && threadItemId.isNotEmpty;
    await _rejectDisabledScope(
      beaconId: beaconId,
      threadScopeId: inThread ? threadItemId : null,
    );
    final allowed = inThread
        ? await _canAccessThread(
            beaconId: beaconId,
            userId: userId,
            threadItemId: threadItemId,
          )
        : roomMember;
    if (!allowed) throw denied;
    // Questions hides authors blocked either way from the viewer.
    final targetAuthor = message.authorId;
    if (inThread &&
        targetAuthor != null &&
        targetAuthor != userId &&
        await _userBlockRepository.isBlockedPair(a: userId, b: targetAuthor)) {
      throw IdNotFoundException(id: messageId);
    }
    return _room.roomMessageTarget(
      beaconId: beaconId,
      messageId: messageId,
      viewerUserId: userId,
    );
  }

  Future<Map<String, Object?>> beaconRoomStateGet({
    required String beaconId,
    required String userId,
  }) async {
    final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
    if (!allowed) {
      throw const UnauthorizedException(
        description: 'Room access required',
      );
    }
    final row = await _room.getBeaconRoomState(beaconId);
    final nowIso = DateTime.timestamp().toUtc().toIso8601String();
    if (row == null) {
      return {
        'beaconId': beaconId,
        'currentLine': '',
        'openBlockerId': null,
        'openBlockerTitle': null,
        'lastRoomMeaningfulChange': null,
        'updatedAt': nowIso,
        'updatedBy': null,
        'currentLineRevision': 0,
      };
    }
    return _roomStateMap(
      row,
      await _findOpenCoordinationBlocker(beaconId, viewerUserId: userId),
    );
  }

  /// `BeaconRoomStateRow` payload.
  static Map<String, Object?> _roomStateMap(
    BeaconRoomStateRecord row,
    CoordinationItemRecord? openBlocker,
  ) => {
    'beaconId': row.beaconId,
    'currentLine': row.currentLine,
    'openBlockerId': openBlocker?.id,
    'openBlockerTitle': openBlocker?.title,
    'lastRoomMeaningfulChange': row.lastRoomMeaningfulChange,
    'updatedAt': row.updatedAt.toIso8601String(),
    'updatedBy': row.updatedBy,
    'currentLineRevision': row.currentLineRevision,
  };

  /// Saves the Request's next step. [baseRevision] is the
  /// `currentLineRevision` the editor opened with: when someone changed the
  /// line since, nothing is written and [BeaconRoomNowLineConflictException]
  /// carries the line saved now (#517). Saving the text that is already
  /// there succeeds whatever the base.
  Future<Map<String, Object?>> updateRoomNowLine({
    required String beaconId,
    required String userId,
    required String text,
    required int baseRevision,
  }) async {
    await _requireRequest(beaconId);
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const BeaconCreateException(description: 'Plan text is required');
    }
    if (trimmed.length > kBeaconRoomCurrentLineMaxLength) {
      throw BeaconCreateException(
        description:
            'Plan text must be at most $kBeaconRoomCurrentLineMaxLength characters',
      );
    }
    final status = await _hierarchyRepository.loadBeaconStatus(beaconId);
    if (status == null || !status.allowsCoordination) {
      throw const BeaconCreateException(description: 'Request is not open');
    }
    await ensureCanCoordinateOnBeacon(
      room: _room,
      beaconId: beaconId,
      userId: userId,
    );
    return _attention!.runAction(
      actorUserId: userId,
      action: (transaction) async {
        // Locked first (#528), so overlapping edits each see the other's
        // line and the revision check (#517) runs on the row we read.
        final previousLine = await _room.lockCurrentLine(beaconId);
        final row = await _room.setBeaconRoomCurrentLine(
          beaconId: beaconId,
          text: trimmed,
          updatedBy: userId,
          baseRevision: baseRevision,
        );
        if (row == null) {
          final current = await _room.getBeaconRoomState(beaconId);
          if (current != null && current.currentLine == trimmed) {
            // Someone saved the same words meanwhile: nothing to lose, and
            // nothing new to announce.
            return _roomStateMap(
              current,
              await _findOpenCoordinationBlocker(
                beaconId,
                viewerUserId: userId,
              ),
            );
          }
          throw BeaconRoomNowLineConflictException(
            currentLine: current?.currentLine ?? '',
            currentRevision: current?.currentLineRevision ?? 0,
            updatedBy: current?.updatedBy,
            updatedAt: current?.updatedAt,
          );
        }
        // #528: the room is told who set the next step, in the same unit of
        // work; a run of one person's edits stays one line. A stale save was
        // refused above and writes no edit line.
        await _changeLog?.recordEdit(
          beaconId: beaconId,
          actorId: userId,
          field: RequestEditField.nextStep,
          from: previousLine.trim(),
          to: trimmed,
        );
        final updatedAt = row.updatedAt;
        await transaction.record(
          await _attentionIntents!.coordinationChanged(
            beaconId: beaconId,
            actorUserId: userId,
            planExcerpt: trimmed,
            sourceEventKey:
                'beacon_room_state:$beaconId:now_updated:'
                '${updatedAt.toUtc().microsecondsSinceEpoch}',
          ),
        );
        return _roomStateMap(
          row,
          await _findOpenCoordinationBlocker(beaconId, viewerUserId: userId),
        );
      },
    );
  }

  /// Inbox / My Work: batch room visibility, unread counts, public fact snippet.
  Future<List<Map<String, Object?>>> inboxRoomContextBatch({
    required String userId,
    required List<String> beaconIds,
  }) async {
    final unique = beaconIds.toSet().toList();
    if (unique.isEmpty) {
      return [];
    }
    final slice = unique.length > 80 ? unique.sublist(0, 80) : unique;
    // Keep every requested id in the response. Only load context for beacons
    // whose content the viewer can read, so the rest use the unknown-id row.
    final facts = await _room.roomViewerFacts(slice, viewerUserId: userId);
    final readable = facts.keys.toSet();
    final snippets = await _factCards.publicFactSnippetsByBeaconIds(
      readable.toList(),
    );
    // #487 — one batched guarded read for every parent link in the slice
    // (PR #610 review: no per-Request round trip).
    final parents = await _hierarchyRepository.loadParentReferences(
      childBeaconIds: readable,
      viewerId: userId,
    );
    final postExcerpts = await _room.postRootExcerpts(
      readable,
      viewerUserId: userId,
    );
    final blockedPostAuthors = await _userBlockRepository.hiddenPeerIds(
      viewerId: userId,
      peerIds: {
        for (final f in facts.values)
          if (f.kind == BeaconKind.post && f.authorId != userId) ?f.authorId,
      },
    );
    final members = <String, RoomViewerFacts>{
      for (final f in facts.values)
        if (await RoomAccessPolicy.canUseRoom(
          isAuthor: () async => f.authorId == userId,
          isBlockedFromPost: () async =>
              f.kind == BeaconKind.post &&
              blockedPostAuthors.contains(f.authorId),
          isSteward: () async => f.isSteward,
          roomAccess: () async => f.participantRoomAccess,
        ))
          f.beaconId: f,
    };
    final unread = await _room.unreadRoomSummaries(
      readable,
      viewerUserId: userId,
    );
    final blockers = await _items.openBlockersByBeaconIds(
      members.keys,
      viewerUserId: userId,
    );
    final blockerCreators = {for (final b in blockers.values) b.creatorId};
    final creatorTitles = blockerCreators.isEmpty
        ? const <String, String>{}
        : await _room.userTitlesByIds(blockerCreators);
    final creatorPics = blockerCreators.isEmpty
        ? null
        : await _room.userPicMetaByIds(blockerCreators);
    final out = <Map<String, Object?>>[];
    for (final bid in slice) {
      final member = members[bid];
      final factSnippet = snippets[bid];
      final parentFields = {
        ..._parentReferenceBatchFields(parents[bid]),
        'postRootExcerpt': postExcerpts[bid],
      };
      if (member == null) {
        out.add({
          'beaconId': bid,
          'isRoomMember': false,
          'currentLine': null,
          'lastRoomMeaningfulChange': null,
          'nextMoveText': null,
          ..._unreadBatchFields(unread[bid]),
          'lastSeenAt': null,
          'openBlockerTitle': null,
          ..._emptyOpenBlockerBatchFields(),
          'publicFactSnippet': factSnippet,
          'planSliceJson': null,
          ..._emptyLatestActivityBatchFields(),
          ...parentFields,
        });
        continue;
      }
      final openBlocker = blockers[bid];
      final creatorPic = creatorPics?[openBlocker?.creatorId];
      out.add({
        'beaconId': bid,
        'isRoomMember': true,
        'currentLine': member.currentLine,
        'lastRoomMeaningfulChange': member.lastRoomMeaningfulChange,
        'nextMoveText': member.nextMoveText,
        ..._unreadBatchFields(unread[bid]),
        'lastSeenAt': member.lastSeenAt?.toUtc().toIso8601String(),
        'openBlockerTitle': openBlocker?.title,
        ..._openBlockerBatchFields(
          openBlocker,
          creatorDisplayName: creatorTitles[openBlocker?.creatorId] ?? '',
          creatorImageId: creatorPic?.imageId,
          creatorHasPicture: creatorPic?.hasPicture ?? false,
        ),
        'publicFactSnippet': factSnippet,
        'planSliceJson': null,
        ..._emptyLatestActivityBatchFields(),
        ...parentFields,
      });
    }
    await _attachLatestActivity(out, viewerUserId: userId);
    return _attachPlanSlices(userId: userId, rows: out);
  }

  /// #487 — the guarded parent link of one Request for the Requests list
  /// ("Part of: …"), from the batched [reference]. Only an
  /// [BeaconParentReferenceState.available] parent is named; no parent or
  /// one the viewer cannot read is null.
  Map<String, Object?> _parentReferenceBatchFields(
    BeaconParentReference? reference,
  ) {
    final available =
        reference != null &&
        reference.state == BeaconParentReferenceState.available &&
        reference.beaconId != null;
    return {
      'parentBeaconId': available ? reference.beaconId : null,
      'parentTitle': available ? reference.title : null,
    };
  }

  /// U087 — fills the Requests list's "Recent" order and "latest" line on
  /// the [rows] the viewer may read (`isRoomMember`), with one batched read
  /// (#541 review: no per-Request round trip). The message text is clipped
  /// here with [roomReplyExcerpt] (one line, 160 runes), so long bodies and
  /// newlines never reach the client.
  Future<void> _attachLatestActivity(
    List<Map<String, Object?>> rows, {
    required String viewerUserId,
  }) async {
    final readable = [
      for (final row in rows)
        if (row['isRoomMember'] == true) row['beaconId']! as String,
    ];
    if (readable.isEmpty) {
      return;
    }
    final byId = await _room.latestRoomActivities(
      readable,
      viewerUserId: viewerUserId,
    );
    for (final row in rows) {
      if (row['isRoomMember'] != true) {
        continue;
      }
      final latest = byId[row['beaconId']! as String];
      if (latest == null) {
        continue;
      }
      row
        ..['lastActivityAt'] = latest.lastActivityAt?.toUtc().toIso8601String()
        ..['lastMessageAt'] = latest.lastMessageAt?.toUtc().toIso8601String()
        ..['lastMessageText'] = roomReplyExcerpt(latest.lastMessageBody)
        ..['lastMessageAuthorId'] = latest.lastMessageAuthorId
        ..['lastMessageAuthorName'] = latest.lastMessageAuthorName
        ..['lastMessageKind'] = latest.lastMessageKind;
    }
  }

  static Map<String, Object?> _emptyLatestActivityBatchFields() => const {
    'lastActivityAt': null,
    'lastMessageAt': null,
    'lastMessageText': null,
    'lastMessageAuthorId': null,
    'lastMessageAuthorName': null,
    'lastMessageKind': null,
  };

  /// Fills `planSliceJson` (Request plan, #220 §4.9) on the [rows] the
  /// viewer may read (`isRoomMember`), with one batched read.
  Future<List<Map<String, Object?>>> _attachPlanSlices({
    required String userId,
    required List<Map<String, Object?>> rows,
  }) async {
    final plan = _beaconPlan;
    final readable = [
      for (final row in rows)
        if (row['isRoomMember'] == true) row['beaconId']! as String,
    ];
    if (plan == null || readable.isEmpty) return rows;
    final slices = await plan.slicesFor(viewerId: userId, beaconIds: readable);
    if (slices.isEmpty) return rows;
    return [
      for (final row in rows)
        switch (slices[row['beaconId']]) {
          final slice? => {...row, 'planSliceJson': jsonEncode(slice)},
          null => row,
        },
    ];
  }

  /// List activity after the caller's access to the beacon content is checked.
  Future<List<Map<String, Object?>>> listActivityEvents({
    required String beaconId,
    required String userId,
  }) async {
    if (!await _room.canReadContent(beaconId: beaconId, viewerId: userId)) {
      return const [];
    }
    final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
    final rows = await _room.listActivityEvents(beaconId: beaconId);
    if (allowed) return rows;
    return [
      for (final r in rows)
        if (r['visibility'] == BeaconActivityEventVisibilityBits.public) r,
    ];
  }

  Future<List<MyWorkLastActivityEventRow>> myWorkLastActivityEventsByBeaconIds({
    required String userId,
    required List<String> beaconIds,
    int maximum = 80,
  }) async {
    final unique = beaconIds.toSet().toList();
    if (unique.isEmpty) {
      return const [];
    }
    final slice = unique.take(maximum).toList();
    return _room.latestActivityEventsByBeaconIds(
      beaconIds: slice,
      viewerUserId: userId,
    );
  }

  /// Marks a room message with the semantic "done" marker (no blocker resolution).
  Future<bool> roomMessageMarkSemanticDone({
    required String beaconId,
    required String userId,
    required String messageId,
  }) async {
    await _requireRequest(beaconId);
    final msg = await _room.getRoomMessageById(messageId);
    if (msg == null || msg.beaconId != beaconId) {
      throw IdNotFoundException(
        id: messageId,
        description: 'Message is not on this request',
      );
    }
    // "Done" writes a room-visible activity event: General messages only
    // (never a Questions message).
    if ((msg.threadItemId ?? '').isNotEmpty) {
      throw const DiscussionScopeDisabledException();
    }
    final allowed = await _canMutateMessage(
      beaconId: beaconId,
      userId: userId,
      msg: msg,
    );
    if (!allowed) {
      throw const UnauthorizedException(
        description: 'Room access required',
      );
    }
    await _guardMessageMutation(beaconId: beaconId, msg: msg);
    await _room.markRoomMessageSemanticDone(
      messageId: messageId,
      actingUserId: userId,
    );
    await _room.insertActivityEvent(
      beaconId: beaconId,
      visibility: BeaconActivityEventVisibilityBits.room,
      type: BeaconActivityEventTypeBits.doneMarked,
      actorId: userId,
      sourceMessageId: messageId,
      diff: const <String, Object?>{'kind': 'message'},
    );
    return true;
  }

  // DORMANT(item-threads): optional threadItemId; item-thread seen watermark never used in production.
  // Rooms are otherwise General-only (guard: beacon_room_message_general_only_guard, DiscussionScopeDisabledException); thread_item_id is NULL for every new row outside a Request lobby (U088). See #192.
  Future<Map<String, Object?>> markBeaconRoomSeen({
    required String beaconId,
    required String userId,
    String? threadItemId,
    String? readThroughAtIso,
  }) async {
    final tid = threadItemId?.trim();
    final inThread = tid != null && tid.isNotEmpty;
    await _rejectDisabledScope(
      beaconId: beaconId,
      threadScopeId: inThread ? tid : null,
    );
    if (inThread) {
      await _rejectPlanItemThread(tid);
      final allowed = await _canAccessThread(
        beaconId: beaconId,
        userId: userId,
        threadItemId: tid,
      );
      if (!allowed) {
        throw const UnauthorizedException(
          description: 'Room or item thread access required',
        );
      }
    } else {
      final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
      if (!allowed) {
        throw const UnauthorizedException(
          description: 'Room access required',
        );
      }
    }
    final parsedReadThrough =
        readThroughAtIso != null && readThroughAtIso.trim().isNotEmpty
        ? DateTime.tryParse(readThroughAtIso.trim())
        : null;
    var at = parsedReadThrough ?? DateTime.timestamp();
    if (!inThread) {
      final latest = await _room.latestMainRoomMessageCreatedAt(beaconId);
      if (latest != null) {
        if (latest.isAfter(at)) {
          at = latest;
        } else if (at.isAfter(latest)) {
          at = latest;
        }
      }
      final existing = await _room.getMainRoomLastSeen(
        beaconId: beaconId,
        userId: userId,
      );
      if (existing != null && existing.isAfter(at)) {
        at = existing;
      }
    }
    final persistedAt = await _room.markBeaconRoomSeen(
      userId: userId,
      beaconId: beaconId,
      threadItemId: inThread ? tid : null,
      at: at,
    );
    return {
      'beaconId': beaconId,
      'threadItemId': inThread ? tid : null,
      'seenAt': persistedAt.toUtc().toIso8601String(),
    };
  }

  Future<Map<String, Object?>> markThreadSeen({
    required String beaconId,
    required String userId,
    required String threadId,
    String? readThroughAtIso,
  }) {
    final normalized = threadId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(threadId, 'threadId', 'must not be empty');
    }
    return markBeaconRoomSeen(
      beaconId: beaconId,
      userId: userId,
      threadItemId: normalized == 'general' ? null : normalized,
      readThroughAtIso: readThroughAtIso,
    );
  }

  /// Read room content for a visible Request without opening Questions or
  /// changing read state. A null section means the viewer cannot read it.
  Future<
    ({
      List<Map<String, Object?>>? members,
      List<Map<String, Object?>>? messages,
      List<Map<String, Object?>>? questions,
    })
  >
  readRequestRoom({
    required String beaconId,
    required String userId,
    required bool includeDiscussions,
  }) async {
    final canUseRoom = await _canUseRoom(beaconId: beaconId, userId: userId);
    final members = canUseRoom ? await _listParticipants(beaconId) : null;
    if (!includeDiscussions) {
      return (members: members, messages: null, questions: null);
    }

    final messages = canUseRoom
        ? await _room.listMessagesEnriched(
            beaconId: beaconId,
            viewerUserId: userId,
          )
        : null;
    final questions = await readDiscussion(
      beaconId: beaconId,
      userId: userId,
      scope: RoomHistoryScope.questions,
    );
    return (members: members, messages: messages, questions: questions);
  }

  /// Links to active Discussion Batons or to Polls, without opening or marking
  /// messages.
  Future<List<RoomLink>> roomLinks({
    required String beaconId,
    required String viewerId,
    required RoomLinkKind kind,
    required int limit,
    String? after,
  }) async {
    if (!await _canUseRoom(beaconId: beaconId, userId: viewerId)) {
      return const [];
    }
    return _room.roomLinks(
      beaconId: beaconId,
      viewerId: viewerId,
      kind: kind,
      after: after,
      limit: limit,
    );
  }

  /// Read history without opening a Post, creating Questions or marking seen.
  /// Null means unavailable; an accessible but unopened Questions scope is empty.
  /// A [messageId] narrows the page to that one message of the same scope.
  Future<List<Map<String, Object?>>?> readDiscussion({
    required String beaconId,
    required String userId,
    required RoomHistoryScope scope,
    RoomMessageCursor? before,
    String? messageId,
    int limit = 50,
  }) async {
    final String? lobbyId;
    switch (scope) {
      case RoomHistoryScope.discussion:
        try {
          if (!await _canUseRoom(beaconId: beaconId, userId: userId)) {
            return null;
          }
        } on IdNotFoundException {
          // The Post block check loads the beacon while deciding room access.
          return null;
        }
        lobbyId = null;
      case RoomHistoryScope.questions:
        final access = await _questionsAccess(
          beaconId: beaconId,
          userId: userId,
        );
        if (!access.canRead) return null;
        lobbyId = await _lobby?.findLobby(beaconId);
        if (lobbyId == null) return const [];
    }
    return _room.listMessageHistory(
      beaconId: beaconId,
      viewerUserId: userId,
      threadItemId: lobbyId,
      before: before,
      messageId: messageId,
      limit: limit,
    );
  }

  /// ParticipantRoomAccess: outside the room only one's own row is visible.
  Future<int?> participantRoomAccess({
    required String beaconId,
    required String viewerId,
    required String userId,
  }) async {
    if (viewerId != userId &&
        !await _canUseRoom(beaconId: beaconId, userId: viewerId)) {
      return null;
    }
    return (await _room.findParticipant(
      beaconId: beaconId,
      userId: userId,
    ))?.roomAccess;
  }

  /// Room members (same visibility envelope as chat): author, steward, or
  /// admitted participants.
  Future<List<Map<String, Object?>>> listParticipants({
    required String beaconId,
    required String userId,
  }) async {
    final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
    if (!allowed) {
      throw const UnauthorizedException(
        description: 'Room access required',
      );
    }
    return _listParticipants(beaconId);
  }

  Future<List<Map<String, Object?>>> _listParticipants(String beaconId) async {
    final rows = await _room.listParticipants(beaconId);
    final userIds = rows.map((r) => r.userId).toSet().toList();
    final lastSeenByUserId = await _room.mainRoomLastSeenByUserIds(
      beaconId: beaconId,
      userIds: userIds,
    );
    final profileByUserId = await _room.userProfilesByIds(userIds);
    final helpOfferHintsByUserId = await _room.activeHelpOfferHintsByUserId(
      beaconId,
    );
    return rows
        .map(
          (r) => <String, Object?>{
            'id': r.id,
            'beaconId': r.beaconId,
            'userId': r.userId,
            'broughtById': r.arrival?.userId,
            'broughtBy': switch (r.arrival) {
              final arrival? => {
                'userId': arrival.userId,
                'displayName': arrival.displayName,
              },
              null => null,
            },
            'broughtHow': r.arrival?.how.name,
            'userTitle': profileByUserId[r.userId]?.title ?? '',
            'userHandle': profileByUserId[r.userId]?.handle ?? '',
            'userHasPicture': profileByUserId[r.userId]?.hasPicture ?? false,
            'userPicHeight': profileByUserId[r.userId]?.picHeight ?? 0,
            'userPicWidth': profileByUserId[r.userId]?.picWidth ?? 0,
            'userBlurHash': profileByUserId[r.userId]?.blurHash ?? '',
            'userImageId': profileByUserId[r.userId]?.imageId ?? '',
            'role': r.role,
            'status': r.status,
            'roomAccess': r.roomAccess,
            'offerNote': r.offerNote,
            'nextMoveText': r.nextMoveText,
            'nextMoveStatus': r.nextMoveStatus,
            'nextMoveSource': r.nextMoveSource,
            'linkedMessageId': r.linkedMessageId,
            'opened': r.opened,
            'lastSeenRoomAt': lastSeenByUserId[r.userId]
                ?.toUtc()
                .toIso8601String(),
            'helpType': helpOfferHintsByUserId[r.userId]?.helpType,
            'roleLabel': helpOfferHintsByUserId.containsKey(r.userId)
                ? helpOfferHintsByUserId[r.userId]!.roleLabel
                : null,
            'createdAt': r.createdAt.toIso8601String(),
            'updatedAt': r.updatedAt.toIso8601String(),
          },
        )
        .toList();
  }

  /// Peer read watermarks for the General discussion room (same access as
  /// [listParticipants]).
  Future<List<RoomReadWatermarkRecord>> listMainRoomReadWatermarks({
    required String beaconId,
    required String userId,
  }) async {
    final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
    if (!allowed) {
      throw const UnauthorizedException(
        description: 'Room access required',
      );
    }
    return _room.mainRoomReadWatermarks(beaconId);
  }

  /// #766: a member opened the Request view, so they have seen its latest
  /// next-step update. Only room members of a Request are recorded.
  Future<Map<String, Object?>> markBeaconUpdateSeen({
    required String beaconId,
    required String userId,
  }) async {
    await _requireRequest(beaconId);
    final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
    if (!allowed) {
      throw const UnauthorizedException(
        description: 'Room access required',
      );
    }
    final seenAt = await _room.markBeaconUpdateSeen(
      userId: userId,
      beaconId: beaconId,
    );
    return {
      'beaconId': beaconId,
      'seenAt': seenAt.toUtc().toIso8601String(),
    };
  }

  /// #766: who has seen the latest next-step update. Like the #178 read
  /// receipts, only the update's own people read it — its author and the
  /// Request's author or stewards; anyone else gets an empty list.
  Future<List<RoomReadWatermarkRecord>> listLatestUpdateReaders({
    required String beaconId,
    required String userId,
  }) async {
    final state = await _room.getBeaconRoomState(beaconId);
    if (state == null) return const [];
    final mayRead =
        state.updatedBy == userId ||
        await _room.isBeaconAuthor(beaconId: beaconId, userId: userId) ||
        await _room.isBeaconSteward(beaconId: beaconId, userId: userId);
    if (!mayRead) return const [];
    return _room.latestUpdateReaders(beaconId);
  }

  Future<void> offerHelp({
    required String beaconId,
    required String userId,
    required String note,
  }) async {
    await _requireRequest(beaconId);
    await _attention!.runAction<void>(
      actorUserId: userId,
      action: (transaction) async {
        await _room.participantOfferHelp(
          beaconId: beaconId,
          userId: userId,
          note: note.trim(),
        );
        final author = await _room.beaconAuthorUserId(beaconId);
        final stewards = await _room.listStewardUserIds(beaconId);
        final moderators = <String>{
          if (author != null && author.isNotEmpty) author,
          ...stewards,
        }.toList();
        await transaction.record(
          await _attentionIntents!.helpOfferSubmitted(
            beaconId: beaconId,
            helpOffererId: userId,
            authorId: author ?? '',
            moderatorUserIds: moderators,
            sourceEventKey: 'room_help_offer:${generateId('A')}',
            message: note,
          ),
        );
      },
    );
  }

  Future<void> stewardPromote({
    required String beaconId,
    required String stewardUserId,
    required String authorUserId,
  }) async {
    await _requireRequest(beaconId);
    final author = await _room.isBeaconAuthor(
      beaconId: beaconId,
      userId: authorUserId,
    );
    if (!author) {
      throw const UnauthorizedException(description: 'Author only');
    }
    await _unitOfWork.run(
      actorUserId: authorUserId,
      action: () async {
        await _hierarchyRepository.lockMutationScope();
        await _room.setBeaconSteward(
          beaconId: beaconId,
          stewardUserId: stewardUserId,
          authorUserId: authorUserId,
        );
      },
    );
  }

  /// With [scope], the message must be in that scope of the Request.
  Future<void> reactionToggle({
    required String beaconId,
    required String messageId,
    required String userId,
    required String emoji,
    RoomHistoryScope? scope,
  }) async {
    return _translateRoomWriteError(() async {
      final msg = await _requireMutableMessage(
        beaconId: beaconId,
        messageId: messageId,
        userId: userId,
        scope: scope,
      );
      await _guardMessageMutation(beaconId: beaconId, msg: msg);
      final postAuthorId = await _postAuthorId(beaconId);
      if (postAuthorId == null || postAuthorId == userId) {
        await _room.toggleReaction(
          messageId: messageId,
          userId: userId,
          emoji: emoji,
        );
        return;
      }
      await _attention!.runAction<void>(
        actorUserId: userId,
        action: (transaction) async {
          final added = await _room.toggleReaction(
            messageId: messageId,
            userId: userId,
            emoji: emoji,
          );
          if (added &&
              await _room.claimPostFirstResponse(
                beaconId: beaconId,
                userId: userId,
                kind: _firstResponseByReaction,
                sourceId: messageId,
              )) {
            await transaction.record(
              await _attentionIntents!.postFirstResponse(
                beaconId: beaconId,
                messageId: messageId,
                actorUserId: userId,
                authorUserId: postAuthorId,
                excerpt: emoji,
                sourceEventKey: 'post_first_response:$beaconId:$userId',
              ),
            );
          }
        },
      );
    });
  }

  Future<bool> addMessageAttachment({
    required String beaconId,
    required String userId,
    required String messageId,
    required Stream<Uint8List> attachmentBytes,
    String? attachmentFilename,
    String? attachmentMimeType,
    String? attachmentId,
  }) async {
    return _translateRoomWriteError(() async {
      final msg = await _requireMutableMessage(
        beaconId: beaconId,
        messageId: messageId,
        userId: userId,
        authorOnlyAction: 'add attachments',
      );
      // No attachments in Request Questions (see createMessage).
      if ((msg.threadItemId ?? '').isNotEmpty) {
        throw const DiscussionScopeDisabledException();
      }
      await _guardMessageMutation(beaconId: beaconId, msg: msg);
      final payload = await readUint8StreamWithLimit(
        attachmentBytes,
        kMaxRoomMessageAttachmentBytes,
      );
      if (payload.isEmpty) {
        throw const BeaconCreateException(description: 'Empty attachment');
      }
      await _addAttachmentBytesToMessage(
        beaconId: beaconId,
        userId: userId,
        messageId: messageId,
        mutatingUserId: userId,
        bytes: payload,
        uploadFilename: attachmentFilename,
        uploadMimeType: attachmentMimeType,
        attachmentId: attachmentId,
      );
      return true;
    });
  }

  Future<bool> deleteMessage({
    required String beaconId,
    required String messageId,
    required String userId,
  }) => _unitOfWork.run(
    actorUserId: userId,
    action: () async {
      // Serialize with conversion before reading kind and the root pointer.
      final postLock = _postLock;
      if (postLock != null) {
        await postLock.lockForPostMutation(beaconId);
      } else {
        await _hierarchyRepository.lockMutationScope();
      }
      final beacon = await _beaconRepository?.getBeaconById(beaconId: beaconId);
      if (beacon?.kind == BeaconKind.post &&
          beacon?.postRootMessageId == messageId &&
          postLock == null) {
        throw StateError('Post deletion requires PostLockPort');
      }
      final msg = await _requireMutableMessage(
        beaconId: beaconId,
        messageId: messageId,
        userId: userId,
        authorOnlyAction: 'delete messages',
      );
      // The Post-root branch runs before the lifecycle guard (plan C5): the
      // author may still delete a Post closed by budding (6 -> 2), which the
      // read-only guard below would refuse. Posts only; the child survives.
      if (beacon != null &&
          beacon.kind == BeaconKind.post &&
          beacon.postRootMessageId == messageId) {
        if (beacon.author.id != userId) {
          throw const UnauthorizedException(description: 'Author only');
        }
        return _beaconCase!.deleteById(beaconId: beaconId, userId: userId);
      }
      final archivedPost =
          beacon != null &&
          beacon.kind == BeaconKind.post &&
          (beacon.status == BeaconStatus.closed ||
              (beacon.status == BeaconStatus.open &&
                  await _hierarchyRepository.isExpiredPostForRoomWrite(
                    beaconId,
                  )));
      if (archivedPost) {
        await _rejectDisabledScope(
          beaconId: beaconId,
          threadScopeId: msg.threadItemId,
        );
      } else {
        await _guardMessageMutation(beaconId: beaconId, msg: msg);
      }
      await _room.deleteRoomMessage(messageId: messageId);
      return true;
    },
  );

  Future<bool> editAgentMessage({
    required String beaconId,
    required String messageId,
    required String userId,
    required String newBody,
    required RoomHistoryScope scope,
    required String grantId,
    List<ExplicitMentionProposal>? mentions,
  }) => _room.withAgentMessageWrite(
    grantId: grantId,
    target: (id: messageId, isEdit: true),
    write: () => editMessage(
      beaconId: beaconId,
      messageId: messageId,
      userId: userId,
      newBody: newBody,
      scope: scope,
      explicitMentionUserIds: [...?mentions?.map((m) => m.userId)],
      explicitMentionOffsets: [...?mentions?.map((m) => m.offset)],
      explicitMentionLengths: [...?mentions?.map((m) => m.length)],
      explicitMentionsProvided: mentions != null,
    ),
  );

  Future<bool> editMessage({
    required String beaconId,
    required String messageId,
    required String userId,
    required String newBody,
    RoomHistoryScope? scope,
    List<String> explicitMentionUserIds = const [],
    List<int> explicitMentionOffsets = const [],
    List<int> explicitMentionLengths = const [],
    bool explicitMentionsProvided = false,
  }) async {
    return _translateRoomWriteError(() async {
      final msg = await _requireMutableMessage(
        beaconId: beaconId,
        messageId: messageId,
        userId: userId,
        authorOnlyAction: 'edit messages',
        scope: scope,
      );
      await _guardMessageMutation(beaconId: beaconId, msg: msg);
      final trimmed = newBody.trim();
      if (trimmed.isEmpty) {
        throw const BeaconCreateException(
          description: 'Message body cannot be empty',
        );
      }
      TextLengthPolicy.assertRoomBodyWithinLimit(trimmed);
      final existing = <ValidatedMentionSpan>[
        for (final span in msg.mentionSpans)
          if (span['userId'] case final String userId)
            if (span['offset'] case final int offset)
              if (span['length'] case final int length)
                (userId: userId, offset: offset, length: length),
      ];
      final preserved = explicitMentionsProvided
          ? const <ValidatedMentionSpan>[]
          : shiftMentionSpansThroughTextEdit(
              oldBody: msg.body,
              newBody: trimmed,
              spans: existing,
            );
      final resolvedMentions = await _resolveMentions(
        beaconId: beaconId,
        body: trimmed,
        explicitMentionUserIds: explicitMentionsProvided
            ? explicitMentionUserIds
            : const [],
        explicitMentionOffsets: explicitMentionsProvided
            ? explicitMentionOffsets
            : const [],
        explicitMentionLengths: explicitMentionsProvided
            ? explicitMentionLengths
            : const [],
        preservedMentionSpans: preserved,
        threadScopeId: msg.threadItemId,
        actorUserId: userId,
      );
      final mentionIds = resolvedMentions.ids;
      final newlyMentionedIds = {
        for (final id in mentionIds)
          if (id.isNotEmpty && id != userId && !msg.mentions.contains(id)) id,
      };

      Future<bool> persist(AttentionTransaction? transaction) async {
        await _room.updateMessage(
          messageId: messageId,
          newBody: trimmed,
          mentions: mentionIds,
          mentionSpans: resolvedMentions.spans,
        );
        if (transaction != null && newlyMentionedIds.isNotEmpty) {
          await transaction.record(
            await _attentionIntents!.roomMentioned(
              beaconId: beaconId,
              messageId: messageId,
              actorUserId: userId,
              recipientUserIds: newlyMentionedIds,
              excerpt: trimmed,
              threadItemId: msg.threadItemId,
              questionsScope: await _isLobbyOf(
                beaconId: beaconId,
                threadScopeId: msg.threadItemId,
              ),
              sourceEventKey:
                  'room_mention_edit:$messageId:${DateTime.timestamp().millisecondsSinceEpoch}',
            ),
          );
        }
        return true;
      }

      if (newlyMentionedIds.isEmpty) {
        return persist(null);
      }
      return _attention!.runAction(
        actorUserId: userId,
        action: persist,
      );
    });
  }

  Future<({Uint8List bytes, String mime, String fileName})> downloadAttachment({
    required String userId,
    required String attachmentId,
  }) async {
    final row = await _room.getRoomMessageAttachmentById(attachmentId);
    if (row == null) {
      return _downloadCopiedFactFile(
        userId: userId,
        attachmentId: attachmentId,
      );
    }
    if (row.kind != BeaconRoomMessageAttachmentKind.file ||
        row.fileUrl == null ||
        row.fileUrl!.isEmpty) {
      throw const IdWrongException(
        description: 'Not a downloadable file attachment',
      );
    }
    await _requireReadableAttachment(row, userId);
    final bytes = await _remoteStorage.getObject(row.fileUrl!);
    final name = row.fileName.trim().isEmpty ? 'download' : row.fileName.trim();
    return (bytes: bytes, mime: row.mime, fileName: name);
  }

  /// A message attachment of either kind, for a viewer who may read its
  /// message.
  Future<BeaconRoomMessageAttachmentRecord> messageAttachment({
    required String userId,
    required String attachmentId,
  }) async {
    final row = await _room.getRoomMessageAttachmentById(attachmentId);
    if (row == null) {
      throw IdNotFoundException(
        id: attachmentId,
        description: 'Attachment not found',
      );
    }
    await _requireReadableAttachment(row, userId);
    return row;
  }

  /// [messageAttachment] with its stored bytes and its message's author.
  /// [ownOnly] refuses a file on another member's message before its bytes
  /// are fetched.
  Future<
    ({
      BeaconRoomMessageAttachmentRecord attachment,
      Uint8List bytes,
      String? authorId,
    })
  >
  readMessageAttachment({
    required String userId,
    required String attachmentId,
    bool ownOnly = false,
  }) async {
    final row = await messageAttachment(
      userId: userId,
      attachmentId: attachmentId,
    );
    final message = await _room.getRoomMessageById(row.messageId);
    if (ownOnly && message?.authorId != userId) {
      throw const UnauthorizedException(
        description: 'Discussion read permission required',
      );
    }
    final bytes = await uploadedAttachmentBytes((
      imageId: row.imageId,
      storagePath: row.fileUrl,
      mime: row.mime,
      sizeBytes: row.sizeBytes,
      displayName: row.fileName,
    ));
    return (attachment: row, bytes: bytes, authorId: message?.authorId);
  }

  Future<void> _requireReadableAttachment(
    BeaconRoomMessageAttachmentRecord row,
    String userId,
  ) async {
    final msg = await _room.getRoomMessageById(row.messageId);
    if (msg == null) {
      throw IdNotFoundException(id: row.id, description: 'Message missing');
    }
    await _rejectDisabledScope(
      beaconId: msg.beaconId,
      threadScopeId: msg.threadItemId,
    );
    final roomOk = await _canMutateMessage(
      beaconId: msg.beaconId,
      userId: userId,
      msg: msg,
      write: false,
    );
    if (!roomOk) {
      throw const UnauthorizedException(description: 'Room access required');
    }
  }

  /// A copied fact's file has no message: it is readable exactly when its
  /// fact is.
  Future<({Uint8List bytes, String mime, String fileName})>
  _downloadCopiedFactFile({
    required String userId,
    required String attachmentId,
  }) async {
    final file = await _factCards.findCopiedFactFile(
      attachmentId: attachmentId,
    );
    if (file == null) {
      throw IdNotFoundException(
        id: attachmentId,
        description: 'Attachment not found',
      );
    }
    final access = await _factCards.loadRoomAccess(
      beaconId: file.beaconId,
      userId: userId,
    );
    if (!access.canReadFact(status: file.status, visibility: file.visibility)) {
      throw const UnauthorizedException(description: 'Room access required');
    }
    final bytes = await _remoteStorage.getObject(file.fileKey);
    final name = file.fileName.trim().isEmpty
        ? 'download'
        : file.fileName.trim();
    return (bytes: bytes, mime: file.mime, fileName: name);
  }

  Future<void> _addAttachmentBytesToMessage({
    required String beaconId,
    required String userId,
    required String messageId,
    required String mutatingUserId,
    required Uint8List bytes,
    String? uploadFilename,
    String? uploadMimeType,
    String? attachmentId,
  }) async {
    final count = await _room.countAttachmentsForMessage(messageId);
    if (count >= kMaxRoomMessageAttachments) {
      throw const AttachmentLimitReachedException();
    }
    final position = count;
    final uniqueFile = await _postAuthorId(beaconId) != null;
    await _uploadAttachment(
      userId: userId,
      bytes: bytes,
      uploadFilename: uploadFilename,
      uploadMimeType: uploadMimeType,
      uniqueFile: uniqueFile,
      onUploaded: (attachment) async {
        try {
          await _insertUploadedAttachment(
            messageId: messageId,
            mutatingUserId: mutatingUserId,
            attachment: attachment,
            position: position,
            attachmentId: attachmentId,
          );
        } catch (error) {
          if (_hierarchyRepository.isReadOnlyRoomWriteError(error)) {
            await _compensateAttachment(
              attachment,
              userId,
              uniqueFile: uniqueFile,
            );
          }
          rethrow;
        }
        await scheduleAttachmentHash(attachment);
      },
    );
  }

  /// Completes upload I/O before a caller opens its message transaction.
  Future<UploadedRoomAttachment?> prepareMessageAttachment({
    required String userId,
    required Stream<Uint8List> bytes,
    String? uploadFilename,
    String? uploadMimeType,
  }) async {
    final payload = await readUint8StreamWithLimit(
      bytes,
      kMaxRoomMessageAttachmentBytes,
    );
    if (payload.isEmpty) return null;
    return _uploadAttachment(
      userId: userId,
      bytes: payload,
      uploadFilename: uploadFilename,
      uploadMimeType: uploadMimeType,
      uniqueFile: true,
      onUploaded: Future.value,
    );
  }

  /// Releases the storage of [attachment] after the row that referenced it
  /// is gone (committed): images go to the image-object GC, files are
  /// removed from storage.
  Future<void> discardUploadedAttachment(
    UploadedRoomAttachment attachment, {
    required String userId,
  }) => _releaseStorage(attachment, userId, uniqueFile: true);

  /// Undoes an upload from [prepareMessageAttachment] whose save failed:
  /// its storage and the daily quota it reserved.
  Future<void> discardUnsavedAttachment(
    UploadedRoomAttachment attachment, {
    required String userId,
  }) => _compensateAttachment(attachment, userId, uniqueFile: true);

  /// The stored bytes of an upload, from the image store or file storage.
  Future<Uint8List> uploadedAttachmentBytes(
    UploadedRoomAttachment attachment,
  ) {
    if (attachment.imageId case final imageId?) {
      return _imageRepository.get(id: imageId);
    }
    if (attachment.storagePath case final path?) {
      return _remoteStorage.getObject(path);
    }
    throw const IdWrongException(description: 'Attachment has no content');
  }

  Future<T> _uploadAttachment<T>({
    required String userId,
    required Uint8List bytes,
    required bool uniqueFile,
    required Future<T> Function(UploadedRoomAttachment) onUploaded,
    String? uploadFilename,
    String? uploadMimeType,
  }) async {
    final displayName = attachmentDisplayName(uploadFilename ?? 'file');
    var mime = _normalizeAttachmentMime(uploadMimeType, displayName);
    final sniffedMime = inferImageMimeFromLeadingBytes(bytes);
    if (sniffedMime != null) {
      mime = sniffedMime;
    }
    final useImagePipeline =
        sniffedMime != null || _attachmentLooksLikeImage(mime, displayName);
    if (useImagePipeline) {
      final imageId = await _imageRepository.put(
        authorId: userId,
        bytes: Stream.value(bytes),
      );
      return onUploaded((
        imageId: imageId,
        storagePath: null,
        mime: mime,
        sizeBytes: bytes.length,
        displayName: displayName,
      ));
    }

    // Image attachments reserve quota inside ImageRepository.put.
    await _uploadQuota.reserveUploadBytes(
      userId: userId,
      bytes: bytes.length,
      dailyCapBytes: env.uploadDailyCapBytes,
    );
    final key = roomAttachmentStorageKey(bytes);
    final acl = env.kS3PutObjectAclValue;
    Future<T> putThenPublish(String storagePath) async {
      await _remoteStorage.putObject(
        storagePath,
        Stream.value(bytes),
        metadata: {
          kHeaderContentType: mime,
          'x-amz-acl': ?acl,
        },
      );
      return onUploaded((
        imageId: null,
        storagePath: storagePath,
        mime: mime,
        sizeBytes: bytes.length,
        displayName: displayName,
      ));
    }

    // A reusable key must not be collected between PUT and publication.
    if (_room case final RoomFileUploadReservationPort reservations
        when !uniqueFile) {
      return reservations.withReservedFilePath(key, putThenPublish);
    }
    return putThenPublish(uniqueFile ? '$key/${generateId("A")}' : key);
  }

  /// An upload that was never saved costs neither storage nor quota.
  Future<void> _compensateAttachment(
    UploadedRoomAttachment attachment,
    String userId, {
    required bool uniqueFile,
  }) async {
    await _releaseStorage(attachment, userId, uniqueFile: uniqueFile);
    await _uploadQuota.releaseUploadBytes(
      userId: userId,
      bytes: attachment.sizeBytes,
    );
  }

  Future<void> _releaseStorage(
    UploadedRoomAttachment attachment,
    String userId, {
    required bool uniqueFile,
  }) async {
    if (attachment.imageId case final imageId?) {
      await _imageRepository.compensateOrphanedUpload(
        imageId: imageId,
        authorId: userId,
      );
    } else if (uniqueFile && attachment.storagePath != null) {
      final path = attachment.storagePath!;
      await _remoteStorage.removeObject(path);
    }
  }

  Future<void> _insertUploadedAttachment({
    required String messageId,
    required String mutatingUserId,
    required UploadedRoomAttachment attachment,
    int? position,
    String? attachmentId,
  }) async {
    final resolvedPosition =
        position ?? await _room.countAttachmentsForMessage(messageId);
    if (resolvedPosition >= kMaxRoomMessageAttachments) {
      throw const AttachmentLimitReachedException();
    }
    final savedId = attachmentId ?? generateId('A');
    if (attachment.imageId case final imageId?) {
      await _room.insertRoomMessageAttachmentImage(
        attachmentId: savedId,
        messageId: messageId,
        position: resolvedPosition,
        imageId: imageId,
        mime: attachment.mime,
        sizeBytes: attachment.sizeBytes,
        displayName: attachment.displayName,
        mutatingUserId: mutatingUserId,
      );
    } else {
      await _room.insertRoomMessageAttachmentFile(
        attachmentId: savedId,
        messageId: messageId,
        position: resolvedPosition,
        storagePath: attachment.storagePath!,
        mime: attachment.mime,
        sizeBytes: attachment.sizeBytes,
        displayName: attachment.displayName,
        mutatingUserId: mutatingUserId,
      );
    }
  }

  /// Call after the outer transaction commits when deferring message hashing.
  Future<void> scheduleAttachmentHash(
    UploadedRoomAttachment? attachment,
  ) async {
    final imageId = attachment?.imageId;
    if (imageId == null) return;
    await _tasksRepository.schedule(
      TaskEntity(details: TaskCalculateImageHashDetails(imageId: imageId)),
    );
  }

  static bool _attachmentLooksLikeImage(String mime, String fileLabel) {
    return mime.toLowerCase().trim().startsWith('image/') ||
        _normalizeAttachmentMime(null, fileLabel).startsWith('image/');
  }

  static String _normalizeAttachmentMime(String? rawMime, String fileLabel) {
    final t = rawMime?.trim();
    if (t != null && t.isNotEmpty) {
      return t;
    }
    final dot = fileLabel.lastIndexOf('.');
    return attachmentMimeFromExtension(
      dot < 0 ? '' : fileLabel.substring(dot + 1),
    );
  }

  static const pollTypes = ['single', 'multiple', 'range'];

  Future<Map<String, Object?>> createPoll({
    required String beaconId,
    required String userId,
    required String question,
    required List<String> variants,
    String? pollType,
    bool? isAnonymous,
    bool? allowRevote,
  }) async {
    return _translateRoomWriteError(() async {
      final allowed = await _canUseRoom(beaconId: beaconId, userId: userId);
      if (!allowed) {
        throw const UnauthorizedException(description: 'Room access required');
      }
      await _rejectOrdinaryUserWritesForLifecycle(beaconId);
      await _room.enforceMessageRateLimit(
        userId: userId,
        env: env,
        logger: logger,
      );
      final trimmedQuestion = question.trim();
      if (trimmedQuestion.isEmpty) {
        throw const InvalidPollException(
          description: 'Poll question is required',
        );
      }
      final validVariants = variants
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toList();
      if (validVariants.length < 2) {
        throw const InvalidPollException(
          description: 'At least 2 poll variants required',
        );
      }
      final seenVariants = <String>{};
      for (final v in validVariants) {
        final key = v.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
        if (!seenVariants.add(key)) {
          throw const PollDuplicateVariantException();
        }
      }
      final resolvedPollType = pollType ?? 'single';
      if (!pollTypes.contains(resolvedPollType)) {
        throw const InvalidPollException(description: 'Invalid poll type');
      }
      final pollingId = await _pollingRepository.createWithVariants(
        authorId: userId,
        question: trimmedQuestion,
        variants: validVariants,
        pollType: resolvedPollType,
        isAnonymous: isAnonymous ?? true,
        allowRevote: allowRevote ?? true,
      );
      return _room.insertAndEnrichPollMessage(
        beaconId: beaconId,
        authorId: userId,
        linkedPollingId: pollingId,
        viewerUserId: userId,
      );
    });
  }

  Future<CoordinationItemRecord?> _findOpenCoordinationBlocker(
    String beaconId, {
    required String viewerUserId,
  }) async {
    final rows = await _items.listByBeacon(
      beaconId,
      viewerUserId: viewerUserId,
      kind: CoordinationItemKind.blocker.smallintValue,
      status: CoordinationItemStatus.open.smallintValue,
    );
    return rows.isEmpty ? null : rows.first.item;
  }

  Map<String, Object?> _unreadBatchFields(RoomUnreadSummary? unread) => {
    'roomUnreadCount': (unread ?? RoomUnreadSummary.none).total,
    'questionsUnreadCount': (unread ?? RoomUnreadSummary.none).questions,
    'unreadRoom': unread?.oldestRoom,
  };

  Map<String, Object?> _emptyOpenBlockerBatchFields() => {
    'openBlockerCreatorId': null,
    'openBlockerTargetPersonId': null,
    'openBlockerResponsibleUserId': null,
    'openBlockerCreatedAt': null,
    'openBlockerCreatorDisplayName': null,
    'openBlockerCreatorImageId': null,
    'openBlockerCreatorHasPicture': false,
  };

  Map<String, Object?> _openBlockerBatchFields(
    CoordinationItemRecord? openBlocker, {
    required String creatorDisplayName,
    required String? creatorImageId,
    required bool creatorHasPicture,
  }) {
    if (openBlocker == null) {
      return _emptyOpenBlockerBatchFields();
    }
    final creatorId = openBlocker.creatorId;
    final target = openBlocker.targetPersonId;
    final responsible = target != null && target.isNotEmpty
        ? target
        : creatorId;
    return {
      'openBlockerCreatorId': creatorId,
      'openBlockerTargetPersonId': target,
      'openBlockerResponsibleUserId': responsible,
      'openBlockerCreatedAt': openBlocker.createdAt.toUtc().toIso8601String(),
      'openBlockerCreatorDisplayName': creatorDisplayName,
      'openBlockerCreatorImageId': creatorImageId,
      'openBlockerCreatorHasPicture': creatorHasPicture,
    };
  }
}
