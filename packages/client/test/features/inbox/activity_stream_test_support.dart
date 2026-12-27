import 'dart:async';
import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_actor_profiles_case.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/attention_summary.dart';
import 'package:tentura/domain/attention/feed_session_registry.dart';
import 'package:tentura/domain/attention/port/attention_account_port.dart';
import 'package:tentura/domain/attention/port/attention_repository_port.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/help_offer_event.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_provenance.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_cubit.dart';
import 'package:tentura/features/inbox/ui/bloc/inbox_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';

import '../../support/attention_case_factory.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/test_realtime_sync.dart';
import '../block/support/controllable_block_case.dart';
import '../updates/support/noop_invite_setup_port.dart';
import 'activity_offers_test_support.dart';
import 'inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import '../../support/noop_attention_actor_profiles.dart';

class _HarnessRouter extends Mock implements StackRouter {}

class TestActivityInboxCubit extends Cubit<InboxState> implements InboxCubit {
  TestActivityInboxCubit(super.initial);

  @override
  void clearPendingMovedNudge() {}

  @override
  Future<bool> fetch({bool showLoading = true, bool showError = true}) async =>
      true;

  @override
  Future<void> setWatching(String beaconId) async {}

  @override
  Future<void> stopWatching(String beaconId) async {}

  @override
  void Function() takeOut(String beaconId) => () {};

  final rejected = <({String beaconId, String message})>[];

  @override
  Future<void> reject(String beaconId, {String message = ''}) async =>
      rejected.add((beaconId: beaconId, message: message));

  @override
  Future<void> unreject(String beaconId) async {}

  final dismissedTombstones = <String>[];

  @override
  Future<void> dismissTombstone(String beaconId) async =>
      dismissedTombstones.add(beaconId);

  // Whatever else the cubit grows is not used by the tests of this file.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ForwardRepo implements ForwardRepository {
  final _helpOfferChanges = StreamController<HelpOfferEvent>.broadcast();
  final _forwardChanges = StreamController<String>.broadcast();
  final _forwardCommandCompleted = StreamController<String>.broadcast();

  @override
  Stream<HelpOfferEvent> get helpOfferChanges => _helpOfferChanges.stream;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  @override
  Stream<String> get forwardCommandCompleted => _forwardCommandCompleted.stream;

