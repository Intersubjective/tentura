import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_state.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';
import 'package:tentura/features/post_view/ui/bloc/post_view_cubit.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../support/fake_app_navigator.dart';
import '../../../support/graph_trust_write_fixture.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../beacon_threads/support/room_body_harness.dart';
import '../../beacon_view/beacon_view_screen_harness.dart'
    show BeaconViewHarnessRouter;

const postFixtureId = 'Bpostscreen001';
const postFixtureRootId = 'Mpostroot001';
const postFixtureBody = 'Кто в субботу на велопрогулку?';
const postFixtureAuthor = Profile(id: 'Uauthor', displayName: 'Олег');
const postFixtureReader = Profile(id: 'Ureader', displayName: 'Мария');
const postFixtureOther = Profile(id: 'Uother', displayName: 'Дима');

final postFixtureCreatedAt = DateTime.utc(2026, 10, 2, 12);

Beacon fixturePost({
  bool viewerCanForward = false,
  BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
}) => Beacon(
  id: postFixtureId,
  kind: BeaconKind.post,
  createdAt: postFixtureCreatedAt,
  updatedAt: postFixtureCreatedAt,
  status: BeaconStatus.open,
  canReadContent: true,
  author: postFixtureAuthor,
  postRootMessageId: postFixtureRootId,
  viewerCanForward: viewerCanForward,
  forwardPolicy: forwardPolicy,
);

RoomMessage fixturePostRootMessage() => RoomMessage(
  id: postFixtureRootId,
  beaconId: postFixtureId,
  authorId: postFixtureAuthor.id,
  author: postFixtureAuthor,
  body: postFixtureBody,
  createdAt: postFixtureCreatedAt,
);

PostSummary fixturePostSummary({
  String id = postFixtureId,
  DateTime? mutedUntil,
  String rootExcerpt = postFixtureBody,
}) => PostSummary(
  id: id,
  authorId: postFixtureAuthor.id,
  authorName: postFixtureAuthor.displayName,
  rootExcerpt: rootExcerpt,
  lastActivityAt: postFixtureCreatedAt,
  mutedUntil: mutedUntil,
);

/// Serves the Post and records every other repository call by member name, so
/// the forwarding mutation can be observed without a network.
class PostScreenBeaconRepository implements BeaconRepository {
  PostScreenBeaconRepository(this.beacon);

  Beacon beacon;
  final List<String> fetched = [];
  final List<String> openForwardingCalls = [];

  @override
  Stream<RepositoryEvent<Beacon>> get changes => const Stream.empty();

