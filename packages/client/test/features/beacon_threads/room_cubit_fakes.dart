import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/data/service/network_reachability.dart';
import 'package:tentura/data/service/user_presence_service.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/realtime/realtime_room_message_paint.dart';
import 'package:tentura/domain/entity/realtime/realtime_seen_peer.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_plan/domain/use_case/beacon_plan_case.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/domain/entity/room_typing_signal.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';

import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const kRoomCubitFakeBeaconId = 'b-send-test';
const kRoomCubitFakeMyUserId = 'me-send';

class FakeBeaconThreadsRepository extends Fake
    implements BeaconThreadsRepository {
  FakeBeaconThreadsRepository({required this.userId});

  final String userId;

  List<RoomMessage> messages = [];
  Object? createMessageError;
  Object? addAttachmentError;
  int createMessageCalls = 0;

  /// The idempotency key of each createMessage call, in order (#654).
  final clientMessageIds = <String?>[];
  Exception? createPollError;
  int createPollCalls = 0;
  int addAttachmentCalls = 0;
  int fetchMessagesCallCount = 0;
  int fetchParticipantsCallCount = 0;
  String? lastReplyToMessageId;
  String? lastQuotedFactCardId;
  int? lastQuotedFactRevisionSeq;

  /// Blocks [createMessage] until completed (stale reply-target race tests).
  Completer<void>? createMessageGate;

  final Map<String, RoomMessage> fetchMessageTargetsById = {};
  Object? fetchMessageTargetError;

  /// When set, the next [fetchMessages] awaits this before returning.
  /// The message list is captured at gate entry (query-issue time).
  Completer<void>? fetchMessagesCompleter;

  /// When set, the next [fetchParticipants] awaits this before returning.
  Completer<void>? fetchParticipantsCompleter;

  List<BeaconParticipant>? participants;

  List<RoomReadWatermark> mainRoomReadWatermarks = const [];
  Object? fetchMainRoomReadWatermarksError;
  int fetchMainRoomReadWatermarksCallCount = 0;

  int deleteMessageCalls = 0;
  Object? deleteMessageError;
  Completer<void>? deleteMessageGate;

  final _roomInvalidations =
      StreamController<BeaconRoomInvalidation>.broadcast();

  void emitInvalidation(
    BeaconRoomEntityType entityType, {
    RealtimeOperation? operation,
    String? messageId,
    RealtimeRoomMessagePaint? paint,
    RealtimeSeenPeer? seenPeer,
  }) {
    _roomInvalidations.add(
      BeaconRoomInvalidation(
        beaconId: kRoomCubitFakeBeaconId,
        entityType: entityType,
        operation: operation,
        messageId: messageId,
        paint: paint,
        seenPeer: seenPeer,
      ),
    );
  }

  @override
  Stream<String> get beaconRoomRefresh => const Stream.empty();

  @override
  Stream<RoomTypingSignal> get roomTypingSignals => const Stream.empty();

  @override
  void sendRoomTyping({required String beaconId, required bool typing}) {}

  @override
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _roomInvalidations.stream;

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) async {
    fetchMessagesCallCount++;
    final snapshot = List<RoomMessage>.of(messages);
    final gate = fetchMessagesCompleter;
    if (gate != null) {
      fetchMessagesCompleter = null;
      await gate.future;
    }
    return snapshot;
  }

  @override
  Future<RoomMessage?> fetchMessageTarget({
    required String beaconId,
    required String messageId,
  }) async {
    final error = fetchMessageTargetError;
    if (error != null) {
      if (error is Exception) throw error;
      if (error is Error) throw error;
      throw StateError(error.toString());
    }
    return fetchMessageTargetsById[messageId];
  }

  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) async {
    fetchParticipantsCallCount++;
    final gate = fetchParticipantsCompleter;
    if (gate != null) {
      fetchParticipantsCompleter = null;
      await gate.future;
    }
    final configured = participants;
    if (configured != null) return configured;
    if (userId.isEmpty) return const [];
    return [
      BeaconParticipant(
        id: 'p1',
        beaconId: beaconId,
        userId: userId,
        role: 0,
        status: 0,
        roomAccess: 1,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    ];
  }

  @override
  Future<void> deleteMessage({
    required String beaconId,
    required String messageId,
  }) async {
    deleteMessageCalls++;
    final gate = deleteMessageGate;
    if (gate != null) {
      deleteMessageGate = null;
      await gate.future;
    }
    final error = deleteMessageError;
    if (error != null) {
      if (error is Exception) throw error;
      if (error is Error) throw error;
      throw StateError(error.toString());
    }
  }

  @override
  Future<List<RoomReadWatermark>> fetchMainRoomReadWatermarks(
    String beaconId,
  ) async {
    fetchMainRoomReadWatermarksCallCount++;
    final error = fetchMainRoomReadWatermarksError;
    if (error != null) {
      if (error is Exception) throw error;
      if (error is Error) throw error;
      throw StateError(error.toString());
    }
    return mainRoomReadWatermarks;
  }

  @override
  Future<BeaconRoomState> fetchBeaconRoomState(String beaconId) async =>
      BeaconRoomState(beaconId: beaconId, updatedAt: DateTime.utc(2026));

  @override
  Future<DateTime> markThreadSeen({
    required String beaconId,
    required String threadId,
    required DateTime readThroughAt,
  }) async => readThroughAt;

  @override
  Future<void> createPoll({
    required String beaconId,
    required String question,
    required List<String> variants,
    String pollType = 'single',
    bool isAnonymous = true,
    bool allowRevote = true,
  }) async {
    createPollCalls++;
    final error = createPollError;
    if (error != null) throw error;
  }

  @override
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
    createMessageCalls++;
    clientMessageIds.add(clientMessageId);
    lastReplyToMessageId = replyToMessageId;
    lastQuotedFactCardId = quotedFactCardId;
    lastQuotedFactRevisionSeq = quotedFactRevisionSeq;
    final gate = createMessageGate;
    if (gate != null) {
      await gate.future;
    }
    final error = createMessageError;
    if (error != null) throw error;
    return 'msg-created';
  }

  @override
  Future<void> addMessageAttachment({
    required String beaconId,
    required String messageId,
    required RoomPendingUpload upload,
  }) async {
    addAttachmentCalls++;
    final error = addAttachmentError;
    if (error != null) throw error;
  }

  @override
  Future<void> dispose() => _roomInvalidations.close();
}

