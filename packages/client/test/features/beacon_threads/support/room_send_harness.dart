import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_fact_card.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_connection_status.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_pending_upload.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/network_reachability_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_lobby/domain/entity/beacon_lobby.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/entity/committed_mention.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../../../support/people_tags_widget_harness.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../beacon_create/fake_beacon_ports.dart' show kTinyPng;
import '../room_cubit_fakes.dart';
import 'room_body_harness.dart';

const sendTestPhoto = 'map.png';
const openSendTestRoomLabel = 'Open chat';
final sendTestCopy = lookupL10n(const Locale('ru'));

Finder inSendComposer(Finder child) => find.descendant(
  of: find.byType(BeaconRoomComposer),
  matching: child,
);

final sendComposerField = inSendComposer(find.byType(TextField));
final sendComposerCancel = inSendComposer(
  find.textContaining(
    RegExp(
      '^${RegExp.escape(sendTestCopy.buttonCancel)}\$',
      caseSensitive: false,
    ),
  ),
);
final sendComposerProgress = inSendComposer(
  find.byWidgetPredicate(
    (widget) =>
        widget is ProgressIndicator ||
        widget is CupertinoActivityIndicator ||
        widget is LinearPiActive,
  ),
);

String sendComposerText(WidgetTester tester) =>
    tester.widget<TextField>(sendComposerField).controller!.text;

Future<void> enterRoomSend(WidgetTester tester, String body) async {
  await tester.enterText(sendComposerField, body);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pump();
}