  @override
  Future<Beacon> fetchBeaconById(String id) async {
    fetched.add(id);
    return beacon;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #openForwarding) {
      openForwardingCalls.add(invocation.positionalArguments.first as String);
      beacon = beacon.copyWith(forwardPolicy: BeaconForwardPolicyValue.open);
      return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

/// Forward edges of the Post as the viewer may read them.
class _FakeForwardRepository implements ForwardRepository {
  _FakeForwardRepository(this.edges);

  final List<ForwardEdge> edges;

  @override
  Future<List<ForwardEdge>> fetchEdges({required String beaconId}) async =>
      edges;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The viewer's Posts (carries the mute expiry and root excerpt).
class _FakePostsRepository implements PostsRepositoryPort {
  _FakePostsRepository(this.posts);

  final List<PostSummary> posts;

  @override
  Future<List<PostSummary>> myPosts() async => posts;

  @override
  Future<PostSummary?> postSummary(String id) async =>
      posts.where((p) => p.id == id).firstOrNull;
}

/// The author's row in «О посте» carries a contact toggle backed by a
/// profile cubit; this keeps its block lookups idle (#417).
class _IdleBlockCase extends Mock implements BlockCase {
  @override
  Stream<RepositoryEvent<BlockIntent>> get changes => const Stream.empty();
}

class _ProfileCubit extends Mock implements ProfileCubit {
  _ProfileCubit(this.profile);

  final Profile profile;

  @override
  ProfileState get state => ProfileState(profile: profile);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _MockThreadsCubit extends Mock implements ThreadsCubit {
  _MockThreadsCubit(this._state);

  final ThreadsState _state;

  @override
  ThreadsState get state => _state;

  @override
  Stream<ThreadsState> get stream => Stream.value(_state);

  @override
  Future<void> fetch({bool silent = false}) async {}
}

/// Seeded room cubit that records message deletions; no I/O. Scroll requests
/// behave like the real cubit: they publish `scrollToMessageId` in the state.
class PostScreenRoomCubit extends RoomBodyHarnessCubit {
  PostScreenRoomCubit(super.initial);

  final List<String> deletedMessageIds = [];
  var _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  Future<void> close() async => _closed = true;

  @override
  Future<void> load() async {}

  @override
  void prepareThreadScroll({String? messageId, String? coordinationItemId}) {}

  @override
  void requestScrollToMessage(String messageId) =>
      emitHarnessState(state.copyWith(scrollToMessageId: messageId));

  @override
  Future<void> deleteMessage({required String messageId}) async {
    deletedMessageIds.add(messageId);
  }
}

class _PushObserver extends NavigatorObserver {
  int pushes = 0;
  int screenPops = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    // The Post is MaterialApp.home. Picker and menu pops have a route below.
    if (previousRoute == null) screenPops++;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
  }
}

class PostScreenHarness {
  PostScreenHarness._({
    required this.repository,
    required this.cubit,
    required this.room,
    required this.effects,
    required this.router,
    required this.navigator,
    required _PushObserver observer,
  }) : _observer = observer;

  final PostScreenBeaconRepository repository;
  final PostViewCubit cubit;
  final PostScreenRoomCubit room;
  final FakeUiEffectPort effects;
  final BeaconViewHarnessRouter router;
  final FakeAppNavigator navigator;
  final _PushObserver _observer;

  int get screenPops => _observer.screenPops;

  /// Anything that takes the user somewhere: a router push, an AppNavigator
  /// intent, a navigation effect, or a pushed route (dialog / sheet).
  int get navigations =>
      router.pushCount +
      navigator.intents.length +
      router.replacedPaths.length +
      effects.emitted.whereType<NavigatePush>().length +
      _observer.pushes;
}

/// Pumps [PostViewScreen] for a Post whose room holds [messages].
Future<PostScreenHarness> pumpPostScreen(
  WidgetTester tester, {
  required Beacon beacon,
  required Profile viewer,
  String id = postFixtureId,
  List<RoomMessage>? messages,
  int? viewerRole,
  BeaconRoomState? roomState,
  bool roomExpired = false,
  List<ForwardEdge> forwardEdges = const [],
  PostSummary? summary,
  Size surface = const Size(700, 900),
  PostsRepositoryPort? postsRepository,
  double textScale = 1,
  BeaconRepository? wireRepository,
  PostMembershipRepository? membershipRepository,
  bool expectRoom = true,
  Locale locale = const Locale('ru'),
  Brightness brightness = Brightness.light,
  DateTime Function()? clock,
  List<BeaconParticipant>? participants,
}) async {
  final getIt = GetIt.I;
  await getIt.reset();
  addTearDown(getIt.reset);
  final navigator = registerFakeAppNavigator();
  final profileCubit = _ProfileCubit(viewer);
  final profiles = GraphTrustWriteFixture();
  addTearDown(profiles.dispose);
  getIt
    ..registerSingleton<ProfileCubit>(profileCubit)
    ..registerSingleton<ProfileViewCase>(profiles.profileViewCase)
    ..registerSingleton<BlockCase>(_IdleBlockCase())
    ..registerSingleton<UiEffectPort>(FakeUiEffectPort())
    ..registerSingleton<ImageRepository>(ImageRepository())
    ..registerSingleton<ClipboardImageRepository>(ClipboardImageRepository())
    ..registerSingleton<ForwardRepository>(_FakeForwardRepository(forwardEdges))
    ..registerSingleton<PostsRepositoryPort>(
      postsRepository ??
          _FakePostsRepository([summary ?? fixturePostSummary(id: id)]),
    );

  final repository = PostScreenBeaconRepository(beacon);
  final effects = FakeUiEffectPort();
  final cubit = PostViewCubit(
    id: id,
    myProfile: viewer,
    beaconRepository: wireRepository ?? repository,
    membershipRepository: membershipRepository,
    effects: effects,
    clock: clock,
  );
  addTearDown(cubit.close);
  await cubit.fetch();

  final room = PostScreenRoomCubit(
    roomBodyState(
      beaconId: id,
      myUserId: viewer.id,
      messages: messages ?? [fixturePostRootMessage().copyWith(beaconId: id)],
    ).copyWith(
      roomState: roomState,
      beaconExpired: roomExpired,
      participants:
          participants ??
          [
            roomBodyAdmittedParticipant(
              beaconId: id,
              profile: viewer,
              role:
                  viewerRole ??
                  (viewer.id == postFixtureAuthor.id
                      ? BeaconParticipantRoleBits.author
                      : BeaconParticipantRoleBits.helper),
            ),
          ],
      participantsLoaded: true,
    ),
  );
  final threadHost = ThreadHostCubit(
    beaconId: id,
    capabilities: const RoomCapabilities.post(),
    roomCubitFactory:
        ({
          required String beaconId,
          String? threadItemId,
          DateTime? initialUnreadAnchorAt,
          RoomCapabilities capabilities = const RoomCapabilities.request(),
        }) => room,
  );
  // Unmount first: disposing the room lease schedules a deferred drop that
  // chains onto the host's internal future (see room_capabilities_widget_test).
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    // close() needs the fake-async microtask queue pumped to complete;
    // awaiting it bare hangs (it used to be masked by a 5 s timeout per test).
    final closing = threadHost.close();
    await tester.pump();
    await closing;
  });

  final general = RequestThread(
    threadId: RequestThread.generalId,
    kind: RequestThreadKind.general,
    lastSeenAt: postFixtureCreatedAt,
  );
  final router = BeaconViewHarnessRouter();
  final observer = _PushObserver();

  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    StackRouterScope(
      controller: router,
      stateHash: 0,
      child: MaterialApp(
        theme: switch (brightness) {
          Brightness.light => TenturaTheme.light(),
          Brightness.dark => TenturaTheme.dark(),
        },
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        navigatorObservers: [observer],
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: MediaQuery(
          data: MediaQueryData(
            size: surface,
            textScaler: TextScaler.linear(textScale),
          ),
          child: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<PostViewCubit>.value(value: cubit),
                BlocProvider<ThreadsCubit>.value(
                  value: _MockThreadsCubit(
                    ThreadsState(
                      threads: [general],
                      myUserId: viewer.id,
                      status: const StateIsSuccess(),
                    ),
                  ),
                ),
                BlocProvider<ThreadHostCubit>.value(value: threadHost),
                BlocProvider<ProfileCubit>.value(value: profileCubit),
                BlocProvider<PresenceCubit>.value(
                  value: RoomBodyHarnessPresenceCubit(),
                ),
                BlocProvider<ScreenCubit>(
                  create: (_) => ScreenCubit(effects),
                ),
              ],
              child: PostViewScreen(id: id),
            ),
          ),
        ),
      ),
    ),
  );
  if (expectRoom) {
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(BeaconRoomBody).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(BeaconRoomBody), findsOneWidget);
  } else {
    await tester.pump(const Duration(milliseconds: 100));
  }

  return PostScreenHarness._(
    repository: repository,
    cubit: cubit,
    room: room,
    effects: effects,
    router: router,
    navigator: navigator,
    observer: observer,
  );
}

Map<String, dynamic> readablePostWire(
  String author, {
  String id = postFixtureId,
  DateTime? expiresAt,
}) {
  const emptyOffers = {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  };
  return {
    '__typename': 'beacon',
    'id': id,
    'title': '',
    'description': postFixtureBody,
    'needs': '',
    'tags': '',
    'kind': 1,
    'status': BeaconStatus.open.smallintValue,
    'forward_policy': 1,
    'cover_source': 0,
    'created_at': postFixtureCreatedAt.toIso8601String(),
    'updated_at': postFixtureCreatedAt.toIso8601String(),
    'post_root_message_id': postFixtureRootId,
    if (expiresAt != null) 'expires_at': expiresAt.toIso8601String(),
    'is_discoverable': false,
    'author': {
      '__typename': 'user',
      'id': postFixtureAuthor.id,
      'display_name': author,
      'description': '',
      'scores': <Object>[],
    },
    'beacon_images': <Object>[],
    'post_draft_attachments': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'admitted_helpers': <Object>[],
    'help_offers_aggregate': emptyOffers,
    'unanswered_help_offers': emptyOffers,
    'admitted_helpers_aggregate': emptyOffers,
  };
}
