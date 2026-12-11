// The Post screen is the room under an app bar «<root excerpt>» over
// «<author> · N участников» (🔕 when muted) that opens «О посте» on tap, with ↗ for a
// member who may forward and a short ⋮ menu («О посте», mute, pin, complain /
// delete). «О посте» holds the participants, the forwarding graph, show on
// field, forward, allow forwarding and the author's actions. A pinned strip
// shows the root excerpt (tap scrolls to the root; «‹X› переслал(а) вам:
// «‹note›»» for a forwarded recipient), and a Post-specific «Удалить пост?»
// confirm comes before the root message is deleted. No tabs and no Request
// HUD.
// UI copy is asserted verbatim in Russian (docs/plans/post-ux-mockups.md).

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/beacon_room_state.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_state.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_text_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_operational_header_card.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/block/domain/entity/user_block.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/constellation/ui/util/constellation_focus_request.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/inbox/domain/port/posts_repository_port.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/post_view/data/repository/post_membership_repository.dart';
import 'package:tentura/features/post_view/ui/bloc/post_view_cubit.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/post_view/ui/widget/post_action.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';

import '../../support/confirm_flow.dart';
import '../../support/shared_confirm_expectations.dart';
import '../../support/menu_item_label_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/graph_trust_write_fixture.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/support/room_body_harness.dart';
import '../beacon_view/beacon_view_screen_harness.dart'
    show BeaconViewHarnessRouter;

const _postId = 'Bpostscreen001';
const _rootId = 'Mpostroot001';
const _rootText = 'Кто в субботу на велопрогулку?';
const _author = Profile(id: 'Uauthor', displayName: 'Олег');
const _reader = Profile(id: 'Ureader', displayName: 'Мария');
const _other = Profile(id: 'Uother', displayName: 'Дима');

final _createdAt = DateTime.utc(2026, 10, 2, 12);

Beacon _post({
  bool viewerCanForward = false,
  BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
}) => Beacon(
  id: _postId,
  kind: BeaconKind.post,
  createdAt: _createdAt,
  updatedAt: _createdAt,
  status: BeaconStatus.open,
  canReadContent: true,
  author: _author,
  postRootMessageId: _rootId,
  viewerCanForward: viewerCanForward,
  forwardPolicy: forwardPolicy,
);

RoomMessage _rootMessage() => RoomMessage(
  id: _rootId,
  beaconId: _postId,
  authorId: _author.id,
  author: _author,
  body: _rootText,
  createdAt: _createdAt,
);

/// [count] short replies after the root, enough to push the root out of view.
List<RoomMessage> _longConversation(int count) => [
  _rootMessage(),
  for (var i = 0; i < count; i++)
    RoomMessage(
      id: 'Mreply$i',
      beaconId: _postId,
      authorId: _other.id,
      author: _other,
      body: 'Ответ номер $i',
      createdAt: _createdAt.add(Duration(minutes: i + 1)),
    ),
];

PostSummary _summary({DateTime? mutedUntil}) => PostSummary(
  id: _postId,
  authorId: _author.id,
  authorName: _author.displayName,
  rootExcerpt: _rootText,
  lastActivityAt: _createdAt,
  mutedUntil: mutedUntil,
);

ForwardEdge _edge({
  required Profile sender,
  required Profile recipient,
  required String note,
}) => ForwardEdge(
  id: 'E-${sender.id}-${recipient.id}',
  beaconId: _postId,
  createdAt: _createdAt,
  note: note,
  sender: sender,
  recipient: recipient,
);

/// Serves the Post and records every other repository call by member name, so
/// the forwarding mutation can be observed without a network.
class _PostRepository implements BeaconRepository {
  _PostRepository(this.beacon);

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

class _PostMembership extends Fake implements PostMembershipRepository {
  final calls = <(PostAction, String)>[];

  @override
  Future<void> postClose(String beaconId) async =>
      calls.add((PostAction.closeNow, beaconId));

  @override
  Future<void> postLeave(String beaconId) async =>
      calls.add((PostAction.leave, beaconId));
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
class _RoomCubit extends RoomBodyHarnessCubit {
  _RoomCubit(super.initial);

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

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushes++;
  }
}

class _Harness {
  _Harness({
    required this.repository,
    required this.cubit,
    required this.room,
    required this.effects,
    required this.router,
    required this.navigator,
    required this.observer,
  });

  final _PostRepository repository;
  final PostViewCubit cubit;
  final _RoomCubit room;
  final FakeUiEffectPort effects;
  final BeaconViewHarnessRouter router;
  final FakeAppNavigator navigator;
  final _PushObserver observer;

  /// Anything that takes the user somewhere: a router push, an AppNavigator
  /// intent, a navigation effect, or a pushed route (dialog / sheet).
  int get navigations =>
      router.pushCount +
      navigator.intents.length +
      router.replacedPaths.length +
      effects.emitted.whereType<NavigatePush>().length +
      observer.pushes;
}

/// Mints post invites in memory and records the ones dropped again (#715).
class _FakeInvitationRepository extends Fake implements InvitationRepository {
  final List<String?> createdFor = [];
  final List<String> deleted = [];

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) async {
    createdFor.add(beaconId);
    return InvitationEntity(
      id: 'Ipostinvite01',
      beaconId: beaconId,
      createdAt: _createdAt,
      updatedAt: _createdAt,
    );
  }

  @override
  Future<void> deleteById(String id) async => deleted.add(id);
}