class FakeBeaconFactCardRepository extends Fake
    implements BeaconFactCardRepository {
  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) async => [];
}

class FakeBeaconRoomHintsRepository extends Fake
    implements BeaconRoomHintsRepository {}

class FakePollingRepository extends Fake implements PollingRepository {}

class MockProfileCubitForRoom extends Mock implements ProfileCubit {
  MockProfileCubitForRoom(String userId) : _userId = userId;
  final String _userId;

  @override
  ProfileState get state => ProfileState(
    profile: Profile(id: _userId, displayName: 'T'),
  );

  @override
  Stream<ProfileState> get stream => Stream.value(state);
}

RoomPendingUpload roomCubitFakeUpload(String fileName) => RoomPendingUpload(
  bytes: Uint8List.fromList([1, 2, 3]),
  fileName: fileName,
  mimeType: 'application/octet-stream',
);

PresenceRepository roomCubitFakePresenceRepository() => PresenceRepository(
  UserPresenceService.forTesting(
    messages: const Stream.empty(),
    connectionState: const Stream.empty(),
    send: (_) {},
  ),
);

BeaconThreadsCase roomCubitMakeCase(
  BeaconThreadsRepository room, {
  RealtimeSyncCase? realtimeSyncCase,
  RoomReadWatermarkStore? watermarkStore,
}) => BeaconThreadsCase(
  room,
  FakeBeaconFactCardRepository(),
  FakePollingRepository(),
  FakeBeaconRoomHintsRepository(),
  watermarkStore ?? RoomReadWatermarkStore.testing(),
  realtimeSyncCase ?? buildTestRealtimeSync().case_,
);

void registerRoomCubitProfileCubit(String userId) {
  final getIt = GetIt.instance;
  if (getIt.isRegistered<ProfileCubit>()) {
    // ignore: discarded_futures -- GetIt.unregister returns FutureOr; unregister is best-effort before re-register.
    getIt.unregister<ProfileCubit>();
  }
  getIt.registerSingleton<ProfileCubit>(MockProfileCubitForRoom(userId));
  addTearDown(() {
    if (getIt.isRegistered<ProfileCubit>()) {
      // ignore: discarded_futures -- GetIt.unregister returns FutureOr; teardown does not need to await dispose.
      getIt.unregister<ProfileCubit>();
    }
  });
}

void registerOfflineRoomReachability() {
  final reachability = NetworkReachability.forTesting(initialOnline: false);
  GetIt.I.registerSingleton<NetworkReachabilityPort>(
    reachability,
    dispose: (_) => reachability.dispose(),
  );
  addTearDown(() => GetIt.I.unregister<NetworkReachabilityPort>());
}

Future<RoomState> awaitRoomCubitLoad(RoomCubit cubit) =>
    cubit.stream.firstWhere((s) => s.status is! StateIsLoading);

RoomCubit roomCubitForTest(
  FakeBeaconThreadsRepository fakeRoom, {
  UiEffectPort? effects,
  RealtimeSyncCase? realtimeSyncCase,
  RoomReadWatermarkStore? watermarkStore,
  BeaconThreadsCase? beaconRoomCase,
  BeaconPlanCase? planCase,
  String Function()? newPlanStepId,
}) => RoomCubit(
  beaconId: kRoomCubitFakeBeaconId,
  planCase: planCase,
  newPlanStepId: newPlanStepId,
  beaconRoomCase:
      beaconRoomCase ??
      roomCubitMakeCase(
        fakeRoom,
        realtimeSyncCase: realtimeSyncCase,
        watermarkStore: watermarkStore,
      ),
  coordinationItemRoomSync: CoordinationItemRoomSync(),
  presenceRepository: roomCubitFakePresenceRepository(),
  effects: effects ?? FakeUiEffectPort(),
);