/// Pumps frames without waiting for an indeterminate progress animation.
Future<void> pumpSendFrames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Waits for observable state on either the fake clock or a live web binding.
/// Unlike settling, repeating progress tickers do not keep this loop alive.
Future<void> pumpUntilSendState(
  WidgetTester tester,
  bool Function() ready,
) async {
  for (var frame = 0; frame < 30 && !ready(); frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Wait for the new route to finish entering, not just for its first paint.
Future<void> openSendTestRoom(WidgetTester tester) async {
  final launch = find.text(openSendTestRoomLabel).hitTestable();
  await pumpUntilSendState(tester, () => launch.evaluate().length == 1);
  expect(launch, findsOneWidget);
  await tester.tap(launch);
  await pumpUntilSendState(tester, () {
    final fields = sendComposerField.evaluate();
    if (fields.length != 1) return false;
    return ModalRoute.of(fields.single)?.animation?.isCompleted ?? false;
  });
  expect(sendComposerField.hitTestable(), findsOneWidget);
  expect(
    ModalRoute.of(tester.element(sendComposerField))?.animation?.isCompleted,
    isTrue,
  );
}

/// The field being offstage is not enough: wait for the old composer to be
/// disposed before simulating a reopen.
Future<void> popSendTestRoom(WidgetTester tester) async {
  final oldComposer = tester.element(sendComposerField);
  final back = find.byType(BackButton).hitTestable();
  expect(back, findsOneWidget);
  await tester.tap(back);
  await pumpUntilSendState(tester, () => !oldComposer.mounted);
  expect(oldComposer.mounted, isFalse, reason: 'Back disposed the room route');
  expect(sendComposerField, findsNothing);
}

/// Records the outbox's dispatch arguments without bypassing the send case.
final class RecordingRoomSendCase extends BeaconThreadsCase {
  RecordingRoomSendCase(
    FakeBeaconThreadsRepository repository,
    RealtimeSyncCase realtime, {
    List<BeaconFactCard> facts = const [],
  }) : super(
         repository,
         _SendFacts(facts),
         FakePollingRepository(),
         FakeBeaconRoomHintsRepository(),
         RoomReadWatermarkStore.testing(),
         realtime,
       );

  final attempts =
      <
        ({
          String? key,
          bool isRetry,
          String body,
          List<RoomPendingUpload> uploads,
          List<CommittedMention> mentions,
          String? replyTo,
          String? factId,
          int? factSeq,
        })
      >[];

  @override
  Future<String?> createMessage({
    required String beaconId,
    required String body,
    String? replyToMessageId,
    String? threadItemId,
    List<RoomPendingUpload> uploads = const [],
    List<CommittedMention> explicitMentions = const [],
    String? quotedFactCardId,
    int? quotedFactRevisionSeq,
    String? clientMessageId,
    bool isRetry = false,
  }) {
    attempts.add((
      key: clientMessageId,
      isRetry: isRetry,
      body: body,
      uploads: List.of(uploads),
      mentions: List.of(explicitMentions),
      replyTo: replyToMessageId,
      factId: quotedFactCardId,
      factSeq: quotedFactRevisionSeq,
    ));
    return super.createMessage(
      beaconId: beaconId,
      body: body,
      replyToMessageId: replyToMessageId,
      threadItemId: threadItemId,
      uploads: uploads,
      explicitMentions: explicitMentions,
      quotedFactCardId: quotedFactCardId,
      quotedFactRevisionSeq: quotedFactRevisionSeq,
      clientMessageId: clientMessageId,
      isRetry: isRetry,
    );
  }
}

final class _SendFacts extends FakeBeaconFactCardRepository {
  _SendFacts(this.facts);

  final List<BeaconFactCard> facts;

  @override
  Future<List<BeaconFactCard>> list({required String beaconId}) async =>
      facts.where((fact) => fact.beaconId == beaconId).toList();
}

const readOnlyRoomSendError = RemoteApiException(
  'Discussion is read-only for this request',
  code: '1301',
);

/// The backend can hold a write before commit or hold its response after commit.
/// Unlike a gate on the cubit's send method, this leaves the real room send,
/// optimistic row, idempotency key and reconciliation in the test path.
class RecordingRoomSendRepository extends FakeBeaconThreadsRepository {
  RecordingRoomSendRepository() : super(userId: kRoomCubitFakeMyUserId);

  final requests =
      <({String room, String body, String? key, RoomPendingUpload? upload})>[];
  final committed = <RoomMessage>[];
  final startedWhileAnotherWasPending = <String>[];
  Duration latency = Duration.zero;
  Completer<void>? afterMessageCommit;
  int _outstanding = 0;
  int finishedAttempts = 0;

  @override
  Future<List<RoomMessage>> fetchMessages({
    required String beaconId,
    String? beforeIso,
    String? threadItemId,
  }) async =>
      committed.where((message) => message.beaconId == beaconId).toList();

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
    final author = GetIt.I<ProfileCubit>().state.profile;
    final index = requests.length;
    requests.add((
      room: beaconId,
      body: body,
      key: clientMessageId,
      upload: firstAttachment,
    ));
    if (_outstanding > 0) startedWhileAnotherWasPending.add(body);
    _outstanding++;
    try {
      final gate = createMessageGate;
      if (gate != null) await gate.future;
      if (latency != Duration.zero) await Future<void>.delayed(latency);
      switch (createMessageError) {
        case final Exception error:
          throw error;
        case final Error error:
          throw error;
      }
      final id = 'server-message-$index';
      committed.add(
        RoomMessage(
          id: id,
          beaconId: beaconId,
          authorId: author.id,
          body: body,
          createdAt: DateTime.utc(2026, 12, 14, 12, 0, index),
          author: author,
        ),
      );
      if (afterMessageCommit case final response?) await response.future;
      return id;
    } finally {
      _outstanding--;
      finishedAttempts++;
    }
  }
}

class SendPhotoClipboard extends ClipboardImageRepository {
  SendPhotoClipboard({this.supported = true})
    : super.withReader(
        () => throw StateError('The test supplies pasted photos directly'),
        isSupported: () => supported,
      );

  final bool supported;
  String fileName = sendTestPhoto;

  @override
  Future<ClipboardImageReadResult> readImage() async => supported
      ? ClipboardImageReadResult.found(
          RoomPendingUpload(
            bytes: Uint8List.fromList(kTinyPng),
            fileName: fileName,
            mimeType: 'image/png',
          ),
        )
      : const ClipboardImageReadResult.unsupported();
}

Future<void> attachSendTestPhoto(WidgetTester tester) async {
  final label = sendTestCopy.beaconRoomAttachPasteImage;
  final inline = inSendComposer(
    find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == label,
    ),
  );
  if (inline.evaluate().isNotEmpty) {
    await tester.tap(inline);
  } else {
    await tester.tap(find.byTooltip(sendTestCopy.beaconRoomAttachMenuTooltip));
    final menuItem = find.text(label).hitTestable();
    await pumpUntilSendState(tester, () => menuItem.evaluate().isNotEmpty);
    expect(menuItem, findsOneWidget);
    await tester.tap(menuItem);
  }
  await tester.pump();
}

final class _SessionReachability implements NetworkReachabilityPort {
  bool _online = true;
  final changes = StreamController<bool>.broadcast();

  @override
  bool get isOnline => _online;

  @override
  Stream<bool> get onlineChanges => changes.stream;

  void update({required bool online}) {
    if (online == _online) return;
    _online = online;
    changes.add(online);
  }
}

final class _SessionProfile extends MockProfileCubitForRoom {
  _SessionProfile(super.userId) : _userId = userId;

  String _userId;
  final profiles = StreamController<ProfileState>.broadcast();

  @override
  ProfileState get state => ProfileState(
    profile: Profile(id: _userId, displayName: 'Я'),
  );

  @override
  Stream<ProfileState> get stream => profiles.stream;

  void switchAccount(String userId) {
    _userId = userId;
    profiles.add(state);
  }
}

