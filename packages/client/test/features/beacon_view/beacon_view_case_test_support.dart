import 'dart:async';

import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/data/service/user_presence_service.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/env.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_activity_event_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/beacon_room_invalidation.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/beacon_display_repository.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/features/beacon_view/domain/use_case/beacon_view_case.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/forward/domain/entity/placeholder_forward.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/my_work/data/repository/archive_repository.dart';
import 'package:tentura/features/polling/data/repository/polling_repository.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';

import '../../support/test_realtime_sync.dart';

typedef FakeHelpOfferCoordinationRow = ({
  String beaconId,
  String userId,
  Profile user,
  String message,
  String? helpType,
  String? roleLabel,
  int status,
  String? withdrawReason,
  DateTime createdAt,
  DateTime updatedAt,
  DateTime? editedAt,
  int? responseType,
  DateTime? responseUpdatedAt,
  String? responseAuthorUserId,
  int? roomAccess,
  int? admissionAction,
  String? lastDeclineReason,
  String? lastRemoveReason,
  int stakeState,
  int offerKind,
  bool isDirectAuthorForward,
  String? authorSeenAt,
});

Never _throwTestError(Object error) {
  if (error is Exception) {
    throw error;
  }
  if (error is Error) {
    throw error;
  }
  throw StateError(error.toString());
}

class FakeBeaconViewPostsRepository implements PostsRepositoryPort {
  @override
  Future<List<PostSummary>> myPosts() async => const [];

  @override
  Future<PostSummary?> postSummary(String id) async => null;
}

class FakeBeaconViewForwardRepository implements ForwardRepository {
  final _forwardChanges = StreamController<String>.broadcast();
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final notifiedHelpOfferEvents = <HelpOfferEvent>[];

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  void emitForwardCompleted(String beaconId) => _forwardChanges.add(beaconId);

  void emitHelpOfferChange(HelpOfferEvent event) =>
      _helpOfferChanges.add(event);

  @override
  void notifyHelpOfferChanged(HelpOfferEvent event) {
    notifiedHelpOfferEvents.add(event);
    emitHelpOfferChange(event);
  }

  @override
  Future<void> dispose() async {
    await _forwardChanges.close();
    await _helpOfferChanges.close();
  }

  @override
  Future<ForwardTrailDetails> fetchTrailDetails({
    required String beaconId,
    required bool includePlaceholders,
  }) async => (
    reasonsByEdge: await fetchReasonsByBeacon(beaconId: beaconId),
    placeholders: const <PlaceholderForward>[],
  );

  Future<Map<String, List<String>>> fetchReasonsByBeacon({
    required String beaconId,
  }) => throw UnimplementedError('fetchReasonsByBeacon');