  @override
  Future<void> dispose() async {
    await _helpOfferChanges.close();
    await _forwardChanges.close();
    await _forwardCommandCompleted.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class PendingActivityPromptSetup implements InviteAcceptedSetupPort {
  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {
    for (final id in subjectIds)
      id: InviteSeedPromptState(
        inviterUserId: 'inv',
        inviteeUserId: id,
        state: PromptStateValue.pending,
      ),
  };

  @override
  Future<Profile> fetchProfile(String subjectId) async =>
      Profile(id: subjectId, displayName: 'Invitee');

  @override
  Future<InviteSeedPromptState> fetchPrompt(String subjectId) async =>
      InviteSeedPromptState(
        inviterUserId: 'inv',
        inviteeUserId: subjectId,
        state: PromptStateValue.pending,
      );

  @override
  Future<void> answer({
    required String subjectId,
    required List<String> slugs,
  }) async {}

  @override
  Future<void> rename({
    required String subjectId,
    required String privateName,
  }) async {}

  @override
  Future<void> skip(String subjectId) async {}
}

AttentionReceipt pendingActivityInviteReceipt(int i) => AttentionReceipt(
  id: 'prompt-batch-$i',
  category: 'social',
  kind: 'inviteAccepted',
  priority: 'normal',
  title: 'Invite $i',
  body: 'Body',
  actionUrl: '/#/',
  createdAt: DateTime.now().subtract(Duration(hours: 1 + i)),
  collapsedCount: 1,
  presentationPayloadJson: '{"inviteOrigin":"new_account"}',
  surface: AttentionSurface.activity,
  presentationKey: 'invite_accepted',
  actorUserId: 'invitee-batch-$i',
  targetEntityId: 'invitee-batch-$i',
);

class ActivityTestAttentionRepo
    extends ConfigurableActivityOffersAttentionRepo {
  ActivityTestAttentionRepo({
    required this.firstPage,
    this.nextCursor,
  });

  final List<AttentionReceipt> firstPage;
  final String? nextCursor;
  final List<AttentionReceipt> secondPage = const [];
  int fetchCalls = 0;
  final List<String> historyCalls = [];

  @override
  Future<AttentionFeedPage> requestHistory({
    required String beaconId,
    String? cursor,
    int limit = 20,
  }) async {
    historyCalls.add(beaconId);
    return const AttentionFeedPage();
  }

  @override
  Future<AttentionFeed> fetch({
    required AttentionView view,
    String? cursor,
    String? search,
    int limit = 50,
    AttentionSurface? surface,
  }) async {
    fetchCalls++;
    if (cursor == null || cursor.isEmpty) {
      return AttentionFeed(
        summary: const AttentionSummary(),
        page: AttentionFeedPage(items: firstPage, nextCursor: nextCursor),
      );
    }
    return AttentionFeed(
      summary: const AttentionSummary(),
      page: AttentionFeedPage(items: secondPage),
    );
  }

  @override
  Future<Set<String>> unreadForBeacons(Set<String> beaconIds) async => {};

  @override
  Future<Set<String>> liveObligationBeacons() async => const {};

  @override
  Future<int> markAllSeen({AttentionSurface? surface}) async => 0;

  final List<String> markSeenCalls = [];

  @override
  Future<int> markSeen(List<String> ids) async {
    markSeenCalls.addAll(ids);
    return 0;
  }

  final List<String> markUnseenCalls = [];

  @override
  Future<int> markUnseen(List<String> ids) async {
    markUnseenCalls.addAll(ids);
    return 0;
  }

  @override
  Future<int> settle({required String receiptId, required String kind}) async =>
      0;
}

InboxItem activityTestOffer(String beaconId, {String? provenanceJson}) {
  final at = DateTime.utc(2026, 6, 20);
  return InboxItem(
    beaconId: beaconId,
    latestForwardAt: at,
    status: InboxItemStatus.needsMe,
    provenance: InboxProvenance.parse(provenanceJson),
    beacon: Beacon(
      id: beaconId,
      title: 'Offer $beaconId',
      author: const Profile(id: 'a', displayName: 'Anna'),
      createdAt: at,
      updatedAt: at,
    ),
  );
}

AttentionReceipt activityTestReceipt({
  required String id,
  AttentionItemKind itemKind = AttentionItemKind.receipt,
  AttentionForwardOutcome? forwardOutcome,
  int? digestCount,
  int? eventTotal,
  int? eventUnseenCount,
  List<AttentionReceipt> eventsPreview = const [],
  String? beaconId,
  String? provenanceJson,
  String beaconAuthorName = 'Anna',
  DateTime? createdAt,
  int? beaconKind,
  bool requiresAction = false,
  DateTime? seenAt,
}) => AttentionReceipt(
  id: id,
  category: 'requestProgress',
  kind: 'relayReceived',
  priority: 'normal',
  title: 'Title $id',
  body: 'Body',
  actionUrl: '/#/',
  createdAt: createdAt ?? DateTime.utc(2026, 9, 10, 12),
  collapsedCount: 1,
  presentationPayloadJson: '{}',
  surface: AttentionSurface.activity,
  itemKind: itemKind,
  forwardOutcome: forwardOutcome,
  digestCount: digestCount,
  eventTotal: eventTotal,
  eventUnseenCount: eventUnseenCount ?? (eventTotal == null ? null : 1),
  eventsPreview: eventsPreview,
  beaconId: beaconId ?? 'beacon-$id',
  provenanceJson: provenanceJson,
  beaconAuthorId: 'author-$id',
  beaconAuthorName: beaconAuthorName,
  beaconKind: beaconKind,
  requiresAction: requiresAction,
  seenAt: seenAt,
);

Future<void> pumpActivityFrames(WidgetTester tester, {int frames = 5}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class ActivityStreamHarness<R extends AttentionRepositoryPort> {
  ActivityStreamHarness._({
    required this.offers,
    required this.stream,
    required this.inboxRepo,
    required this.attentionRepo,
    required this.attention,
    required _Accounts accounts,
  }) : _accounts = accounts;

  final ActivityOffersCubit offers;
  final UpdatesFeedCubit stream;
  final FakeInboxRepository inboxRepo;
  final R attentionRepo;
  final AttentionCase attention;
  final _Accounts _accounts;

  Future<void> dispose() async {
    await offers.close();
    await stream.close();
    await attention.dispose();
    await _accounts.close();
  }
}

Future<ActivityStreamHarness<R>>
bootActivityStream<R extends AttentionRepositoryPort>({
  required FakeInboxRepository inboxRepo,
  required R attentionRepo,
  String destinationId = AttentionFeedDestinationId.activityStream,
  String accountId = 'viewer',
  InviteAcceptedSetupPort? setup,
  AuthorInviteCase? authorInviteCase,
  AttentionActorProfilesCase? actorProfiles,
  UiEffectPort? effects,
}) async {
  final accounts = _Accounts();
  final sync = buildTestRealtimeSync();
  final attention = buildAttentionCase(
    repository: attentionRepo,
    accounts: accounts,
    realtimeSyncCase: sync.case_,
    blockCase: noopBlockCase(),
    feedSessions: FeedSessionRegistry(),
    logger: Logger('activity-stream-test'),
  );
  final inboxCase = buildTestInboxCase(
    inboxRepo,
    buildTestBeaconThreadsCase(),
    forwardRepository: _ForwardRepo(),
  );
  accounts.emit(accountId);
  final offers = ActivityOffersCubit(
    userId: accountId,
    inboxCase: inboxCase,
    attentionCase: attention,
    pageSize: 20,
    actorProfiles: actorProfiles ?? buildNoopAttentionActorProfiles(),
    authorInviteCase: authorInviteCase,
    effects: effects,
  );
  await offers.loadFirst();
  final stream = UpdatesFeedCubit(
    destinationId: destinationId,
    attention: attention,
    setup: setup ?? NoopInviteAcceptedSetupPort(),
    realtime: sync.case_,
    logger: Logger('activity-stream-test'),
    actorProfiles: buildNoopAttentionActorProfiles(),
  );
  await attention.refresh(
    destinationId: destinationId,
  );
  return ActivityStreamHarness<R>._(
    offers: offers,
    stream: stream,
    inboxRepo: inboxRepo,
    attentionRepo: attentionRepo,
    attention: attention,
    accounts: accounts,
  );
}

Future<void> pumpActivityStream(
  WidgetTester tester, {
  required ActivityStreamHarness<AttentionRepositoryPort> boot,
  TestActivityInboxCubit? inbox,
  Size logicalSize = const Size(360, 640),
  double textScale = 1,
  ThemeMode themeMode = ThemeMode.light,
  Widget body = const ActivityStreamView(),
  Locale locale = const Locale('en'),

  /// When set, the effects cubits emit on it reach the person as they do in
  /// the app (snack bars), through the real [UiEffectHandler].
  UiEffectPort? shownEffects,
}) async {
  tester.view.physicalSize = logicalSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final inboxCubit =
      inbox ??
      TestActivityInboxCubit(
        const InboxState(status: StateIsSuccess(), projectionLoaded: true),
      );

  if (GetIt.I.isRegistered<AttentionCase>()) {
    GetIt.I.unregister<AttentionCase>();
  }
  GetIt.I.registerSingleton<AttentionCase>(boot.attention);
  ensureNoopAttentionActorProfilesRegistered();
  if (!GetIt.I.isRegistered<AppNavigator>()) registerFakeAppNavigator();
  addTearDown(() {
    if (GetIt.I.isRegistered<AttentionCase>()) {
      GetIt.I.unregister<AttentionCase>();
    }
  });

  await tester.pumpWidget(
    StackRouterScope(
      controller: _HarnessRouter(),
      stateHash: 0,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<ActivityOffersCubit>.value(value: boot.offers),
          BlocProvider<UpdatesFeedCubit>.value(value: boot.stream),
          BlocProvider<InboxCubit>.value(value: inboxCubit),
        ],
        child: MaterialApp(
          locale: locale,
          theme: TenturaTheme.light(),
          darkTheme: TenturaTheme.dark(),
          themeMode: themeMode,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaQuery(
            data: MediaQueryData(
              size: logicalSize,
              textScaler: TextScaler.linear(textScale),
            ),
            child: TenturaResponsiveScope(
              child: shownEffects == null
                  ? Scaffold(body: body)
                  : UiEffectHandler(
                      effects: shownEffects,
                      child: Scaffold(body: body),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await pumpActivityFrames(tester, frames: 8);
}

final class _Accounts implements AttentionAccountPort {
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> get currentAccountChanges => _changes.stream;

  void emit(String accountId) => _changes.add(accountId);

  Future<void> close() => _changes.close();
}