/// One app-session dependency graph; every route opening creates and owns its
/// own real RoomCubit, so a reusable cubit cannot mask loss on route disposal.
final class RoomSendHarness {
  RoomSendHarness(
    this.repository, {
    BeaconThreadsCase Function(RealtimeSyncCase)? buildCase,
  }) {
    case_ =
        buildCase?.call(realtime.case_) ??
        roomCubitMakeCase(repository, realtimeSyncCase: realtime.case_);
  }

  final FakeBeaconThreadsRepository repository;
  final realtime = buildTestRealtimeSync();
  final effects = FakeUiEffectPort();
  final _reachability = _SessionReachability();
  late final _SessionProfile _profile;
  late final BeaconThreadsCase case_;

  Future<void> register({
    ClipboardImageRepository? clipboard,
    ImageRepository? images,
    String userId = kRoomCubitFakeMyUserId,
  }) async {
    await GetIt.I.reset();
    addTearDown(GetIt.I.reset);
    addTearDown(realtime.port.dispose);
    addTearDown(repository.dispose);
    registerEmptyPeopleTags();
    _profile = _SessionProfile(userId);
    addTearDown(_profile.profiles.close);
    addTearDown(_reachability.changes.close);
    GetIt.I
      ..registerSingleton<ProfileCubit>(_profile)
      ..registerSingleton<RealtimeSyncCase>(realtime.case_)
      ..registerSingleton<NetworkReachabilityPort>(_reachability)
      ..registerSingleton<ImageRepository>(images ?? ImageRepository())
      ..registerSingleton<ClipboardImageRepository>(
        clipboard ?? SendPhotoClipboard(),
      )
      ..registerSingleton<BeaconThreadsCase>(case_)
      ..registerSingleton<UiEffectPort>(effects);
  }

  RoomCubit newRoom({
    String roomId = kRoomCubitFakeBeaconId,
    RoomCapabilities capabilities = const RoomCapabilities.request(),
    String? threadItemId,
    BeaconLobbyAccess? lobbyAccess,
  }) => RoomCubit(
    beaconId: roomId,
    threadItemId: threadItemId,
    lobbyAccess: lobbyAccess,
    capabilities: capabilities,
    coordinationItemRoomSync: CoordinationItemRoomSync(),
    presenceRepository: roomCubitFakePresenceRepository(),
  )..syncBeaconStatus(BeaconStatus.open);

  void reconnect({String userId = kRoomCubitFakeMyUserId, int epoch = 2}) {
    _reachability.update(online: true);
    realtime.port
      ..emitStatus(
        RealtimeConnectionStatus(
          connectionEpoch: epoch,
          accountId: userId,
          phase: RealtimeConnectionPhase.authenticated,
        ),
      )
      ..emitCatchUp(accountId: userId, connectionEpoch: epoch);
  }

  void disconnect({String userId = kRoomCubitFakeMyUserId, int epoch = 1}) {
    _reachability.update(online: false);
    realtime.port.emitStatus(
      RealtimeConnectionStatus(
        connectionEpoch: epoch,
        accountId: userId,
        phase: RealtimeConnectionPhase.disconnected,
      ),
    );
  }

  void switchAccount(String userId) {
    _profile.switchAccount(userId);
  }

  Future<void> mount(
    WidgetTester tester,
    RoomCubit cubit, {
    Locale locale = const Locale('ru'),
  }) async {
    await tester.pumpWidget(
      _app(Builder(builder: (_) => _room(cubit)), locale: locale),
    );
    await pumpSendFrames(tester);
  }

  Future<void> mountRoutes(
    WidgetTester tester, {
    String roomId = kRoomCubitFakeBeaconId,
  }) async {
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => BlocProvider<RoomCubit>(
                      create: (_) => newRoom(roomId: roomId),
                      child: Builder(
                        builder: (roomContext) => Scaffold(
                          appBar: AppBar(),
                          body: _room(roomContext.read<RoomCubit>()),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text(openSendTestRoomLabel),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _app(Widget home, {Locale locale = const Locale('ru')}) => MaterialApp(
    theme: TenturaTheme.light(),
    locale: locale,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    // Like the app, make avatar dependencies available to overlay entries.
    builder: (_, child) => MultiBlocProvider(
      providers: [
        BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
        BlocProvider<PresenceCubit>.value(
          value: RoomBodyHarnessPresenceCubit(),
        ),
      ],
      child: child ?? const SizedBox.shrink(),
    ),
    home: home,
  );

  Widget _room(RoomCubit cubit) => BlocProvider<RoomCubit>.value(
    value: cubit,
    child: TenturaResponsiveScope(
      child: Scaffold(body: BeaconRoomBody(capabilities: cubit.capabilities)),
    ),
  );
}