/// Pumps [PostViewScreen] for a Post whose room holds [messages].
Future<_Harness> _pumpPost(
  WidgetTester tester, {
  required Beacon beacon,
  required Profile viewer,
  List<RoomMessage>? messages,
  int? viewerRole,
  BeaconRoomState? roomState,
  List<ForwardEdge> forwardEdges = const [],
  PostSummary? summary,
  Size surface = const Size(700, 900),
  double textScale = 1,
  BeaconRepository? wireRepository,
  PostMembershipRepository? membershipRepository,
  bool expectRoom = true,
  Locale locale = const Locale('ru'),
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
      _FakePostsRepository([summary ?? _summary()]),
    );

  final repository = _PostRepository(beacon);
  final effects = FakeUiEffectPort();
  final cubit = PostViewCubit(
    id: _postId,
    myProfile: viewer,
    beaconRepository: wireRepository ?? repository,
    membershipRepository: membershipRepository,
    effects: effects,
  );
  addTearDown(cubit.close);
  await cubit.fetch();

  final room = _RoomCubit(
    roomBodyState(
      beaconId: _postId,
      myUserId: viewer.id,
      messages: messages ?? [_rootMessage()],
    ).copyWith(
      roomState: roomState,
      participants: [
        roomBodyAdmittedParticipant(
          beaconId: _postId,
          profile: viewer,
          role:
              viewerRole ??
              (viewer.id == _author.id
                  ? BeaconParticipantRoleBits.author
                  : BeaconParticipantRoleBits.helper),
        ),
      ],
      participantsLoaded: true,
    ),
  );
  final threadHost = ThreadHostCubit(
    beaconId: _postId,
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
    lastSeenAt: _createdAt,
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
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        navigatorObservers: [observer],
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
              child: const PostViewScreen(id: _postId),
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

  return _Harness(
    repository: repository,
    cubit: cubit,
    room: room,
    effects: effects,
    router: router,
    navigator: navigator,
    observer: observer,
  );
}

Finder _inAppBar(Finder f) =>
    find.descendant(of: find.byType(AppBar), matching: f);

/// The app bar title: the root excerpt alone (#667).
Finder _titleText() => _inAppBar(find.text(_rootText));

Future<void> _openOverflow(WidgetTester tester) async {
  final button = _inAppBar(find.byIcon(Icons.more_vert));
  expect(button, findsOneWidget);
  await tester.tap(button);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// ⋮ → «О посте».
Future<void> _openInfo(WidgetTester tester) async {
  await _openOverflow(tester);
  await tester.tap(find.text('О посте'));
  await _settle(tester);
  expect(find.byType(PostInfoSheet), findsOneWidget);
}

/// Taps [target] inside «О посте», scrolling it into view first.
Future<void> _tapInSheet(WidgetTester tester, Finder target) async {
  final inSheet = find.descendant(
    of: find.byType(PostInfoSheet),
    matching: target,
  );
  await tester.ensureVisible(inSheet);
  await tester.pump();
  await tester.tap(inSheet);
  await _settle(tester);
}

Finder _confirmDialog() => find.byType(AlertDialog);

Finder _inDialog(Finder f) =>
    find.descendant(of: _confirmDialog(), matching: f);

Future<void> _tapDialogConfirm(WidgetTester tester) async {
  await tester.tap(_inDialog(find.byType(FilledButton)));
  await _settle(tester);
}

Future<void> _tapDialogCancel(WidgetTester tester) async {
  await tester.tap(_inDialog(find.byType(TextButton)));
  await _settle(tester);
}

/// 🔕 in the app bar: the emoji itself or a "notifications off" icon.
Finder _mutedIndicator() => _inAppBar(
  find.byWidgetPredicate(
    (w) =>
        (w is Text && (w.data?.contains('🔕') ?? false)) ||
        (w is Icon &&
            const <IconData>[
              Icons.notifications_off,
              Icons.notifications_off_outlined,
              Icons.notifications_off_rounded,
              Icons.notifications_off_sharp,
            ].contains(w.icon)),
  ),
);

Finder _stripExcerptText() => find.descendant(
  of: find.byType(BasicChatBody),
  matching: find.textContaining(_rootText, findRichText: true),
);

Finder _rootBubbleText() => find.descendant(
  of: find.byType(ListView),
  matching: find.descendant(
    of: find.byType(RoomMessageTextBody),
    matching: find.textContaining(_rootText, findRichText: true),
  ),
);

Map<String, dynamic> _readablePostWire(String author) {
  const emptyOffers = {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  };
  return {
    '__typename': 'beacon',
    'id': _postId,
    'title': '',
    'description': _rootText,
    'needs': '',
    'tags': '',
    'kind': 1,
    'status': BeaconStatus.open.smallintValue,
    'forward_policy': 1,
    'cover_source': 0,
    'created_at': _createdAt.toIso8601String(),
    'updated_at': _createdAt.toIso8601String(),
    'post_root_message_id': _rootId,
    'is_discoverable': false,
    'author': {
      '__typename': 'user',
      'id': _author.id,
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

// Resolve the Post translations once the unavailable surface exists.
(String, String) _unavailablePostCopy(dynamic l10n) {
  try {
    return (
      l10n.postViewUnavailableTitle as String,
      l10n.postViewUnavailableBody as String,
    );
  } on NoSuchMethodError {
    fail('Post unavailable title and body are missing from the locale.');
  }
}

void main() {
  final l10n = lookupL10n(const Locale('ru'));

  for (final language in ['en', 'ru']) {
    for (final author in ['Ann', null]) {
      testWidgets(
        'Unavailable Post uses distinct localized copy and recovery actions '
        '($language, ${author == null ? 'unknown' : 'known'} author)',
        (tester) async {
          final locale = Locale(language);
          final translations = lookupL10n(locale);
          final sent = <WireSent>[];
          const readOperation = 'BeaconFetchById';
          Iterable<Object?> requestedPosts() => sent
              .where((call) => call.operationName == readOperation)
              .map((call) => call.variables['id']);
          var readable = author != null;

          Future<void> waitForReads(int count) async {
            for (var i = 0; i < 50 && requestedPosts().length < count; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
              await tester.pump(const Duration(milliseconds: 20));
            }
            await tester.pumpAndSettle();
            expect(requestedPosts(), List.filled(count, _postId));
          }

          await tester.runAsync(() async {
            await withRemoteWire(
              const {},
              sent,
              (remote) async {
                final realtime = TestRealtimeSyncPort();
                final repository = BeaconRepository(remote, realtime);
                addTearDown(realtime.dispose);
                addTearDown(repository.dispose);
                final post = await _pumpPost(
                  tester,
                  beacon: _post(),
                  viewer: _reader,
                  surface: kPhoneSurface,
                  locale: locale,
                  wireRepository: repository,
                  expectRoom: readable,
                );
                expect(requestedPosts(), [_postId]);
                var reads = 1;
                if (author != null) {
                  expect(post.cubit.state.beacon.author.shownName, author);
                  // The author is known from the earlier successful load.
                  // The missing Post response contains no author data.
                  readable = false;
                  realtime.emitChange(
                    const RealtimeEntityChange(
                      kind: RealtimeEntityKind.beacon,
                      aggregateId: _postId,
                      operation: RealtimeOperation.update,
                      source: RealtimeChangeSource.serverInvalidation,
                    ),
                  );
                  await waitForReads(++reads);
                }
                expect(tester.takeException(), isNull);

                final empty = find.byType(TenturaEmptyState);
                expect(empty, findsOneWidget);
                Finder inside(Finder matching) =>
                    find.descendant(of: empty, matching: matching);
                final (title, body) = _unavailablePostCopy(translations);
                expect(title, isNot(translations.beaconHudBeaconUnavailable));
                expect(body, isNot(translations.beaconViewUnavailableBody));
                expect(inside(find.text(title)), findsOneWidget);
                expect(inside(find.text(body)), findsOneWidget);
                final authorLine = find.descendant(
                  of: find.byType(PostViewScreen),
                  matching: find.byType(TenturaMetaText),
                );
                expect(
                  authorLine,
                  author == null ? findsNothing : findsOneWidget,
                );
                if (author != null) {
                  expect(
                    find.descendant(
                      of: authorLine,
                      matching: find.text(
                        translations.beaconViewAuthorLine(author),
                      ),
                    ),
                    findsOneWidget,
                  );
                }
                final glyph = inside(find.byIcon(Icons.error_outline));
                expect(glyph, findsOneWidget);
                expect(
                  tester.widget<Icon>(glyph).color,
                  tester.element(glyph).tt.danger,
                );

                final retry = inside(find.byKey(TenturaEmptyState.actionKey));
                expect(
                  find.descendant(
                    of: retry,
                    matching: find.text(translations.myWorkRetry),
                  ),
                  findsOneWidget,
                );
                await tester.tap(retry);
                await waitForReads(++reads);
                expect(post.navigator.named('leavePostDetail'), isEmpty);

                final back = inside(
                  find.widgetWithText(
                    TenturaTextAction,
                    translations.beaconViewErrorGoBack,
                  ),
                );
                expect(back, findsOneWidget);
                await tester.tap(back);
                await tester.pumpAndSettle();
                expect(post.navigator.named('leavePostDetail'), hasLength(1));
                expect(requestedPosts(), List.filled(reads, _postId));
              },
              responseFor: (call) async {
                expect(call.operationName, readOperation);
                return {
                  '__typename': 'query_root',
                  'beacon_by_pk': readable ? _readablePostWire(author!) : null,
                  'blocked_request_author': <Object>[],
                };
              },
            ).timeout(const Duration(seconds: 15));
          });
        },
      );
    }
  }

  group('Post app bar', () {
    testWidgets('title is the root excerpt, without the author', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      expect(
        _titleText(),
        findsOneWidget,
      );
    });

    testWidgets('has no tabs and none of the Request HUD', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      // Positive anchor: the screen has its Post app bar.
      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TenturaPrimaryTabBar), findsNothing);
      expect(find.byType(TenturaUnderlineTabs), findsNothing);
      expect(find.byType(BeaconOperationalHeaderCard), findsNothing);
      expect(find.byType(BeaconNowSurface), findsNothing);
      expect(find.byType(BeaconPeopleTabBody), findsNothing);
      expect(find.byType(HudLabeledMultiline), findsNothing);
    });

    testWidgets('does not pin a NOW line even if the room has a plan line', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        roomState: BeaconRoomState(
          beaconId: _postId,
          updatedAt: _createdAt,
          currentLine: 'Встречаемся у моста в 10',
        ),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(find.byType(HudLabeledMultiline), findsNothing);
      expect(find.text(l10n.beaconHudNowLabel), findsNothing);
      expect(find.textContaining('Встречаемся у моста в 10'), findsNothing);
    });

    testWidgets('shows 🔕 while the Post is muted', (tester) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        summary: _summary(mutedUntil: DateTime.utc(2999)),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsOneWidget);
    });

    testWidgets('shows no 🔕 when the Post is not muted', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsNothing);
    });

    testWidgets('shows no 🔕 once the mute has expired', (tester) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        summary: _summary(mutedUntil: DateTime.utc(2000)),
      );

      expect(
        _titleText(),
        findsOneWidget,
      );
      expect(_mutedIndicator(), findsNothing);
    });
  });

  // #667: «QA Alice: GQ1024: planning…» left the subject unreadable; the
  // title is the excerpt and the author moves to the line under it.
  group('#667 Post app bar title', () {
    Text titleWidget(WidgetTester tester) => tester.widget<Text>(_titleText());

    testWidgets('desktop: the excerpt gets two lines, author on line two', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        surface: const Size(1280, 800),
      );

      expect(_titleText(), findsOneWidget);
      expect(titleWidget(tester).maxLines, 2);
      expect(_inAppBar(find.textContaining('Олег:')), findsNothing);
      expect(_inAppBar(find.text('Олег · 2 участника')), findsOneWidget);
      expect(
        tester.getTopLeft(_inAppBar(find.text('Олег · 2 участника'))).dy,
        greaterThan(tester.getTopLeft(_titleText()).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone: the excerpt keeps one line, author on line two', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        surface: const Size(390, 844),
      );

      expect(_titleText(), findsOneWidget);
      expect(titleWidget(tester).maxLines, 1);
      expect(_inAppBar(find.textContaining('Олег:')), findsNothing);
      expect(_inAppBar(find.text('Олег · 2 участника')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop: a muted, pinned Post still fits the bar', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        surface: const Size(1280, 800),
        summary: PostSummary(
          id: _postId,
          authorId: _author.id,
          authorName: _author.displayName,
          rootExcerpt: _rootText * 6,
          lastActivityAt: _createdAt,
          mutedForever: true,
          pinnedAt: _createdAt,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(_mutedIndicator(), findsOneWidget);
    });

    testWidgets('in English: «Oleg · 2 participants» under the excerpt', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        surface: const Size(1280, 800),
        locale: const Locale('en'),
      );

      expect(_titleText(), findsOneWidget);
      expect(_inAppBar(find.text('Олег · 2 participants')), findsOneWidget);
    });
  });

  group('Post header lifetime visibility', () {
    // Ahem's fixed-width glyphs make the Russian label wider than the entire
    // 320 px header slot; measure the real app font for these layout checks.
    setUpAll(loadBundledBodyFont);

    const longAuthor = Profile(
      id: 'Uauthor',
      displayName: 'Alexandria Catherine Montgomery-Wellington',
    );

    Future<void> pumpHeader(
      WidgetTester tester, {
      required double width,
      required bool archived,
      Profile author = longAuthor,
      Locale locale = const Locale('en'),
    }) async {
      final post = _post(viewerCanForward: true).copyWith(
        author: author,
        expiresAt: DateTime.now().add(const Duration(days: 2)),
        status: archived ? BeaconStatus.closed : BeaconStatus.open,
      );
      await _pumpPost(
        tester,
        beacon: post,
        viewer: _reader,
        surface: Size(width, 667),
        locale: locale,
      );
    }

    RenderParagraph paragraph(WidgetTester tester, String text) {
      final matching = _inAppBar(find.textContaining(text));
      expect(matching, findsOneWidget);
      return tester.renderObject<RenderParagraph>(matching);
    }

    void expectEntireLabelVisible(
      WidgetTester tester,
      String label, {
      double? lineTop,
    }) {
      final render = paragraph(tester, label);
      final text = render.text.toPlainText();
      final start = text.indexOf(label);
      for (var index = start; index < start + label.length; index++) {
        final boxes = render.getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + 1),
        );
        expect(
          boxes,
          isNotEmpty,
          reason: 'Character $index of $label is hidden',
        );
        if (lineTop != null) {
          expect(
            render.localToGlobal(boxes.single.toRect().topLeft).dy,
            closeTo(lineTop, 0.01),
            reason: 'Character $index of $label must stay on the subtitle line',
          );
        }
      }
    }

    void expectLifetimeAdjacent(
      RenderParagraph who,
      RenderParagraph lifetime,
      String label,
    ) {
      final whoText = who.text.toPlainText();
      Rect? lastVisible;
      for (var index = whoText.length - 1; index >= 0; index--) {
        final boxes = who.getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + 1),
        );
        if (boxes.isNotEmpty) {
          lastVisible = boxes.last.toRect();
          break;
        }
      }
      expect(lastVisible, isNotNull);
      final labelStart = lifetime.text.toPlainText().indexOf(label);
      final labelBox = lifetime.getBoxesForSelection(
        TextSelection(baseOffset: labelStart, extentOffset: labelStart + 1),
      );
      expect(labelBox, isNotEmpty);
      final gap =
          lifetime.localToGlobal(labelBox.first.toRect().topLeft).dx -
          who.localToGlobal(lastVisible!.topRight).dx;
      final separator = TextPainter(
        text: TextSpan(
          text: who.didExceedMaxLines ? '… · ' : ' · ',
          style: who.text.style,
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      expect(gap, greaterThanOrEqualTo(0));
      expect(gap, lessThanOrEqualTo(separator.width + 4));
      separator.dispose();
    }

    /// Compact header stacks «author · members» then lifetime on the next line
    /// (`wrapMemberAndLifetime`, #1083).
    void expectCompactLifetimeBelowWho(
      RenderParagraph who,
      RenderParagraph lifetime,
    ) {
      expect(
        lifetime.localToGlobal(Offset.zero).dy,
        greaterThan(who.localToGlobal(Offset.zero).dy),
        reason: 'Lifetime must sit on the row below the author · members block',
      );
    }

    for (final width in [320.0, 375.0]) {
      for (final locale in [const Locale('en'), const Locale('ru')]) {
        for (final archived in [false, true]) {
          final label = locale.languageCode == 'ru'
              ? (archived ? 'в архиве' : 'осталось 2 д')
              : (archived ? 'archived' : '2 d left');
          final membersLabel = locale.languageCode == 'ru'
              ? '2 участника'
              : '2 participants';
          testWidgets('at ${width.toInt()} px the $label label stays on the '
              'line below author · members while those ellipsise', (
            tester,
          ) async {
            await pumpHeader(
              tester,
              width: width,
              archived: archived,
              locale: locale,
            );

            final author = paragraph(tester, longAuthor.displayName);
            final members = paragraph(tester, membersLabel);
            final lifetime = paragraph(tester, label);
            expect(
              (author.didExceedMaxLines &&
                      author.overflow == TextOverflow.ellipsis) ||
                  (members.didExceedMaxLines &&
                      members.overflow == TextOverflow.ellipsis),
              isTrue,
              reason: 'The author or members text must display an ellipsis',
            );
            expect(
              author.localToGlobal(Offset.zero).dy,
              closeTo(members.localToGlobal(Offset.zero).dy, 0.01),
            );
            expectCompactLifetimeBelowWho(author, lifetime);
            expectEntireLabelVisible(tester, label);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    testWidgets('desktop shows the complete author, participant count and '
        'remaining time on one line', (tester) async {
      await pumpHeader(tester, width: 1280, archived: false, author: _author);

      final author = paragraph(tester, _author.displayName);
      final members = paragraph(tester, '2 participants');
      final lifetime = paragraph(tester, '2 d left');
      expect(author.didExceedMaxLines, isFalse);
      expect(members.didExceedMaxLines, isFalse);
      expectEntireLabelVisible(tester, _author.displayName);
      expectEntireLabelVisible(tester, '2 participants');
      expectEntireLabelVisible(tester, '2 d left');
      expectLifetimeAdjacent(members, lifetime, '2 d left');
      expect(
        author.localToGlobal(Offset.zero).dy,
        members.localToGlobal(Offset.zero).dy,
      );
      expect(
        members.localToGlobal(Offset.zero).dy,
        lifetime.localToGlobal(Offset.zero).dy,
      );
      final headerText = tester
          .widgetList<RichText>(
            _inAppBar(find.byType(RichText)),
          )
          .map((text) => text.text.toPlainText())
          .join();
      expect(
        headerText,
        contains('${_author.displayName} · 2 participants · 2 d left'),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Post app bar actions', () {
    // The author has no participant row of their own (#417).
    testWidgets('counts the participants under the title, author included', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      expect(_inAppBar(find.text('Олег · 2 участника')), findsOneWidget);
    });

    testWidgets('does not count the author twice', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _author);

      expect(_inAppBar(find.text('Олег · 1 участник')), findsOneWidget);
    });

    testWidgets('tapping the title opens «О посте»', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      await tester.tap(_titleText());
      await _settle(tester);

      expect(find.byType(PostInfoSheet), findsOneWidget);
    });

    testWidgets('↗ forwards when the viewer can forward', (tester) async {
      final h = await _pumpPost(
        tester,
        beacon: _post(viewerCanForward: true),
        viewer: _reader,
      );
      final before = h.navigations;

      await tester.tap(_inAppBar(find.byIcon(Icons.north_east)));
      await _settle(tester);

      expect(h.navigations, greaterThan(before));
    });

    testWidgets('has no ↗ when the viewer cannot forward', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      expect(_inAppBar(find.byIcon(Icons.north_east)), findsNothing);
    });
  });

  group('Post overflow menu', () {
    void expectMenuTones(WidgetTester tester, String destructiveLabel) {
      final rows = <(Widget?, String, bool)>[];
      for (final (label, destructive) in [
        (l10n.postMenuInfo, false),
        (destructiveLabel, true),
      ]) {
        final text = find.text(label);
        final item = find.ancestor(
          of: text,
          matching: find.byWidgetPredicate(
            (widget) => widget is PopupMenuItem,
          ),
        );
        expect(text, findsOneWidget);
        expect(item, findsOneWidget);
        final scheme = Theme.of(tester.element(text)).colorScheme;
        expect(
          tester.widget<Text>(text).style?.color,
          destructive ? scheme.error : scheme.onSurface,
          reason: label,
        );
        rows.add((
          tester.widget<PopupMenuItem>(item).child,
          label,
          destructive,
        ));
      }
      for (final (child, label, destructive) in rows) {
        expectSharedMenuItemLabel(
          child,
          label: label,
          destructive: destructive,
        );
      }
    }

    testWidgets(
      'uses shared Delete labels and dispatches once only after confirmation',
      (
        tester,
      ) async {
        final sent = <WireSent>[];
        await tester.runAsync(() async {
          await withRemoteWire(
            const {},
            sent,
            (remote) async {
              final realtime = TestRealtimeSyncPort();
              final repository = BeaconRepository(remote, realtime);
              addTearDown(realtime.dispose);
              addTearDown(repository.dispose);
              final harness = await _pumpPost(
                tester,
                beacon: _post(),
                viewer: _author,
                surface: kPhoneSurface,
                wireRepository: repository,
              );
              expect(sent.map((call) => call.variables['id']), [_postId]);
              await _openOverflow(tester);
              expectMenuTones(tester, l10n.postMenuDelete);
              for (final confirm in [false, true]) {
                await tester.tap(find.text(l10n.postMenuDelete));
                await _settle(tester);
                await expectSharedConfirm(
                  tester,
                  title: l10n.postDeleteConfirmTitle,
                  cancelLabel: l10n.buttonCancel,
                  confirmLabel: l10n.beaconRoomDeleteMessageConfirmAction,
                  destructive: true,
                );
                final colors = captureDestructiveColors(
                  tester,
                  l10n.beaconRoomDeleteMessageConfirmAction,
                );
                expect(colors.actual, colors.expected);
                expect(sent, hasLength(1));
                if (confirm) {
                  final result = harness.effects.effects.first;
                  await _tapDialogConfirm(tester);
                  expect(await result, isA<NavigateBack>());
                } else {
                  await _tapDialogCancel(tester);
                  expect(_confirmDialog(), findsNothing);
                  expect(sent, hasLength(1));
                  await _openOverflow(tester);
                }
              }
              expect(sent.map((call) => call.operationName), [
                'BeaconFetchById',
                'BeaconDeleteById',
              ]);
            },
            responseFor: (call) async {
              if (call.operationName == 'BeaconDeleteById') {
                expect(call.variables['id'], _postId);
                return {
                  '__typename': 'mutation_root',
                  'beaconDeleteById': true,
                };
              }
              expect(call.operationName, 'BeaconFetchById');
              return {
                '__typename': 'query_root',
                'beacon_by_pk': _readablePostWire(_author.displayName),
                'blocked_request_author': <Object>[],
              };
            },
          ).timeout(const Duration(seconds: 15));
        });
      },
    );

    testWidgets(
      'uses shared menu labels for the addressee’s Leave and About actions',
      (
        tester,
      ) async {
        await _pumpPost(
          tester,
          beacon: _post(),
          viewer: _reader,
          viewerRole: BeaconParticipantRoleBits.addressee,
          surface: kPhoneSurface,
        );
        await _openOverflow(tester);
        expectMenuTones(tester, l10n.postMenuLeave);
      },
    );

    for (final (action, menuLabel, title, confirmLabel, viewer, destructive)
        in [
          (
            PostAction.closeNow,
            l10n.postActionCloseNow,
            l10n.postCloseNowConfirmTitle,
            l10n.postActionCloseNow,
            _author,
            true,
          ),
          (
            PostAction.leave,
            l10n.postMenuLeave,
            l10n.postLeaveConfirmTitle,
            l10n.postLeaveConfirmAction,
            _reader,
            false,
          ),
        ]) {
      testWidgets('$menuLabel runs once after confirm and not on cancel', (
        tester,
      ) async {
        final membership = _PostMembership();
        await _pumpPost(
          tester,
          beacon: _post(),
          viewer: viewer,
          viewerRole: viewer == _reader
              ? BeaconParticipantRoleBits.addressee
              : null,
          surface: kPhoneSurface,
          membershipRepository: membership,
        );
        for (final confirm in [false, true]) {
          await _openOverflow(tester);
          await tester.tap(find.text(menuLabel));
          await _settle(tester);
          expect(membership.calls, isEmpty);
          await expectSharedConfirm(
            tester,
            title: title,
            cancelLabel: l10n.buttonCancel,
            confirmLabel: confirmLabel,
            destructive: destructive,
          );
          if (confirm) {
            await _tapDialogConfirm(tester);
          } else {
            await _tapDialogCancel(tester);
          }
          final tapped = confirm ? confirmLabel : l10n.buttonCancel;
          expect(
            _confirmDialog(),
            findsNothing,
            reason: 'after tapping $tapped',
          );
          expect(
            membership.calls,
            confirm ? [(action, _postId)] : isEmpty,
            reason: 'after tapping $tapped',
          );
        }
      });
    }

    testWidgets('keeps «О посте», mute, pin and «Жалоба» for a member', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openOverflow(tester);

      expect(find.text('О посте'), findsOneWidget);
      expect(find.text('Заглушить ›'), findsOneWidget);
      expect(find.text('Закрепить в «Постах»'), findsOneWidget);
      expect(find.text('Жалоба'), findsOneWidget);
      // #715: the participants are one tap away from ⋮ too.
      expect(find.text('Участники'), findsOneWidget);
      for (final moved in [
        'Граф пересылок',
        'Показать на поле',
        'Переслать',
        'Удалить пост',
      ]) {
        expect(find.text(moved), findsNothing, reason: moved);
      }
    });

    testWidgets('#715 «Участники» opens «О посте» at the participants', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openOverflow(tester);

      await tester.tap(find.text('Участники'));
      await _settle(tester);

      expect(find.byType(PostInfoSheet), findsOneWidget);
      final participants = find.byKey(PostInfoSheet.participantsKey);
      expect(participants, findsOneWidget);
      expect(
        find.descendant(of: participants, matching: find.text('Участники · 2')),
        findsOneWidget,
      );
      // Scrolled into view, not just built below the fold.
      final sheet = tester.getRect(find.byType(PostInfoSheet));
      final heading = tester.getRect(find.text('Участники · 2'));
      expect(sheet.contains(heading.center), isTrue);
    });

    testWidgets('«Жалоба» opens the complaint form for the Post', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openOverflow(tester);

      await tester.tap(find.text('Жалоба'));
      await _settle(tester);

      expect(
        h.effects.emitted.whereType<NavigatePush>().map(
          (e) => Uri.parse(e.path).path,
        ),
        contains('/complaint/$_postId'),
      );
    });

    testWidgets('author sees «Удалить пост» and no «Жалоба»', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _author);
      await _openOverflow(tester);

      expect(find.text('Удалить пост'), findsOneWidget);
      expect(find.text('Жалоба'), findsNothing);
    });

    testWidgets('«Удалить пост» asks «Удалить пост?» first', (tester) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _author);
      await _openOverflow(tester);

      await tester.tap(find.text('Удалить пост'));
      await _settle(tester);

      expect(find.text('Удалить пост?'), findsOneWidget);
      expect(h.room.deletedMessageIds, isEmpty);
    });
  });

  group('«О посте»', () {
    testWidgets('the shortcuts fit a narrow phone with large text', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        surface: const Size(320, 700),
        textScale: 1.6,
      );
      expect(tester.takeException(), isNull);
      await _openInfo(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('На поле'), findsOneWidget);
    });

    testWidgets('lists the participants and links the forwarding graph', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openInfo(tester);

      expect(find.text('Участники · 2'), findsOneWidget);
      // The author's row carries the «автор» note.
      expect(find.text('автор'), findsOneWidget);
      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(
        find.text('Можно пересылать: любой участник может позвать других'),
        findsOneWidget,
      );
    });

    testWidgets('«О посте» participant rows have no inline trust switch', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openInfo(tester);

      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('«Как пост дошёл до людей» opens the forwarding graph', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openInfo(tester);

      await _tapInSheet(tester, find.text('Как пост дошёл до людей'));

      expect(
        h.effects.emitted.whereType<NavigatePush>().map((e) => e.path),
        contains('/graph/forwards/$_postId?kind=post'),
      );
    });

    testWidgets('«На поле» opens the field focused on the Post', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _reader);
      addTearDown(ConstellationFocusRequest.instance.take);
      await _openInfo(tester);

      await _tapInSheet(tester, find.text('На поле'));

      expect(
        h.effects.emitted.whereType<NavigatePush>().map((e) => e.path),
        contains('/home/constellation'),
      );
      expect(ConstellationFocusRequest.instance.pending.value, _postId);
    });

    testWidgets('offers «Переслать» only when the viewer can forward', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);
      await _openInfo(tester);

      expect(find.text('Переслать'), findsNothing);
      expect(find.textContaining('Позвать'), findsNothing);
    });

    testWidgets('«Переслать» opens the forward flow', (tester) async {
      final h = await _pumpPost(
        tester,
        beacon: _post(viewerCanForward: true),
        viewer: _reader,
      );
      await _openInfo(tester);
      final before = h.navigations;

      await _tapInSheet(tester, find.text('Переслать'));

      expect(h.navigations, greaterThan(before));
    });

    testWidgets('#715 «Позвать» opens the post invite dialog itself', (
      tester,
    ) async {
      final h = await _pumpPost(
        tester,
        beacon: _post(viewerCanForward: true),
        viewer: _reader,
      );
      // _pumpPost resets the locator; the invite flow resolves this lazily.
      final invitations = _FakeInvitationRepository();
      GetIt.I.registerSingleton<InvitationRepository>(invitations);
      await _openInfo(tester);
      final before = h.router.pushCount;

      await _tapInSheet(tester, find.text('Позвать'));
      final dialog = find.byType(ShareCodeDialog);
      for (var i = 0; i < 20 && dialog.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text('Пригласите человека посмотреть этот пост'),
        ),
        findsOneWidget,
      );
      expect(invitations.createdFor, [_postId]);
      expect(
        h.router.pushCount,
        before,
        reason: 'no detour through the Forward screen',
      );
      expect(
        h.navigator.named('forwardBeacon'),
        isEmpty,
        reason: 'no detour through the Forward screen',
      );

      // Closing an unused invite asks before revoking it.
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(TextButton, 'Закрыть'),
        ),
      );
      await _settle(tester);
      expect(dialog, findsNothing);
      expect(invitations.deleted, isEmpty);
      final confirm = find.widgetWithText(
        TenturaConfirmDialog,
        l10n.forwardInviteDiscardTitle,
      );
      expect(confirm, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: confirm,
          matching: find.text(l10n.forwardInviteDiscardConfirm),
        ),
      );
      await _settle(tester);
      expect(invitations.deleted, ['Ipostinvite01']);
    });

    testWidgets('author sees «Удалить пост» and no in-place conversion', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _author);
      await _openInfo(tester);

      // The in-place Post→Request conversion is gone (budding E1).
      expect(find.text('Превратить в запрос'), findsNothing);
      expect(find.text('Удалить пост'), findsOneWidget);
      expect(find.text('Жалоба'), findsNothing);
    });
  });

  group('allowing forwarding of a closed Post', () {
    final closed = _post(forwardPolicy: BeaconForwardPolicyValue.closed);

    Future<void> openAllowForwardingConfirm(WidgetTester tester) async {
      await _openInfo(tester);
      await _tapInSheet(tester, find.text('Разрешить пересылку'));
    }

    testWidgets('author of a closed Post sees «Разрешить пересылку»', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: closed, viewer: _author);
      await _openInfo(tester);

      expect(find.text('Пересылать может только автор'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsOneWidget);
    });

    testWidgets('a non-author of a closed Post does not', (tester) async {
      await _pumpPost(tester, beacon: closed, viewer: _reader);
      await _openInfo(tester);

      expect(find.text('Пересылать может только автор'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });

    testWidgets('the author of an open Post does not see it', (tester) async {
      await _pumpPost(tester, beacon: _post(), viewer: _author);
      await _openInfo(tester);

      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });

    testWidgets(
      'shared confirmation explains irreversible forwarding and sends only on confirm',
      (tester) async {
        final h = await _pumpPost(
          tester,
          beacon: closed,
          viewer: _author,
        );
        await openAllowForwardingConfirm(tester);

        await expectSharedConfirm(
          tester,
          title: l10n.postAllowForwardingTitle,
          cancelLabel: l10n.buttonCancel,
          confirmLabel: l10n.postAllowForwardingAction,
          destructive: false,
        );
        expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
        expect(
          _inDialog(
            find.text(
              'Любой участник сможет переслать пост людям из своего круга, '
              'и они смогут участвовать. Выключить это будет нельзя.',
            ),
          ),
          findsOneWidget,
        );
        expect(_inDialog(find.text('Разрешить')), findsOneWidget);
        expect(_inDialog(find.text('Отмена')), findsOneWidget);
        expect(h.repository.openForwardingCalls, isEmpty);
        await _tapDialogCancel(tester);
        expect(_confirmDialog(), findsNothing);
        expect(h.repository.openForwardingCalls, isEmpty);
        await openAllowForwardingConfirm(tester);
        await _tapDialogConfirm(tester);
        expect(h.repository.openForwardingCalls, [_postId]);
      },
    );

    testWidgets('opens forwarding only after the author confirms', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: closed, viewer: _author);
      await openAllowForwardingConfirm(tester);

      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
      expect(h.repository.openForwardingCalls, isEmpty);

      await _tapDialogConfirm(tester);

      expect(h.repository.openForwardingCalls, [_postId]);
    });

    testWidgets('cancelling the confirm leaves forwarding closed', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: closed, viewer: _author);
      await openAllowForwardingConfirm(tester);
      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);

      await _tapDialogCancel(tester);

      expect(h.repository.openForwardingCalls, isEmpty);
    });

    testWidgets('once forwarding is open the action goes away (one-way)', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: closed, viewer: _author);
      await openAllowForwardingConfirm(tester);
      expect(_inDialog(find.text('Разрешить пересылку?')), findsOneWidget);
      await _tapDialogConfirm(tester);
      await tester.pump(const Duration(milliseconds: 500));

      await _openInfo(tester);

      expect(find.text('Как пост дошёл до людей'), findsOneWidget);
      expect(find.text('Разрешить пересылку'), findsNothing);
    });
  });

  group('pinned root strip', () {
    testWidgets('shows the root excerpt in the card, not as a bubble', (
      tester,
    ) async {
      await _pumpPost(tester, beacon: _post(), viewer: _reader);

      expect(_stripExcerptText(), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('tapping the collapsed strip expands the card at the top', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        messages: _longConversation(40),
      );

      final messageList = find
          .descendant(
            of: find.byType(BasicChatBody),
            matching: find.byType(ListView),
          )
          .first;
      for (var i = 0; i < 4; i++) {
        await tester.fling(messageList, const Offset(0, -3000), 8000);
        await tester.pump(const Duration(seconds: 2));
      }

      expect(_rootBubbleText(), findsNothing);
      expect(
        find.byKey(const Key('PostRootPinCard.collapsed')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('PostRootPinCard.collapsed')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('PostRootPinCard.expanded')), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('names who forwarded the Post to the viewer and their note', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        forwardEdges: [
          _edge(sender: _other, recipient: _author, note: 'совсем другое'),
          _edge(
            sender: const Profile(id: 'Umaria', displayName: 'Мария'),
            recipient: _reader,
            note: 'ты же хотел',
          ),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Мария переслал(а) вам: «ты же хотел»',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('совсем другое'), findsNothing);
    });

    testWidgets('has no forwarded line when nobody forwarded it to the '
        'viewer', (tester) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        forwardEdges: [
          _edge(sender: _reader, recipient: _other, note: 'посмотри'),
        ],
      );

      expect(_stripExcerptText(), findsOneWidget);
      expect(find.textContaining('переслал(а) вам'), findsNothing);
    });

    testWidgets('has no forwarded line for the author', (tester) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _author,
        forwardEdges: [
          _edge(sender: _author, recipient: _reader, note: 'ты же хотел'),
        ],
      );

      expect(_stripExcerptText(), findsOneWidget);
      expect(find.textContaining('переслал(а) вам'), findsNothing);
    });

    // #667: the author's own send to a recipient starts the chat; it is not
    // a forward, and the strip does not repeat the root bubble.
    testWidgets('says the author started the chat when the author sent it '
        'to the viewer', (tester) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        forwardEdges: [
          _edge(sender: _author, recipient: _reader, note: ''),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('переслал(а)'), findsNothing);
      expect(_rootBubbleText(), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    testWidgets('in English: «Theo sent you this post», no forward', (
      tester,
    ) async {
      const theo = Profile(id: 'Uauthor', displayName: 'Theo');
      await _pumpPost(
        tester,
        beacon: _post().copyWith(author: theo),
        viewer: _reader,
        locale: const Locale('en'),
        forwardEdges: [
          _edge(sender: theo, recipient: _reader, note: ''),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Theo sent you this post',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('forwarded'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    // #667 review: the author's personal note on the send was dropped.
    testWidgets('keeps the author note next to sent you this post', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        forwardEdges: [
          _edge(sender: _author, recipient: _reader, note: 'ты же хотел'),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост: «ты же хотел»',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('переслал(а)'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });

    testWidgets('in English the author note follows the started line', (
      tester,
    ) async {
      const theo = Profile(id: 'Uauthor', displayName: 'Theo');
      await _pumpPost(
        tester,
        beacon: _post().copyWith(author: theo),
        viewer: _reader,
        locale: const Locale('en'),
        forwardEdges: [
          _edge(sender: theo, recipient: _reader, note: 'thought of you'),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Theo sent you this post: “thought of you”',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('forwarded'), findsNothing);
    });

    testWidgets('tapping the started line expands the card at the top', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        messages: _longConversation(40),
        forwardEdges: [
          _edge(sender: _author, recipient: _reader, note: ''),
        ],
      );

      final messageList = find
          .descendant(
            of: find.byType(BasicChatBody),
            matching: find.byType(ListView),
          )
          .first;
      for (var i = 0; i < 4; i++) {
        await tester.fling(messageList, const Offset(0, -3000), 8000);
        await tester.pump(const Duration(seconds: 2));
      }
      expect(_rootBubbleText(), findsNothing);

      await tester.tap(
        find.descendant(
          of: find.byType(BasicChatBody),
          matching: find.textContaining(
            'Олег отправил(а) вам этот пост',
            findRichText: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('PostRootPinCard.expanded')), findsOneWidget);
      expect(_rootBubbleText(), findsNothing);
    });

    testWidgets('a real forward after the author still says who forwarded it', (
      tester,
    ) async {
      await _pumpPost(
        tester,
        beacon: _post(),
        viewer: _reader,
        forwardEdges: [
          _edge(sender: _author, recipient: _other, note: ''),
          _edge(sender: _other, recipient: _reader, note: ''),
        ],
      );

      expect(find.textContaining('Дима переслал(а) вам'), findsOneWidget);
      expect(find.textContaining('отправил(а) вам этот пост'), findsNothing);
      expect(_stripExcerptText(), findsOneWidget);
    });
  });

  group('deleting the root message', () {
    Future<void> openRootActions(WidgetTester tester) async {
      final body = find.byType(RoomMessageTextBody);
      await tester.longPressAt(
        tester.getTopLeft(body.first) + const Offset(8, 8),
      );
      await _settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
    }

    Finder deleteAction() => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byIcon(Icons.delete_outline),
    );

    // The sheet also offers «Оформить запрос» now, so delete can sit below the
    // fold of the scrollable sheet.
    Future<void> tapDelete(WidgetTester tester) async {
      await tester.ensureVisible(deleteAction());
      await tester.tap(deleteAction());
    }

    testWidgets('asks «Удалить пост?» before the Post root is deleted', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _author);
      await openRootActions(tester);

      expect(deleteAction(), findsOneWidget);
      await tapDelete(tester);
      await _settle(tester);

      expect(find.text('Удалить пост?'), findsOneWidget);
      expect(h.room.deletedMessageIds, isEmpty);
    });

    testWidgets('deletes the root only after the author confirms', (
      tester,
    ) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _author);
      await openRootActions(tester);
      await tapDelete(tester);
      await _settle(tester);
      expect(find.text('Удалить пост?'), findsOneWidget);

      await _tapDialogConfirm(tester);

      expect(h.room.deletedMessageIds, [_rootId]);
    });

    testWidgets('cancelling keeps the Post', (tester) async {
      final h = await _pumpPost(tester, beacon: _post(), viewer: _author);
      await openRootActions(tester);
      await tapDelete(tester);
      await _settle(tester);
      expect(find.text('Удалить пост?'), findsOneWidget);

      await _tapDialogCancel(tester);

      expect(h.room.deletedMessageIds, isEmpty);
    });
  });
}