  /// The view load asks for involvement on a beacon it already has. Stubs
  /// still override [fetchBeaconInvolvement].
  @override
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(Beacon beacon) =>
      fetchBeaconInvolvement(beaconId: beacon.id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconDisplayRepository implements BeaconDisplayRepository {
  FakeBeaconDisplayRepository({this.rows = const []});

  final List<BeaconDisplayStatusDto> rows;

  @override
  Future<List<BeaconDisplayStatusDto>> fetchDisplayStatuses(
    List<String> beaconIds,
  ) async => [
    for (final row in rows)
      if (beaconIds.contains(row.beaconId)) row,
  ];

  @override
  Future<BeaconDisplayStatusDto?> fetchDisplayStatusWithPendingForwards(
    String beaconId,
  ) async => (await fetchDisplayStatuses([beaconId])).firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class TrackingBeaconRepository implements BeaconRepository {
  final _changes = StreamController<RepositoryEvent<Beacon>>.broadcast();
  final publishDraftCalls = <String>[];
  final refreshAndNotifyCalls = <String>[];
  int fetchByIdCalls = 0;
  int fetchAdmittedHelpersCalls = 0;
  Future<Beacon> Function(String id)? fetchByIdHandler;
  Future<List<Profile>> Function(String id)? fetchAdmittedHelpersHandler;

  @override
  Stream<RepositoryEvent<Beacon>> get changes => _changes.stream;

  void emitInvalidation(String beaconId) {
    _changes.add(
      RepositoryEventInvalidate(Beacon.empty.copyWith(id: beaconId)),
    );
  }

  void emitUpdate(Beacon beacon) {
    _changes.add(RepositoryEventUpdate(beacon));
  }

  @override
  Future<void> dispose() => _changes.close();

  @override
  Future<Beacon> fetchBeaconById(String id) async {
    fetchByIdCalls++;
    if (fetchByIdHandler != null) {
      return fetchByIdHandler!(id);
    }
    throw UnimplementedError('fetchBeaconById');
  }

  @override
  Future<List<Profile>> fetchAdmittedHelpers(String id) async {
    fetchAdmittedHelpersCalls++;
    if (fetchAdmittedHelpersHandler != null) {
      return fetchAdmittedHelpersHandler!(id);
    }
    return const [];
  }

  @override
  Future<void> publishDraft(String id) async {
    publishDraftCalls.add(id);
  }

  @override
  Future<void> refreshAndNotify(String id) async {
    refreshAndNotifyCalls.add(id);
  }

  @override
  void notifyUpdated(Beacon beacon) => emitUpdate(beacon);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewClosureRepository implements ClosureRepository {
  @override
  Future<BeaconCloseResult> beaconClose({required String beaconId}) async =>
      BeaconCloseResult(beaconId: beaconId, state: 1);

  @override
  Future<BeaconLifecycleMutationResult> beaconCancel(String beaconId) async =>
      BeaconLifecycleMutationResult(beaconId: beaconId, state: 1);

  @override
  Future<BeaconExtendReviewResult> beaconExtendReview(String beaconId) async =>
      BeaconExtendReviewResult(
        beaconId: beaconId,
        closesAt: '2099-01-01T00:00:00.000Z',
      );

  @override
  Future<BeaconLifecycleMutationResult> beaconReopen(String beaconId) async =>
      BeaconLifecycleMutationResult(beaconId: beaconId, state: 1);

  @override
  Future<BeaconLifecycleMutationResult> beaconCloseNow(String beaconId) async =>
      BeaconLifecycleMutationResult(beaconId: beaconId, state: 1);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewArchiveRepository implements ArchiveRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewCoordinationRepository implements CoordinationRepository {
  FakeBeaconViewCoordinationRepository({
    this.enrichmentDelay = Duration.zero,
    this.enrichmentError,
    List<FakeHelpOfferCoordinationRow>? rows,
  }) : rows = rows ?? const [];

  /// Mutable so tests can slow enrichment after the initial load settles.
  Duration enrichmentDelay;
  final Object? enrichmentError;
  final List<FakeHelpOfferCoordinationRow> rows;
  final setBeaconStatusCalls = <({String beaconId, int status})>[];
  final setCoordinationResponseCalls =
      <
        ({
          String beaconId,
          String offerUserId,
          int responseType,
          bool inviteToRoom,
          bool removeFromRoom,
        })
      >[];
  final acceptHelpOfferCalls = <({String beaconId, String offerUserId})>[];
  final declineHelpOfferCalls =
      <({String beaconId, String offerUserId, String reason})>[];
  final removeFromRoomCalls =
      <({String beaconId, String offerUserId, String reason})>[];
  final keepHelpOfferStandbyCalls = <({String beaconId, String offerUserId})>[];

  final peopleSeenBeaconIds = <String>[];

  @override
  Future<List<FakeHelpOfferCoordinationRow>> fetchHelpOffersWithCoordination({
    required String beaconId,
  }) async {
    await Future<void>.delayed(enrichmentDelay);
    if (enrichmentError != null) _throwTestError(enrichmentError!);
    return rows;
  }

  @override
  Future<FakeHelpOfferCoordinationRow?> fetchMyHelpOffer({
    required String beaconId,
  }) async => null;

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> setBeaconStatus({
    required String beaconId,
    required int status,
  }) async {
    setBeaconStatusCalls.add((beaconId: beaconId, status: status));
    return (status: BeaconStatus.open, updatedAt: DateTime.utc(2026));
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> setCoordinationResponse({
    required String beaconId,
    required String offerUserId,
    required int responseType,
    required bool inviteToRoom,
    required bool removeFromRoom,
  }) async {
    setCoordinationResponseCalls.add((
      beaconId: beaconId,
      offerUserId: offerUserId,
      responseType: responseType,
      inviteToRoom: inviteToRoom,
      removeFromRoom: removeFromRoom,
    ));
    return (status: BeaconStatus.open, updatedAt: DateTime.utc(2026));
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> acceptHelpOffer({
    required String beaconId,
    required String offerUserId,
  }) async {
    acceptHelpOfferCalls.add((beaconId: beaconId, offerUserId: offerUserId));
    return (status: BeaconStatus.open, updatedAt: DateTime.utc(2026));
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> declineHelpOffer({
    required String beaconId,
    required String offerUserId,
    required String reason,
  }) async {
    declineHelpOfferCalls.add((
      beaconId: beaconId,
      offerUserId: offerUserId,
      reason: reason,
    ));
    return (status: BeaconStatus.open, updatedAt: DateTime.utc(2026));
  }

  @override
  Future<({BeaconStatus status, DateTime? updatedAt})> removeFromRoom({
    required String beaconId,
    required String offerUserId,
    required String reason,
  }) async {
    removeFromRoomCalls.add((
      beaconId: beaconId,
      offerUserId: offerUserId,
      reason: reason,
    ));
    return (status: BeaconStatus.open, updatedAt: DateTime.utc(2026));
  }

  @override
  Future<bool> keepHelpOfferStandby({
    required String beaconId,
    required String offerUserId,
  }) async {
    keepHelpOfferStandbyCalls.add((
      beaconId: beaconId,
      offerUserId: offerUserId,
    ));
    return true;
  }

  // Default markBeaconPeopleSeen via noSuchMethod (not a concrete override)
  // so subclasses can still intercept the raw Invocation.
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName != #markBeaconPeopleSeen) {
      return super.noSuchMethod(invocation);
    }
    peopleSeenBeaconIds.add(invocation.positionalArguments.single as String);
    return Future<DateTime>.value(DateTime.utc(2026, 9, 1));
  }
}

class FakeBeaconViewInboxRepository implements InboxRepository {
  FakeBeaconViewInboxRepository({this.status});

  InboxItemStatus? status;

  @override
  Future<
    ({
      InboxItemStatus? status,
      InboxProvenance provenance,
      String latestNotePreview,
    })
  >
  fetchInboxContextForBeacon(String beaconId) async => (
    status: status,
    provenance: InboxProvenance.empty,
    latestNotePreview: '',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewActivityEventRepository
    implements BeaconActivityEventRepository {
  FakeBeaconViewActivityEventRepository({this.listError});

  final Object? listError;

  @override
  Future<List<BeaconActivityEvent>> list({required String beaconId}) async {
    if (listError != null) _throwTestError(listError!);
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewFactCardRepository implements BeaconFactCardRepository {
  FakeBeaconViewFactCardRepository({
    this.listError,
    List<BeaconFactCard>? cards,
    this.listHold,
  }) : cards = cards ?? [];

  final Object? listError;
  List<BeaconFactCard> cards;
  Completer<void>? listHold;
  int listCalls = 0;
  final removedIds = <String>[];
  final correctedIds = <String>[];
  final visibilityUpdates = <String, int>{};
  final pins =
      <
        ({
          String beaconId,
          String factText,
          int visibility,
          String? sourceMessageId,
        })
      >[];
  Object? pinError;

  /// Errors thrown by the next pins, one per call, before [pinError].
  final pinErrorsOnce = <Object>[];
  int pinCalls = 0;

  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) async {
    listCalls++;
    final hold = listHold;
    if (hold != null) await hold.future;
    if (listError != null) _throwTestError(listError!);
    return List<BeaconFactCard>.from(cards);
  }

  @override
  Future<int> correct({
    required String beaconId,
    required String factCardId,
    required String newText,
    required int baseRevisionSeq,
    String? attachmentsJson,
  }) async {
    correctedIds.add(factCardId);
    return baseRevisionSeq + 1;
  }

  @override
  Future<void> remove({
    required String beaconId,
    required String factCardId,
  }) async {
    removedIds.add(factCardId);
  }

  @override
  Future<void> setVisibility({
    required String beaconId,
    required String factCardId,
    required int visibility,
  }) async {
    visibilityUpdates[factCardId] = visibility;
  }

  @override
  Future<void> pin({
    required String beaconId,
    required String factText,
    required int visibility,
    String? sourceMessageId,
  }) async {
    pinCalls++;
    if (pinErrorsOnce.isNotEmpty) _throwTestError(pinErrorsOnce.removeAt(0));
    if (pinError != null) _throwTestError(pinError!);
    pins.add((
      beaconId: beaconId,
      factText: factText,
      visibility: visibility,
      sourceMessageId: sourceMessageId,
    ));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewRoomRepository implements BeaconThreadsRepository {
  FakeBeaconViewRoomRepository({
    this.enrichmentDelay = Duration.zero,
    this.participants = const [],
    BeaconRoomState? roomState,
  }) : roomState =
           roomState ??
           BeaconRoomState(
             beaconId: '',
             updatedAt: DateTime.utc(2026, 9, 15),
           );

  Duration enrichmentDelay;
  List<BeaconParticipant> participants;
  BeaconRoomState roomState;
  int fetchBeaconRoomStateCalls = 0;
  int fetchParticipantsCalls = 0;
  String nextMessageId = 'Mcreated01';
  Object? createError;
  final createdMessages =
      <
        ({
          String beaconId,
          String body,
          String? threadItemId,
          RoomPendingUpload? firstAttachment,
        })
      >[];
  final addedAttachments =
      <
        ({
          String beaconId,
          String messageId,
          RoomPendingUpload upload,
        })
      >[];

  final _roomInvalidations =
      StreamController<BeaconRoomInvalidation>.broadcast();

  @override
  Stream<String> get beaconRoomRefresh =>
      _roomInvalidations.stream.map((e) => e.beaconId);

  @override
  Stream<BeaconRoomInvalidation> get beaconRoomInvalidations =>
      _roomInvalidations.stream;

  void emitRoomInvalidation(BeaconRoomInvalidation invalidation) {
    _roomInvalidations.add(invalidation);
  }

  @override
  Future<List<BeaconParticipant>> fetchParticipants(String beaconId) async {
    fetchParticipantsCalls++;
    await Future<void>.delayed(enrichmentDelay);
    return participants;
  }

  @override
  Future<BeaconRoomState> fetchBeaconRoomState(String beaconId) async {
    fetchBeaconRoomStateCalls++;
    return roomState.copyWith(beaconId: beaconId);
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
    if (createError != null) _throwTestError(createError!);
    createdMessages.add((
      beaconId: beaconId,
      body: body,
      threadItemId: threadItemId,
      firstAttachment: firstAttachment,
    ));
    return nextMessageId;
  }

  @override
  Future<void> addMessageAttachment({
    required String beaconId,
    required String messageId,
    required RoomPendingUpload upload,
  }) async {
    addedAttachments.add((
      beaconId: beaconId,
      messageId: messageId,
      upload: upload,
    ));
  }

  @override
  Future<void> dispose() => _roomInvalidations.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewRoomHintsRepository implements BeaconRoomHintsRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBeaconViewPollingRepository implements PollingRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BeaconThreadsCase buildTestBeaconThreadsCaseForView(
  RoomReadWatermarkStore watermark, {
  BeaconThreadsRepository? room,
}) => BeaconThreadsCase(
  room ?? FakeBeaconViewRoomRepository(),
  FakeBeaconViewFactCardRepository(),
  FakeBeaconViewPollingRepository(),
  FakeBeaconViewRoomHintsRepository(),
  watermark,
  buildTestRealtimeSync().case_,
);

BeaconViewCase buildTestBeaconViewCase({
  FakeBeaconViewForwardRepository? forward,
  RoomReadWatermarkStore? watermarkStore,
  BeaconRepository? beaconRepo,
  ClosureRepository? closureRepo,
  CoordinationRepository? coordinationRepo,
  FakeBeaconDisplayRepository? displayRepo,
  FakeBeaconViewFactCardRepository? factCardsRepo,
  FakeBeaconViewActivityEventRepository? activityEventsRepo,
  BeaconThreadsRepository? roomRepo,
  FakeBeaconViewInboxRepository? inboxRepo,
  RealtimeSyncCase? realtimeSyncCase,
  PresenceRepository? presenceRepository,
  AttentionCase? attentionCase,
}) {
  final forwardRepo = forward ?? FakeBeaconViewForwardRepository();
  final watermark = watermarkStore ?? RoomReadWatermarkStore.testing();
  final beacon = beaconRepo ?? TrackingBeaconRepository();
  final closure = closureRepo ?? FakeBeaconViewClosureRepository();
  final coordination =
      coordinationRepo ?? FakeBeaconViewCoordinationRepository();
  final display = displayRepo ?? FakeBeaconDisplayRepository();
  final factCards = factCardsRepo ?? FakeBeaconViewFactCardRepository();
  final activityEvents =
      activityEventsRepo ?? FakeBeaconViewActivityEventRepository();

  return BeaconViewCase(
    beacon,
    forwardRepo,
    closure,
    FakeBeaconViewArchiveRepository(),
    coordination,
    display,
    inboxRepo ?? FakeBeaconViewInboxRepository(),
    factCards,
    buildTestBeaconThreadsCaseForView(watermark, room: roomRepo),
    activityEvents,
    realtimeSyncCase ?? buildTestRealtimeSync().case_,
    env: const Env(),
    logger: Logger('test'),
    presenceRepository: presenceRepository ?? quietTestPresenceRepository(),
    attentionCase: attentionCase,
  );
}

/// A presence repository with no socket: watches go nowhere.
PresenceRepository quietTestPresenceRepository() => PresenceRepository(
  UserPresenceService.forTesting(
    messages: const Stream.empty(),
    connectionState: const Stream.empty(),
    send: (_) {},
  ),
);
