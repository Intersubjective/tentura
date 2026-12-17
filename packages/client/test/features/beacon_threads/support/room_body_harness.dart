import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/domain/util/beacon_pinned_facts.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/fact_picker_cubit.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import '../../../support/people_tags_widget_harness.dart';
import '../room_cubit_fakes.dart';

/// Test [RoomCubit] that can emit state and record scroll-target clears.
class RoomBodyHarnessCubit extends Mock implements RoomCubit {
  RoomBodyHarnessCubit(RoomState initial)
    : _state = initial,
      _streamController = StreamController<RoomState>.broadcast() {
    _streamController.add(_state);
  }

  RoomState _state;
  final StreamController<RoomState> _streamController;

  var clearScrollTargetInvocations = 0;

  @override
  RoomState get state => _state;

  @override
  Stream<RoomState> get stream => _streamController.stream;

  void emitHarnessState(RoomState next) {
    _state = next;
    _streamController.add(next);
  }

  /// The fact picker's controller over a case of fake repositories (the
  /// harness itself has no BeaconThreadsCase).
  @override
  FactPickerCubit factPicker() => FactPickerCubit(
    threadsCase: roomCubitMakeCase(
      FakeBeaconThreadsRepository(userId: kRoomCubitFakeMyUserId),
    ),
    destinationBeaconId: _state.beaconId,
    mode: FactPickerMode.quote,
    hereFacts: activePinnedFacts(_state.factCards).toList(),
    canCopy: _state.canWriteDiscussion,
  );

  @override
  void clearScrollToMessageTarget() {
    clearScrollTargetInvocations++;
    if (_state.scrollToMessageId != null) {
      emitHarnessState(_state.copyWith(scrollToMessageId: null));
    }
  }

  @override
  Future<void> markReadToBottom() async {}

  @override
  Future<void> refreshFactCards() async {}
}

class RoomBodyHarnessProfileCubit extends Mock implements ProfileCubit {
  RoomBodyHarnessProfileCubit(this.profile);

  final Profile profile;

  @override
  ProfileState get state => ProfileState(profile: profile);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class RoomBodyHarnessPresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(state);
}

