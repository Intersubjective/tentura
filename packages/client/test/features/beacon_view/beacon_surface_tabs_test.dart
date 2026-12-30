import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_plan/domain/entity/beacon_plan.dart';
import 'package:tentura/features/beacon_plan/ui/bloc/plan_cubit.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/room_read_watermark_store.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/threads_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_hud_derivation.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/beacon/beacon_surface.dart';
import 'package:tentura/ui/bloc/state_base.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/count_badge_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/room_cubit_fakes.dart'
    show registerRoomCubitProfileCubit, roomCubitMakeCase;
import '../../support/unread_marker_expectations.dart';
import 'beacon_view_case_test_support.dart';
import 'beacon_view_screen_harness.dart';
import 'help_offer_author_seen_test_support.dart'
    show AuthorSeenHarness, kAuthor, pendingOfferRow;

class _StaticThreadsCubit extends Cubit<ThreadsState> implements ThreadsCubit {
  _StaticThreadsCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StaticPlanCubit extends Cubit<PlanState> implements PlanCubit {
  _StaticPlanCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The Request plan (#220) with one untimed step: the Plan tab shows.
const _planWithStep = BeaconPlan(
  beaconId: 'parent-1',
  editable: true,
  steps: [PlanStep(id: 'S1', index: 1, title: 'Bring boards')],
);

PlanState _planState(BeaconPlan? plan) => PlanState(
  beaconId: 'parent-1',
  viewerId: 'auth',
  plan: plan,
  status: const StateIsSuccess(),
);

class _StaticBeaconViewCubit extends Cubit<BeaconViewState>
    implements BeaconViewCubit {
  _StaticBeaconViewCubit(super.initialState);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BeaconViewState _beaconState({
  bool isBeaconMine = true,
  int unanswered = 0,
  int needCoordination = 0,
}) {
  final now = DateTime.utc(2026);
  const profile = Profile(id: 'auth', displayName: 'Author');
  final helpOffers = <TimelineHelpOffer>[
    for (var i = 0; i < unanswered; i++)
      TimelineHelpOffer(
        user: Profile(id: 'helper-u-$i', displayName: 'Helper $i'),
        message: 'help',
        createdAt: now,
        updatedAt: now,
      ),
    for (var i = 0; i < needCoordination; i++)
      TimelineHelpOffer(
        user: Profile(id: 'coord-u-$i', displayName: 'Coord $i'),
        message: 'help',
        createdAt: now,
        updatedAt: now,
        coordinationResponse: CoordinationResponseType.needCoordination,
      ),
  ];
  return BeaconViewState(
    beacon: Beacon.empty.copyWith(
      id: 'parent-1',
      title: 'Parent',
      author: profile,
      createdAt: now,
      updatedAt: now,
    ),
    myProfile: isBeaconMine
        ? profile
        : const Profile(id: 'viewer', displayName: 'Viewer'),
    helpOffers: helpOffers,
    roomParticipantsLoaded: true,
  );
}

ThreadsState _threadsState({int unread = 0}) => ThreadsState(
  threads: [
    RequestThread(
      threadId: RequestThread.generalId,
      kind: RequestThreadKind.general,
      unreadCount: unread,
      messageCount: 1,
      lastMessageAt: DateTime.utc(2026),
      lastMessageAuthorId: 'auth',
    ),
  ],
  resolvedUnreadByThreadId: {RequestThread.generalId: unread},
);

Widget _harness({
  required Widget child,
  required double width,
  double height = 800,
  BeaconViewState? beaconState,
  BeaconViewCubit? beaconCubit,
  Locale locale = const Locale('en'),
  ThreadsCubit? threadsCubit,
  ThreadsState? threadsState,
  PlanState? planState,
  ThemeData? theme,
}) {
  final wc = windowClassForWidth(width);
  final baseTheme = theme ?? TenturaTheme.light();
  final tokens = (baseTheme.extension<TenturaTokens>() ?? TenturaTokens.light)
      .applyWindowClass(wc);
  return MaterialApp(
    theme: baseTheme.copyWith(
      extensions: [
        tokens,
        ...baseTheme.extensions.values.where((e) => e is! TenturaTokens),
      ],
    ),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    locale: locale,
    home: MediaQuery(
      data: MediaQueryData(size: Size(width, height)),
      child: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<BeaconViewCubit>.value(
              value:
                  beaconCubit ??
                  _StaticBeaconViewCubit(
                    beaconState ??
                        _beaconState(unanswered: 2, needCoordination: 3),
                  ),
            ),
            BlocProvider<ThreadsCubit>.value(
              value:
                  threadsCubit ??
                  _StaticThreadsCubit(
                    threadsState ?? _threadsState(unread: 5),
                  ),
            ),
            BlocProvider<PlanCubit>.value(
              value: _StaticPlanCubit(planState ?? _planState(_planWithStep)),
            ),
          ],
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );
}

void registerDiscussionAndPeopleBadgeContrast() {
  for (final theme in unreadMarkerThemes) {
    testWidgets(
      'Unread marker: four text-only tabs distinguish offers from unread messages in ${theme.brightness.name}',
      (
        tester,
      ) async {
        final l10n = lookupL10n(const Locale('en'));
        Future<void> pumpTabs(BeaconViewState state) => tester.pumpWidget(
          _harness(
            width: 720,
            theme: theme,
            beaconState: state,
            threadsState: _threadsState(unread: 3),
            child: BeaconSurfaceTabs(
              isSplit: false,
              selectedSurface: BeaconSurface.now,
              onSurfaceSelected: (_) {},
            ),
          ),
        );
        final author = _beaconState(unanswered: 2);
        final people = find.byKey(TestIds.key(TestIds.beaconTabPeople));
        final chat = find.byKey(TestIds.key(TestIds.beaconTabRoom));
        Finder badgeUnder(Finder tab) =>
            find.descendant(of: tab, matching: find.byType(TenturaCountBadge));

        await pumpTabs(
          author.copyWith(myProfile: const Profile(id: 'non-author')),
        );
        await tester.pumpAndSettle();
        expect(people, findsOneWidget);
        expect(badgeUnder(people), findsNothing);

        await pumpTabs(author);
        await tester.pumpAndSettle();
        final tokens = tester.element(people).tt;
        expectCountBadge(
          tester,
          badge: badgeUnder(people),
          count: '2',
          background: tokens.attentionCounter,
          foreground: tokens.onAttentionCounter,
        );
        await pumpTabs(_beaconState(unanswered: 2, needCoordination: 3));
        await tester.pumpAndSettle();
        expect(badgeUnder(people), findsNWidgets(2));
        expectCountBadge(
          tester,
          badge: find.descendant(
            of: people,
            matching: countBadgeWithLabel('2'),
          ),
          count: '2',
          background: tokens.attentionCounter,
          foreground: tokens.onAttentionCounter,
        );
        expectCountBadge(
          tester,
          badge: find.descendant(
            of: people,
            matching: countBadgeWithLabel('3'),
          ),
          count: '3',
          background: tokens.neutralCounter,
          foreground: tokens.onNeutralCounter,
        );
        _expectTextOnlyTabs({
          TestIds.beaconTabNow: l10n.labelBeaconTabNow,
          TestIds.beaconTabPlan: l10n.labelBeaconTabPlan,
          TestIds.beaconTabRoom: l10n.labelBeaconTabChat,
          TestIds.beaconTabPeople: l10n.labelBeaconTabPeople,
        });
        final discussionText = find.descendant(
          of: chat,
          matching: find.text(l10n.labelBeaconTabChat),
        );
        final chatBadge = badgeUnder(chat);
        expect(
          tester.getRect(chatBadge).left,
          greaterThanOrEqualTo(tester.getRect(discussionText).right),
        );
        expect(
          tester.getCenter(chatBadge).dy,
          closeTo(tester.getCenter(discussionText).dy, 2),
        );
        expectUnreadMarker(
          tester,
          badgeUnder(chat),
          label: '3',
          surfaces: [theme.scaffoldBackgroundColor],
        );
        expectCountBadge(
          tester,
          badge: badgeUnder(chat),
          count: '3',
          background: theme.colorScheme.primary,
          foreground: theme.colorScheme.onPrimary,
        );
      },
    );

    testWidgets(
      'Unread marker: Discussion keeps its accent count on the tab label corner in ${theme.brightness.name}',
      (tester) async {
        // A pane narrower than a phone forces corner counts with the same four labels.
        await tester.binding.setSurfaceSize(const Size(272, 667));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          _harness(
            width: 272,
            height: 667,
            locale: const Locale('ru'),
            theme: theme,
            beaconState: _beaconState(),
            threadsState: _threadsState(unread: 3),
            child: BeaconSurfaceTabs(
              isSplit: false,
              selectedSurface: BeaconSurface.now,
              onSurfaceSelected: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final tab = find.byKey(TestIds.key(TestIds.beaconTabRoom));
        final label = find.descendant(
          of: tab,
          matching: find.text(
            lookupL10n(const Locale('ru')).labelBeaconTabChat,
          ),
        );
        final badge = find.descendant(
          of: tab,
          matching: countBadgeWithLabel('3'),
        );
        expect(
          tester.getRect(badge).center.dy,
          lessThan(tester.getRect(label).center.dy),
        );
        expect(tester.takeException(), isNull);
        expectUnreadMarker(
          tester,
          badge,
          label: '3',
          surfaces: [theme.scaffoldBackgroundColor],
        );
      },
    );
  }
}

void main() {
  const seen = '2026-01-04T02:57:47.339855Z';
  // The first response matches the live GraphQL contract covered by the PG
  // test. The second replays the reported wire response, not a requirement
  // that the server round a timestamp or that the client round every read.
  for (final (scenario, listedCursor) in const [
    ('with the exact cursor', seen),
    (
      'when the list omits the confirmed sub-millisecond digits',
      '2026-01-04T02:57:47.339Z',
    ),
  ]) {
    testWidgets(
      'Discussion shows one unread reply on Overview after catching up $scenario',
      (tester) async {
        await usePhoneSurface(tester);
        registerRoomCubitProfileCubit('auth');
        const id = 'parent-1';
        const earlier = '2026-01-04T02:57:47.339854Z';
        const arrival = '2026-01-04T02:58:00.369Z';
        final realtime = buildTestRealtimeSync();
        addTearDown(realtime.port.dispose);
        final watermark = RoomReadWatermarkStore.testing();
        addTearDown(watermark.dispose);

        Map<String, dynamic> list({
          required String cursor,
          required int unread,
          required String latest,
        }) => {
          '__typename': 'query_root',
          'beaconThreads': [
            {
              '__typename': 'v2_BeaconThreadRow',
              'threadId': 'general',
              'threadKind': 'general',
              'messageCount': latest == arrival ? 3 : 2,
              'unreadCount': unread,
              'lastSeenAt': cursor,
              'lastMessageAt': latest,
              'lastMessageAuthorId': 'helper',
              'lastMessagePreview': null,
            },
          ],
        };
        final responses = {
          'MarkThreadSeen': {
            '__typename': 'mutation_root',
            'MarkThreadSeen': {
              '__typename': 'v2_BeaconRoomSeenResult',
              'beaconId': id,
              'threadItemId': null,
              'seenAt': seen,
            },
          },
          'BeaconThreadsList': list(cursor: earlier, unread: 1, latest: seen),
        };
        await withRemoteWire(responses, [], (remote) async {
          final repo = BeaconThreadsRepository(remote, realtime.port);
          addTearDown(repo.dispose);
          final chat = roomCubitMakeCase(
            repo,
            watermarkStore: watermark,
            realtimeSyncCase: realtime.case_,
          );
          final threads = ThreadsCubit(beaconId: id, beaconThreadsCase: chat);
          addTearDown(threads.close);

          // A message posted within the same millisecond is still new. Once
          // read locally, it must stay hidden while the write is pending.
          chat.observeServerReadThrough(id, DateTime.parse(earlier));
          await threads.fetch();
          expect(threads.state.threadsTabUnreadCount, 1);
          chat.observeReadThrough(id, DateTime.parse(seen));
          await tester.pump();
          expect(threads.state.threadsTabUnreadCount, 0);

          await chat.markRoomSeenIfAllowed(
            beaconId: id,
            readThroughAt: DateTime.parse(seen),
          );
          expect(chat.syncedAt(id), DateTime.parse(seen));
          responses['BeaconThreadsList'] = list(
            cursor: seen,
            unread: 0,
            latest: seen,
          );
          await threads.fetch();
          expect(threads.state.threads.single.unreadCount, 0);
          await tester.pumpWidget(
            _harness(
              width: kPhoneSurface.width,
              height: kPhoneSurface.height,
              locale: const Locale('ru'),
              beaconState: _beaconState(),
              threadsCubit: threads,
              planState: _planState(null),
              child: BeaconSurfaceTabs(
                isSplit: false,
                selectedSurface: BeaconSurface.now,
                onSurfaceSelected: (_) {},
              ),
            ),
          );
          final tab = find.byKey(TestIds.key(TestIds.beaconTabRoom));
          final badge = find.descendant(
            of: tab,
            matching: find.byType(TenturaCountBadge),
          );
          expect(tab, findsOneWidget);
          expect(badge, findsNothing);

          responses['BeaconThreadsList'] = list(
            cursor: listedCursor,
            unread: 1,
            latest: arrival,
          );
          realtime.port.emitChange(
            const RealtimeEntityChange(
              kind: RealtimeEntityKind.roomMessage,
              aggregateId: id,
              operation: RealtimeOperation.insert,
              source: RealtimeChangeSource.serverInvalidation,
              actorUserId: 'helper',
              childId: 'reply',
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpAndSettle();
          final refreshed = threads.state.threads.single;
          if (listedCursor == seen) {
            expect(refreshed.lastSeenAt, chat.syncedAt(id));
          }
          expect(refreshed.lastMessageAt, DateTime.parse(arrival));
          expect(refreshed.unreadCount, 1);
          // The tab consumes the resolved count, not the raw row count.
          expect(
            (
              resolved: watermark.resolveUnread(
                beaconId: id,
                threadId: refreshed.threadId,
                serverCount: refreshed.unreadCount,
                serverSeenAt: refreshed.lastSeenAt,
              ),
              tab: threads.state.threadsTabUnreadCount,
            ),
            (resolved: 1, tab: 1),
          );
          expect(
            find.descendant(of: badge, matching: find.text('1')),
            findsOneWidget,
          );
        }, sessionSubject: 'auth');
      },
    );
  }

  testWidgets('split Requests show text-only Overview and People tabs', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        width: 720,
        beaconState: _beaconState(),
        threadsState: _threadsState(),
        planState: _planState(null),
        child: BeaconSurfaceTabs(
          isSplit: true,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(TestIds.key(TestIds.beaconTabRoom)), findsNothing);
    expect(find.byKey(TestIds.key(TestIds.beaconTabPlan)), findsNothing);
    final l10n = lookupL10n(const Locale('en'));
    _expectTextOnlyTabs({
      TestIds.beaconTabNow: l10n.labelBeaconTabNow,
      TestIds.beaconTabPeople: l10n.labelBeaconTabPeople,
    });
  });

  testWidgets(
    'People text and YOU cue agree on actionable offers',
    (
      tester,
    ) async {
      final l10n = lookupL10n(const Locale('en'));
      final reviewOne = l10n.beaconHudYouAuthorReview(1);
      final base = _beaconState(
        unanswered: 1,
      ).copyWith(load: BeaconViewLoad.ready);
      final offer = base.helpOffers.single;
      final backup = offer.copyWith(offerKind: 1);
      final scenarios =
          <(String, BeaconStatus, TimelineHelpOffer, Profile, int)>[
            ('ordinary pending', BeaconStatus.open, offer, base.myProfile, 1),
            ('Open backup', BeaconStatus.open, backup, base.myProfile, 1),
            (
              'Needs more help backup',
              BeaconStatus.needsMoreHelp,
              backup,
              base.myProfile,
              1,
            ),
            (
              'Enough help backup',
              BeaconStatus.enoughHelp,
              backup,
              base.myProfile,
              0,
            ),
            (
              'withdrawn',
              BeaconStatus.open,
              offer.copyWith(isWithdrawn: true),
              base.myProfile,
              0,
            ),
            (
              'resolved',
              BeaconStatus.open,
              offer.copyWith(
                coordinationResponse: CoordinationResponseType.useful,
              ),
              base.myProfile,
              0,
            ),
            (
              'admitted',
              BeaconStatus.open,
              offer.copyWith(roomAccess: RoomAccessBits.admitted),
              base.myProfile,
              0,
            ),
            (
              'viewer cannot act',
              BeaconStatus.open,
              offer,
              const Profile(id: 'another-viewer'),
              0,
            ),
          ];
      final actual = <String, (List<String?>, bool)>{};
      final scenariosWithIcons = <String>[];
      for (final (label, status, offer, viewer, _) in scenarios) {
        final state = base.copyWith(
          beacon: base.beacon.copyWith(status: status),
          myProfile: viewer,
          helpOffers: [offer],
          pendingBackupOfferers: offer.isBackup ? {offer.user.id} : const {},
        );
        final cubit = _StaticBeaconViewCubit(state);
        addTearDown(cubit.close);
        await tester.pumpWidget(
          _harness(
            width: 720,
            beaconCubit: cubit,
            threadsState: _threadsState(),
            planState: _planState(null),
            child: BeaconSurfaceTabs(
              isSplit: false,
              selectedSurface: BeaconSurface.now,
              onSurfaceSelected: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        final people = find.byKey(TestIds.key(TestIds.beaconTabPeople));
        expect(people, findsOneWidget);
        final icons = find.descendant(of: people, matching: find.byType(Icon));
        if (icons.evaluate().isNotEmpty) scenariosWithIcons.add(label);
        final labels = find.descendant(
          of: find.descendant(
            of: people,
            matching: find.byType(TenturaCountBadge),
          ),
          matching: find.byType(Text),
        );
        actual[label] = (
          tester.widgetList<Text>(labels).map((w) => w.data).toList(),
          beaconHudYouLine(l10n, state) == reviewOne,
        );
      }
      for (final (label, _, _, _, count) in scenarios) {
        final (badge, cue) = actual[label]!;
        expect(
          badge,
          count == 0 ? isEmpty : ['1'],
          reason: '$label: People badge',
        );
        expect(cue, count == 1, reason: '$label: YOU cue');
      }
      expect(
        scenariosWithIcons,
        isEmpty,
        reason: 'People always uses text, with or without a badge',
      );
    },
  );

  group('Component styling', () {
    testWidgets(
      'pending offers on my Request use the attention count badge on People',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final harness = (await tester.runAsync(() async {
          final harness = AuthorSeenHarness(
            viewer: kAuthor,
            rows: [
              for (var index = 0; index < 7; index++)
                pendingOfferRow(
                  offerer: Profile(
                    id: 'Uhelper00000${index + 1}',
                    displayName: 'Помощник',
                  ),
                ),
            ],
          );
          addTearDown(harness.dispose);
          await harness.load();
          return harness;
        }))!;
        await tester.pumpWidget(
          _harness(
            width: kPhoneSurface.width,
            locale: const Locale('ru'),
            beaconCubit: harness.cubit,
            threadsState: _threadsState(),
            planState: _planState(null),
            child: BeaconSurfaceTabs(
              isSplit: false,
              selectedSurface: BeaconSurface.now,
              onSurfaceSelected: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final peopleTab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
        final badge = find.descendant(
          of: peopleTab,
          matching: countBadgeWithLabel('7'),
        );
        final tokens = tester.element(peopleTab).tt;
        expectCountBadge(
          tester,
          badge: badge,
          count: '7',
          background: tokens.attentionCounter,
          foreground: tokens.onAttentionCounter,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  // The labelled tests use 720 px: in the test font «Discussion» (#609)
  // no longer fits a 140 px slot, and the bar then shows icons only.
  testWidgets('People is labeled at index 3 when not split', (tester) async {
    await tester.pumpWidget(
      _harness(
        width: 720,
        child: BeaconSurfaceTabs(
          isSplit: false,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('Plan'), findsOneWidget);
    expect(find.text('Discussion'), findsOneWidget);
    expect(find.text('People'), findsOneWidget);
  });

  testWidgets('split tabs put People after Overview without a tab icon', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        width: 420,
        child: BeaconSurfaceTabs(
          isSplit: true,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Discussion'), findsNothing);
    expect(find.text('Overview'), findsOneWidget);
    expect(find.text('People'), findsOneWidget);
    expect(
      tester.getCenter(find.text('People')).dx,
      greaterThan(tester.getCenter(find.text('Overview')).dx),
    );
    expect(find.byIcon(Icons.people_outline), findsNothing);
    expect(find.byIcon(Icons.forum_outlined), findsNothing);
  });

  testWidgets('tapping a tab emits the right BeaconSurface', (tester) async {
    final selected = <BeaconSurface>[];
    await tester.pumpWidget(
      _harness(
        width: 720,
        child: BeaconSurfaceTabs(
          isSplit: false,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: selected.add,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Discussion'));
    await tester.pump();
    expect(selected, [BeaconSurface.room]);

    await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
    await tester.pump();
    expect(selected, [BeaconSurface.room, BeaconSurface.people]);

    await tester.tap(find.text('Plan'));
    await tester.pump();
    expect(selected, [
      BeaconSurface.room,
      BeaconSurface.people,
      BeaconSurface.plan,
    ]);
  });

  testWidgets('selected-but-hidden ROOM falls back to NOW index', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        width: 360,
        child: BeaconSurfaceTabs(
          isSplit: true,
          selectedSurface: BeaconSurface.room,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    final tabs = tester.widget<TenturaUnderlineTabs>(
      find.byType(TenturaUnderlineTabs),
    );
    expect(tabs.selectedIndex, 0);
  });

  testWidgets('badges land on CHAT and People in non-split mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      _harness(
        width: 360,
        beaconState: _beaconState(unanswered: 2, needCoordination: 3),
        threadsState: _threadsState(unread: 5),
        child: BeaconSurfaceTabs(
          isSplit: false,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('5'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    // A labeled People tab has room for the coordination count too.
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('badges land on People only in split mode', (tester) async {
    await tester.pumpWidget(
      _harness(
        width: 360,
        beaconState: _beaconState(unanswered: 2, needCoordination: 3),
        threadsState: _threadsState(unread: 5),
        child: BeaconSurfaceTabs(
          isSplit: true,
          selectedSurface: BeaconSurface.now,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(find.text('5'), findsNothing);
    expect(find.text('2'), findsOneWidget);
  });

  testWidgets(
    'four tabs share the width when labels and counts fit equal slots',
    (
      tester,
    ) async {
      await tester.pumpWidget(
        _harness(
          width: 720,
          child: BeaconSurfaceTabs(
            isSplit: false,
            selectedSurface: BeaconSurface.now,
            onSurfaceSelected: (_) {},
          ),
        ),
      );
      await tester.pump();

      final widths = tester
          .renderObjectList<RenderBox>(
            find.descendant(
              of: find.byType(TenturaUnderlineTabs),
              matching: find.byType(InkWell),
            ),
          )
          .map((box) => box.size.width)
          .toList();
      expect(widths, hasLength(4));
      expect(widths[0], closeTo(widths[1], 0.01));
      expect(widths[1], closeTo(widths[2], 0.01));
      expect(widths[2], closeTo(widths[3], 0.01));
    },
  );

  testWidgets('reselecting the active tab calls onSurfaceReselected', (
    tester,
  ) async {
    final reselected = <BeaconSurface>[];
    await tester.pumpWidget(
      _harness(
        width: 720,
        child: BeaconSurfaceTabs(
          isSplit: false,
          selectedSurface: BeaconSurface.room,
          onSurfaceSelected: (_) {},
          onSurfaceReselected: reselected.add,
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Discussion'));
    await tester.pump();
    expect(reselected, [BeaconSurface.room]);
  });

  testWidgets('People tab uses stable test id and semantics', (tester) async {
    await tester.pumpWidget(
      _harness(
        width: 360,
        child: BeaconSurfaceTabs(
          isSplit: false,
          selectedSurface: BeaconSurface.people,
          onSurfaceSelected: (_) {},
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>(TestIds.beaconTabPeople)),
      findsOneWidget,
    );
    // By the semantics id, not the icon: whether the 360 px row shows icons
    // or labels depends on the font the labels are measured with.
    final peopleSemantics = tester.getSemantics(
      find.bySemanticsIdentifier(TestIds.beaconTabPeople),
    );
    expect(peopleSemantics.label, contains('People'));
    expect(peopleSemantics.flagsCollection.isButton, isTrue);
    expect(peopleSemantics.flagsCollection.isSelected, Tristate.isTrue);
  });

  group('#546: no Plan tab until the Request has a plan step', () {
    Future<void> pumpTabs(
      WidgetTester tester, {
      required PlanState planState,
      BeaconSurface selected = BeaconSurface.now,
      bool isSplit = false,
    }) async {
      await tester.pumpWidget(
        _harness(
          width: 720,
          planState: planState,
          child: BeaconSurfaceTabs(
            isSplit: isSplit,
            selectedSurface: selected,
            onSurfaceSelected: (_) {},
          ),
        ),
      );
      await tester.pump();
    }

    final planTab = find.byKey(TestIds.key(TestIds.beaconTabPlan));

    testWidgets('no plan: no Plan tab, three tabs left', (tester) async {
      await pumpTabs(tester, planState: _planState(null));

      expect(planTab, findsNothing);
      expect(find.text('Plan'), findsNothing);
      final tabs = tester.widget<TenturaUnderlineTabs>(
        find.byType(TenturaUnderlineTabs),
      );
      expect(tabs.tabs, hasLength(3));
      expect(find.byKey(TestIds.key(TestIds.beaconTabNow)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.beaconTabRoom)), findsOneWidget);
      expect(find.byKey(TestIds.key(TestIds.beaconTabPeople)), findsOneWidget);
    });

    testWidgets('a plan with no steps (all removed): no Plan tab', (
      tester,
    ) async {
      await pumpTabs(
        tester,
        planState: _planState(
          const BeaconPlan(beaconId: 'parent-1', editable: true),
        ),
      );

      expect(planTab, findsNothing);
    });

    testWidgets('split window without a plan: Now and People only', (
      tester,
    ) async {
      await pumpTabs(tester, planState: _planState(null), isSplit: true);

      final tabs = tester.widget<TenturaUnderlineTabs>(
        find.byType(TenturaUnderlineTabs),
      );
      expect(tabs.tabs, hasLength(2));
      expect(planTab, findsNothing);
    });

    testWidgets('a plan with a step: the Plan tab is back (guard)', (
      tester,
    ) async {
      await pumpTabs(tester, planState: _planState(_planWithStep));

      expect(planTab, findsOneWidget);
    });

    testWidgets('tapping People without a plan still emits People', (
      tester,
    ) async {
      final selected = <BeaconSurface>[];
      await tester.pumpWidget(
        _harness(
          width: 720,
          planState: _planState(null),
          child: BeaconSurfaceTabs(
            isSplit: false,
            selectedSurface: BeaconSurface.now,
            onSurfaceSelected: selected.add,
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
      await tester.pump();
      expect(selected, [BeaconSurface.people]);
    });
  });

  // Run the bundled-font cases after tests that use the default test font.
  testWidgets(
    'at 360 px Request tabs respond to taps and show full 14/20 labels',
    (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      final selected = <BeaconSurface>[];
      await tester.pumpWidget(
        _harness(
          width: 360,
          child: BeaconSurfaceTabs(
            isSplit: false,
            selectedSurface: BeaconSurface.now,
            onSurfaceSelected: selected.add,
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      for (final id in [
        TestIds.beaconTabPlan,
        TestIds.beaconTabRoom,
        TestIds.beaconTabPeople,
      ]) {
        await tester.tap(find.byKey(TestIds.key(id)));
        await tester.pump();
      }
      expect(selected, [
        BeaconSurface.plan,
        BeaconSurface.room,
        BeaconSurface.people,
      ]);
      expect(tester.takeException(), isNull);

      final weights = <FontWeight?>[];
      for (final label in ['Overview', 'Plan', 'Discussion', 'People']) {
        final text = find.text(label);
        expect(text, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(text);
        final style = paragraph.text.style!;
        expect(paragraph.didExceedMaxLines, isFalse, reason: label);
        expect(style.fontSize, 14, reason: label);
        expect(style.fontSize! * style.height!, 20, reason: label);
        weights.add(style.fontWeight);
      }
      expect(weights, [
        FontWeight.w600,
        FontWeight.w500,
        FontWeight.w500,
        FontWeight.w500,
      ]);
    },
  );

  testWidgets('narrow Russian Request tabs keep full labels at 14 px', (
    tester,
  ) async {
    await tester.runAsync(loadBundledBodyFont);
    final realtime = buildTestRealtimeSync();
    addTearDown(realtime.port.dispose);
    const requestId = 'Brequest00001';
    const viewer = Profile(id: 'Uviewer000001', displayName: 'Омар');
    const emptyOffers = {
      '__typename': 'beacon_help_offer_aggregate',
      'aggregate': null,
    };
    final requests = <WireSent>[];
    late BeaconViewCubit cubit;
    await tester.runAsync(() async {
      await withRemoteWire(
        {
          'BeaconFetchById': {
            '__typename': 'query_root',
            'beacon_by_pk': {
              '__typename': 'beacon',
              'id': requestId,
              'title': 'Принести лестницу',
              'description': '',
              'needs': '',
              'tags': '',
              'created_at': '2026-06-01T12:00:00Z',
              'updated_at': '2026-06-01T12:00:00Z',
              'status': BeaconStatus.open.smallintValue,
              'kind': 0,
              'forward_policy': 1,
              'cover_source': 0,
              'viewer_can_forward': false,
              'is_discoverable': true,
              'author': {
                '__typename': 'user',
                'id': viewer.id,
                'display_name': viewer.displayName,
                'description': '',
              },
              'beacon_images': <Object>[],
              'post_draft_attachments': <Object>[],
              'active_help_offers': <Object>[],
              'participant_help_offers': <Object>[],
              'admitted_helpers': <Object>[],
              'help_offers_aggregate': emptyOffers,
              'unanswered_help_offers': emptyOffers,
              'admitted_helpers_aggregate': emptyOffers,
            },
          },
        },
        requests,
        (remote) async {
          final repo = BeaconRepository(remote, realtime.port);
          addTearDown(repo.dispose);
          cubit = BeaconViewCubit(
            id: requestId,
            myProfile: viewer,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: repo,
              realtimeSyncCase: realtime.case_,
            ),
            effects: FakeUiEffectPort(),
          );
          addTearDown(cubit.close);
          if (!cubit.state.beaconContextLoaded) {
            await cubit.stream
                .firstWhere((state) => state.beaconContextLoaded)
                .timeout(const Duration(seconds: 10));
          }
        },
      );
    });
    expect(
      requests.map((request) => request.operationName),
      contains('BeaconFetchById'),
    );
    expect(cubit.state.beacon.id, requestId);
    expect(cubit.state.isBeaconMine, isTrue);

    final weights = <FontWeight?>[];
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [360.0, kPhoneSurface.width]) {
      await tester.binding.setSurfaceSize(Size(width, kPhoneSurface.height));
      await tester.pumpWidget(
        _harness(
          width: width,
          height: kPhoneSurface.height,
          locale: const Locale('ru'),
          beaconCubit: cubit,
          threadsState: _threadsState(),
          child: BeaconSurfaceTabs(
            isSplit: false,
            selectedSurface: BeaconSurface.now,
            onSurfaceSelected: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in ['Обзор', 'План', 'Обсуждение', 'Люди']) {
        final text = find.text(label);
        expect(text, findsOneWidget, reason: '$label at ${width}px');
        final paragraph = tester.renderObject<RenderParagraph>(text);
        final style = paragraph.text.style!;
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: '$label at ${width}px',
        );
        expect(style.fontSize, 14, reason: '$label at ${width}px');
        expect(
          style.fontSize! * style.height!,
          20,
          reason: '$label at ${width}px',
        );
        weights.add(style.fontWeight);
      }
    }

    expect(weights, [
      for (var width = 0; width < 2; width++) ...[
        FontWeight.w600,
        FontWeight.w500,
        FontWeight.w500,
        FontWeight.w500,
      ],
    ]);
  });

  testWidgets(
    'the Request screen shows two offers on the text-only People tab',
    (
      tester,
    ) async {
      await tester.runAsync(loadBundledBodyFont);
      const size = Size(720, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(unregisterBeaconViewHarnessGetIt);
      await pumpBeaconViewHarness(
        tester,
        size: size,
        beaconState: beaconViewHarnessAuthorState().copyWith(
          helpOffers: _beaconState(unanswered: 2).helpOffers,
        ),
        threadsState: beaconViewHarnessThreadsState(),
        plan: kBeaconViewHarnessOneStepPlan,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final tab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
      final tokens = tester.element(tab).tt;
      expectCountBadge(
        tester,
        badge: find.descendant(
          of: tab,
          matching: find.byType(TenturaCountBadge),
        ),
        count: '2',
        background: tokens.attentionCounter,
        foreground: tokens.onAttentionCounter,
      );
      final l10n = lookupL10n(const Locale('en'));
      _expectTextOnlyTabs({
        TestIds.beaconTabNow: l10n.labelBeaconTabNow,
        TestIds.beaconTabPlan: l10n.labelBeaconTabPlan,
        TestIds.beaconTabRoom: l10n.labelBeaconTabChat,
        TestIds.beaconTabPeople: l10n.labelBeaconTabPeople,
      });
    },
  );
}

void _expectTextOnlyTabs(Map<String, String> labels) {
  for (final entry in labels.entries) {
    final tab = find.byKey(TestIds.key(entry.key));
    expect(
      find.descendant(of: tab, matching: find.text(entry.value)),
      findsOneWidget,
    );
  }
  expect(
    [
      for (final id in labels.keys)
        ...find
            .descendant(
              of: find.byKey(TestIds.key(id)),
              matching: find.byType(Icon),
            )
            .evaluate(),
    ],
    isEmpty,
    reason: 'Tab labels must not be accompanied or replaced by icons',
  );
}