ScrollableState listScrollableState(WidgetTester tester) {
  final listScrollable = find.descendant(
    of: find.byType(ListView),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(listScrollable);
}

Future<void> pumpUntilViewportDone(
  WidgetTester tester, {
  int maxFrames = 40,
}) async {
  final chatFinder = find.byType(BasicChatBody);
  final chatState = tester.state<BasicChatBodyState>(chatFinder);
  if (!chatState.isViewportScrollDone) {
    chatState.onRoomDataChangedForViewport(
      firstUnreadMessageId: null,
      messagesEmpty: false,
    );
  }
  for (var i = 0; i < maxFrames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (tester.state<BasicChatBodyState>(chatFinder).isViewportScrollDone) {
      return;
    }
  }
}

Future<void> pumpUntilScrollTargetCleared(
  WidgetTester tester,
  RoomBodyHarnessCubit cubit, {
  int maxFrames = 80,
}) async {
  for (var i = 0; i < maxFrames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (cubit.clearScrollTargetInvocations > 0) {
      return;
    }
  }
}

/// Pumps frames while [scroll] runs so [Scrollable.ensureVisible] can finish.
Future<bool> pumpWhileScrolling(
  WidgetTester tester,
  Future<bool> scroll, {
  int maxFrames = 120,
}) async {
  var done = false;
  late bool result;
  unawaited(
    scroll.then((value) {
      done = true;
      result = value;
    }),
  );
  for (var i = 0; i < maxFrames && !done; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  if (!done) {
    return false;
  }
  return result;
}

/// Pumps [BeaconRoomBody] under a seeded [RoomCubit] with required GetIt deps.
Future<RoomBodyHarnessCubit> pumpBeaconRoomBody(
  WidgetTester tester, {
  required RoomState roomState,
  Profile viewer = const Profile(id: 'me', displayName: 'Me'),
  double width = 390,
  double height = 720,
  bool enableComposer = true,
  Locale locale = const Locale('en'),
  LocalizationsDelegate<L10n>? l10nOverride,
  Brightness brightness = Brightness.light,
  bool disableAnimations = false,
  TextScaler textScaler = TextScaler.noScaling,

  /// A harness cubit subclass to use instead of a plain one (it must have
  /// been created with `roomState`).
  RoomBodyHarnessCubit? cubit,
  RoomCapabilities capabilities = const RoomCapabilities.request(),
  bool? closureHadNoFinalCheck,
  RoomPostRootPin? postRoot,
  DateTime? postExpiresAt,
  String beaconAuthorId = '',
  Profile? beaconAuthor,
  DateTime Function()? postNow,
}) async {
  final getIt = GetIt.I;
  await getIt.reset();

  final profileCubit = RoomBodyHarnessProfileCubit(viewer);
  final presenceCubit = RoomBodyHarnessPresenceCubit();
  final roomCubit = cubit ?? RoomBodyHarnessCubit(roomState);

  getIt.registerSingleton<ProfileCubit>(profileCubit);
  getIt.registerSingleton<ImageRepository>(ImageRepository());
  getIt.registerSingleton<ClipboardImageRepository>(
    ClipboardImageRepository(),
  );

  await tester.binding.setSurfaceSize(Size(width, height));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpPeopleTagsWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<RoomCubit>.value(value: roomCubit),
        BlocProvider<ProfileCubit>.value(value: profileCubit),
        BlocProvider<PresenceCubit>.value(value: presenceCubit),
      ],
      child: MaterialApp(
        locale: locale,
        theme: brightness == Brightness.dark
            ? TenturaTheme.dark()
            : TenturaTheme.light(),
        localizationsDelegates: [
          ?l10nOverride,
          ...L10n.localizationsDelegates,
        ],
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(width, height),
            disableAnimations: disableAnimations,
            textScaler: textScaler,
          ),
          child: TenturaResponsiveScope(
            child: Scaffold(
              body: BeaconRoomBody(
                enableComposer: enableComposer,
                capabilities: capabilities,
                closureHadNoFinalCheck: closureHadNoFinalCheck,
                postRoot: postRoot,
                postExpiresAt: postExpiresAt,
                postNow: postNow,
                beaconAuthorId: beaconAuthorId,
                beaconAuthor: beaconAuthor,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return roomCubit;
}

RoomState roomBodyState({
  String beaconId = 'b1',
  String? threadItemId,
  String myUserId = 'me',
  List<RoomMessage> messages = const [],
  RoomMessage? replyTarget,
  String? scrollToMessageId,
  List<String> pinnedJumpMessageIds = const [],

  /// Loaded-room harness default is writable; pass null/closed to lock.
  BeaconStatus? beaconStatus = BeaconStatus.open,
}) {
  return RoomState(
    beaconId: beaconId,
    threadItemId: threadItemId,
    myUserId: myUserId,
    messages: messages,
    replyTarget: replyTarget,
    scrollToMessageId: scrollToMessageId,
    pinnedJumpMessageIds: pinnedJumpMessageIds,
    beaconStatus: beaconStatus,
  );
}

BeaconParticipant roomBodyAdmittedParticipant({
  required String beaconId,
  required Profile profile,
  int role = BeaconParticipantRoleBits.helper,
}) {
  return BeaconParticipant(
    id: 'p-${profile.id}',
    beaconId: beaconId,
    userId: profile.id,
    userTitle: profile.displayName,
    role: role,
    status: 0,
    roomAccess: RoomAccessBits.admitted,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

/// Multi-member sender-receipt widget tests need admitted participants loaded
/// before [BeaconRoomBody] builds [RoomReceiptIndex].
RoomState roomBodyStateForSenderReceipts({
  String beaconId = 'b1',
  required String myUserId,
  required Profile viewer,
  required Profile admittedPeer,
  List<RoomMessage> messages = const [],
  Map<String, RoomReadWatermark> readWatermarks = const {},
  bool readWatermarksLoaded = false,
}) {
  return roomBodyState(
    beaconId: beaconId,
    myUserId: myUserId,
    messages: messages,
  ).copyWith(
    participants: [
      roomBodyAdmittedParticipant(
        beaconId: beaconId,
        profile: viewer,
        role: BeaconParticipantRoleBits.author,
      ),
      roomBodyAdmittedParticipant(beaconId: beaconId, profile: admittedPeer),
    ],
    participantsLoaded: true,
    readWatermarks: readWatermarks,
    readWatermarksLoaded: readWatermarksLoaded,
  );
}
