import 'dart:async';
import 'dart:ui' show PointerDeviceKind, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/attention_actor_profiles_case.dart';
import 'package:tentura/domain/entity/author_invite.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/beacon_view/ui/widget/closed_request_banner.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_my_invite_banner.dart';
import 'package:tentura/features/beacon_view/ui/widget/request_access_reason_banner.dart';
import 'package:tentura/features/closure/domain/entity/closure_result.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/snack_bar_clearance.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/first_load_gate_finders.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/compact_composer.dart';
import '../beacon_threads/support/room_send_harness.dart';

import '../inbox/author_invite_test_support.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_case_test_support.dart'
    show FakeBeaconViewClosureRepository;
import 'beacon_view_screen_harness.dart';
import 'request_discussion_wire.dart';
import 'request_phone_fixtures.dart';
import 'request_reading_finders.dart' as reading;

const _childCount = 22;
String _childId(int index) => 'child-$index';

class HierarchyWithActiveChildren extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  HierarchyWithActiveChildren()
    : super(
        BeaconHierarchyState(
          capabilities: const BeaconHierarchyCapabilities(
            canListChildren: true,
            canCreateChild: false,
          ),
          active: BeaconHierarchyGroupSlice(
            items: [
              for (var index = 0; index < _childCount; index++)
                BeaconHierarchySummary(
                  beaconId: _childId(index),
                  title: 'Collect supplies for station $index',
                  status: BeaconStatus.open,
                  publishedAt: kBeaconViewHarnessNow,
                  isTombstone: false,
                ),
            ],
          ),
        ),
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AuthorWithOffers extends Mock implements BeaconViewCubit {
  @override
  final state = beaconViewHarnessAuthorState().copyWith(
    helpOffers: [
      for (var index = 0; index < 12; index++)
        TimelineHelpOffer(
          user: Profile(id: 'helper-$index', displayName: 'Volunteer $index'),
          message: 'I can collect and deliver the supplies on Saturday.',
          createdAt: kBeaconViewHarnessNow,
          updatedAt: kBeaconViewHarnessNow,
        ),
    ],
  );

  @override
  Stream<BeaconViewState> get stream => const Stream.empty();
  @override
  Future<void> reportPeopleSurfaceViewed() async {}
  @override
  Future<void> prefetchForwards() async {}

  @override
  Future<void> prefetchPeopleForwards() async {}
}

Future<void> _dragContent(
  WidgetTester tester,
  Finder surface,
  double dy,
) async {
  // The initial movement crosses touch slop before the requested content move.
  await tester.drag(surface, Offset(0, dy + dy.sign * kDragSlopDefault));
  await tester.pumpAndSettle();
}

void requestTabsScrollScenario() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'phone tabs pin below the toolbar and restore each reading position',
    (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = kBeaconViewHarnessCompact;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final hierarchy = HierarchyWithActiveChildren();
      addTearDown(hierarchy.close);
      final author = _AuthorWithOffers();
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: author.state,
        beaconViewCubit: author,
        threadsState: beaconViewHarnessThreadsState(),
        hierarchyCubit: hierarchy,
      );
      await tester.pumpAndSettle();

      final overview = find.byType(BeaconNowSurface);
      final people = find.byType(BeaconPeopleSurface);
      final row = find.byType(BeaconSurfaceTabs);
      final bar = find.descendant(
        of: find.byType(BeaconViewScreen),
        matching: find.byType(TenturaTopBar),
      );
      expect(bar, findsOneWidget);
      final nowTab = find.byKey(TestIds.key(TestIds.beaconTabNow));
      final peopleTab = find.byKey(TestIds.key(TestIds.beaconTabPeople));
      double barBottom() => tester.getBottomLeft(bar).dy;
      double tabsTop() => tester.getTopLeft(row).dy;
      ScrollPosition position(Finder surface) => tester
          .state<ScrollableState>(
            find
                .descendant(of: surface, matching: find.byType(Scrollable))
                .first,
          )
          .position;

      final phoneViewport = Offset.zero & kBeaconViewHarnessCompact;
      // The visible Overview area starts under the pinned tabs, so a header
      // hiding behind the tab band does not count as scrolled away.
      Rect bodyViewport() => Rect.fromLTRB(
        phoneViewport.left,
        tester.getBottomLeft(row).dy,
        phoneViewport.right,
        phoneViewport.bottom,
      );

      // Single pane: the tabs sit right under the toolbar from first paint
      // and the full detail header scrolls only inside the Overview body.
      void expectTabsPinnedAndHeaderInOverview() {
        expect(tabsTop(), closeTo(barBottom(), 0.5));
        expect(requestDetailHeader, findsOneWidget);
        expect(
          find.descendant(of: overview, matching: requestDetailHeader),
          findsOneWidget,
          reason: 'The detail header belongs to the Overview body only',
        );
        expect(
          tester.getRect(requestDetailHeader).top,
          greaterThanOrEqualTo(tester.getBottomLeft(row).dy - 0.5),
        );
      }

      expectTabsPinnedAndHeaderInOverview();
      await _dragContent(tester, overview, -600);
      expect(tabsTop(), closeTo(barBottom(), 0.5));
      // A lazily unmounted header is valid, but no portion of a mounted
      // header may remain visible below the Request toolbar.
      void expectHeaderOutsideViewport() {
        final viewport = bodyViewport();
        final visibleHeaderRects = tester
            .renderObjectList<RenderBox>(requestDetailHeader)
            .map((box) => box.localToGlobal(Offset.zero) & box.size)
            .where((rect) => rect.overlaps(viewport));
        expect(
          visibleHeaderRects,
          isEmpty,
          reason:
              'No part of the detail header should intersect the body viewport',
        );
      }

      expectHeaderOutsideViewport();
      expect(
        position(overview).pixels,
        greaterThan(0),
        reason: 'The drag scrolled the Overview body itself',
      );
      expect(position(overview).maxScrollExtent, greaterThan(1200));
      final beforeSecondDrag = position(overview).pixels;
      await _dragContent(tester, overview, -600);
      expect(position(overview).pixels - beforeSecondDrag, closeTo(600, 0.5));
      expect(tabsTop(), closeTo(barBottom(), 0.5));
      expectHeaderOutsideViewport();
      final semantics = tester.ensureSemantics();
      try {
        await tester.tap(peopleTab);
        await tester.pumpAndSettle();
        expect(people, findsOneWidget);
        expect(
          tester
              .getSemantics(find.bySemanticsIdentifier(TestIds.beaconTabPeople))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
      } finally {
        semantics.dispose();
      }
      await tester.tap(nowTab);
      await tester.pumpAndSettle();

      await _dragContent(tester, overview, 1600);
      expect(position(overview).pixels, closeTo(0, 0.5));
      expectTabsPinnedAndHeaderInOverview();

      await _dragContent(tester, overview, -400);
      final overviewOffset = position(overview).pixels;
      expect(overviewOffset, greaterThan(0));
      final viewport = tester.getRect(overview);
      final visibleChild =
          [
            for (var index = 0; index < _childCount; index++)
              find.byKey(
                TestIds.key(TestIds.childRequestCard(_childId(index))),
              ),
          ].firstWhere(
            (child) =>
                child.evaluate().isNotEmpty &&
                tester.getRect(child).overlaps(viewport),
          );
      final childTop = tester.getTopLeft(visibleChild).dy;

      await tester.tap(peopleTab);
      await tester.pumpAndSettle();
      expect(position(people).pixels, closeTo(0, 0.5));
      await _dragContent(tester, people, -200);
      final peopleOffset = position(people).pixels;
      // People has no parent scroll: when no tap target sits under the
      // finger its scroll wins the gesture at pointer-down and follows the
      // whole drag, slop included; otherwise it wins after the slop.
      expect(
        peopleOffset,
        anyOf(closeTo(200, 0.5), closeTo(200 + kDragSlopDefault, 0.5)),
        reason: 'The drag scrolled the People body by the finger travel',
      );

      await tester.tap(nowTab);
      await tester.pumpAndSettle();
      final restoredOverview = position(overview).pixels;
      final restoredChildTop = visibleChild.evaluate().isEmpty
          ? null
          : tester.getTopLeft(visibleChild).dy;
      await tester.tap(peopleTab);
      await tester.pumpAndSettle();
      expect(
        [restoredOverview, restoredChildTop, position(people).pixels],
        [
          closeTo(overviewOffset, 0.5),
          closeTo(childTop, 0.5),
          closeTo(peopleOffset, 0.5),
        ],
        reason:
            'Switching tabs must restore both scroll offsets and the visible row',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone Request opened on Discussion keeps tabs under the toolbar on every '
    'tab without any collapse gesture',
    (tester) async {
      final base = beaconViewHarnessAuthorState();
      final state = base.copyWith(
        beacon: base.beacon.copyWith(
          title: kRequestLongRuTitle,
          images: const [kRequestPhoto],
        ),
      );
      await pumpBeaconViewHarness(
        tester,
        size: kRequestRuPhone,
        locale: const Locale('ru'),
        beaconState: state,
        threadsState: beaconViewHarnessThreadsState(),
        viewTab: kBeaconViewTabThreads,
        plan: kBeaconViewHarnessOneStepPlan,
      );
      await _pumpUntilFound(tester, find.byType(ThreadDetail));

      final geometry = _RequestGeometry(tester)
        ..expectTabsPinned('first reveal on Discussion');
      expect(requestDetailHeader, findsNothing);
      expect(
        inside(geometry.bar, find.text(kRequestLongRuTitle)),
        findsOneWidget,
        reason: 'The Request title lives in the fixed toolbar',
      );
      _expectNoNestedScrollAround(find.byType(ThreadDetail));

      for (final (tab, body, isOverview) in [
        (TestIds.beaconTabNow, find.byType(BeaconNowSurface), true),
        (TestIds.beaconTabPlan, find.byType(BeaconPlanSurface), false),
        (TestIds.beaconTabPeople, find.byType(BeaconPeopleSurface), false),
        // beaconTabRoom is the Discussion (Chat) tab: BeaconSurface.room.
        (TestIds.beaconTabRoom, find.byType(ThreadDetail), false),
      ]) {
        await tester.tap(find.byKey(TestIds.key(tab)));
        await _pumpUntilFound(tester, body);
        await _settleBriefly(tester);
        expect(body, findsOneWidget, reason: '$tab body');
        geometry.expectTabsPinned('after selecting $tab');
        if (isOverview) {
          expect(
            find.descendant(of: body, matching: requestDetailHeader),
            findsOneWidget,
            reason: 'Overview owns the full detail header',
          );
          _expectHeaderInOverviewScrollOnly();
        } else {
          expect(requestDetailHeader, findsNothing, reason: '$tab body');
          _expectNoNestedScrollAround(body);
        }
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final messageCount in [0, 1]) {
    testWidgets(
      'phone Discussion with $messageCount messages fills the height between '
      'the tabs and the bottom edge',
      (tester) async {
        final room = await seedRequestRoom(tester, messageCount: messageCount);
        await pumpBeaconViewHarness(
          tester,
          size: kRequestRuPhone,
          locale: const Locale('ru'),
          beaconState: beaconViewHarnessAuthorState(),
          threadsState: beaconViewHarnessThreadsState(),
          viewTab: kBeaconViewTabThreads,
          host: room.host,
          roomRepo: room.repo,
        );
        await _pumpUntilFound(tester, find.byType(BeaconRoomComposer));
        await _settleBriefly(tester);

        final geometry = _RequestGeometry(tester)
          ..expectTabsPinned('Discussion with $messageCount messages');
        expect(
          tester.getTopLeft(find.byType(ThreadDetail)).dy,
          closeTo(geometry.tabsBottom, 0.5),
          reason: 'The chat starts right under the tabs',
        );
        expect(
          tester.getBottomLeft(find.byType(ThreadDetail)).dy,
          closeTo(geometry.bodyBottom, 0.5),
          reason: 'The chat reaches the bottom of the screen body',
        );
        geometry.expectComposerAtChatBottom();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'dragging the phone Discussion scrolls only the chat list',
    (tester) async {
      final room = await seedRequestRoom(tester, messageCount: 40);
      await pumpBeaconViewHarness(
        tester,
        size: kRequestRuPhone,
        locale: const Locale('ru'),
        beaconState: beaconViewHarnessAuthorState(),
        threadsState: beaconViewHarnessThreadsState(),
        viewTab: kBeaconViewTabThreads,
        host: room.host,
        roomRepo: room.repo,
      );
      await _pumpUntilFound(tester, find.byType(RoomMessageTile));
      await _settleBriefly(tester);

      final geometry = _RequestGeometry(tester)
        ..expectTabsPinned('Discussion before the drag');
      final tabsTopBefore = geometry.tabsTop;
      final composerBottomBefore = tester
          .getBottomLeft(find.byType(BeaconRoomComposer))
          .dy;
      final chatList = find.descendant(
        of: find.byType(BasicChatBody),
        matching: find.byType(Scrollable),
      );
      ScrollPosition chatPosition() =>
          tester.state<ScrollableState>(chatList.first).position;
      expect(chatPosition().maxScrollExtent, greaterThan(200));
      final before = chatPosition().pixels;

      await tester.drag(
        find.byType(BasicChatBody),
        const Offset(0, 200 + kDragSlopDefault),
      );
      await _settleBriefly(tester);

      expect(
        chatPosition().pixels,
        isNot(closeTo(before, 0.5)),
        reason: 'The chat list scrolls with its own controller',
      );
      expect(geometry.tabsTop, closeTo(tabsTopBefore, 0.5));
      geometry
        ..expectTabsPinned('Discussion after the drag')
        ..expectComposerAtChatBottom();
      expect(
        tester.getBottomLeft(find.byType(BeaconRoomComposer)).dy,
        closeTo(composerBottomBefore, 0.5),
        reason: 'The composer does not move with the chat list',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _RequestGeometry {
  _RequestGeometry(this.tester);

  final WidgetTester tester;

  Finder get bar => find.descendant(
    of: find.byType(BeaconViewScreen),
    matching: find.byType(TenturaTopBar),
  );

  Finder get tabs => find.byType(BeaconSurfaceTabs);

  double get barBottom => tester.getBottomLeft(bar).dy;
  double get tabsTop => tester.getTopLeft(tabs).dy;
  double get tabsBottom => tester.getBottomLeft(tabs).dy;

  /// Bottom edge of the Request screen's Scaffold body (no bottom bar).
  double get bodyBottom => tester
      .getBottomLeft(
        find
            .descendant(
              of: find.byType(BeaconViewScreen),
              matching: find.byType(Scaffold),
            )
            .first,
      )
      .dy;

  void expectTabsPinned(String moment) {
    expect(bar, findsOneWidget, reason: moment);
    expect(tabs, findsOneWidget, reason: moment);
    expect(
      tabsTop,
      closeTo(barBottom, 0.5),
      reason: '$moment: the tabs touch the toolbar',
    );
    expect(tester.getSize(tabs).height, closeTo(48, 0.5), reason: moment);
  }

  /// The composer is the last row of the chat and its bottom edge sits on
  /// the Scaffold body's bottom edge.
  void expectComposerAtChatBottom() {
    // The chat column's last row is the composer bar (SnackBarClearance
    // around the composer row); the composer field itself sits inside it.
    final composerBarFinder = find.descendant(
      of: find.byType(BasicChatBody),
      matching: find.ancestor(
        of: find.byType(BeaconRoomComposer),
        matching: find.byType(SnackBarClearance),
      ),
    );
    expect(composerBarFinder, findsOneWidget);
    final composerBar = tester.getRect(composerBarFinder);
    final composer = tester.getRect(find.byType(BeaconRoomComposer));
    final chat = tester.getRect(find.byType(ThreadDetail));
    expect(
      composerBar.bottom,
      closeTo(bodyBottom, 0.5),
      reason: 'The composer bar is pinned to the bottom of the screen body',
    );
    expect(
      composer.bottom,
      allOf(lessThanOrEqualTo(bodyBottom), greaterThan(bodyBottom - 40)),
      reason: 'The composer field sits at the bottom, only its gutter below',
    );
    expect(
      composer.top,
      greaterThanOrEqualTo(composerBar.top),
      reason: 'The composer field is inside the bottom bar',
    );
    expect(
      chat.bottom,
      closeTo(bodyBottom, 0.5),
      reason: 'The chat reaches the bottom of the screen body',
    );
  }
}

/// The full header lives in exactly one scroll view: Overview's own
/// CustomScrollView, with no outer NestedScrollView around it.
void _expectHeaderInOverviewScrollOnly() {
  expect(requestDetailHeader, findsOneWidget);
  final scrollsAroundHeader = find.ancestor(
    of: requestDetailHeader,
    matching: find.byType(CustomScrollView),
  );
  expect(
    scrollsAroundHeader,
    findsOneWidget,
    reason: 'Exactly one scroll view carries the full header',
  );
  expect(
    find.descendant(
      of: find.byType(BeaconNowSurface),
      matching: scrollsAroundHeader,
    ),
    findsOneWidget,
    reason: "The header scrolls in Overview's own CustomScrollView",
  );
  expect(
    find.ancestor(
      of: requestDetailHeader,
      matching: find.byType(NestedScrollView),
    ),
    findsNothing,
    reason: 'No outer scroll moves the header with the tabs',
  );
}

void _expectNoNestedScrollAround(Finder body) => expect(
  find.ancestor(of: body, matching: find.byType(NestedScrollView)),
  findsNothing,
  reason: 'No parent vertical scroll wraps a non-Overview tab body',
);

Future<void> _pumpUntilFound(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 60; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsWidgets, reason: 'waited 3s for $finder');
}

/// Chat bodies may own repeating indicators; settle with a bounded pump.
Future<void> _settleBriefly(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class SeededRequestRoom {
  SeededRequestRoom(this.host, this.repo);

  final ThreadHostCubit host;
  final FakeBeaconThreadsRepository repo;
}

Future<SeededRequestRoom> seedRequestRoom(
  WidgetTester tester, {
  required int messageCount,
  FakeBeaconThreadsRepository? repository,
}) async {
  final repo =
      repository ??
      FakeBeaconThreadsRepository(userId: kBeaconViewHarnessAuthorId);
  const author = Profile(id: kBeaconViewHarnessAuthorId, displayName: 'Author');
  repo.messages = [
    for (var index = 0; index < messageCount; index++)
      RoomMessage(
        id: 'm-$index',
        beaconId: kBeaconViewHarnessBeaconId,
        authorId: kBeaconViewHarnessAuthorId,
        body: 'Сообщение номер $index о перевозке стеллажей',
        createdAt: kBeaconViewHarnessNow.add(Duration(minutes: index)),
        author: author,
      ),
  ];
  registerRoomCubitProfileCubit(repo.userId);
  final cubits = <RoomCubit>[];
  addTearDown(() async {
    // The room lease already closed the rooms of a Chat that was left.
    for (final cubit in cubits) {
      if (!cubit.isClosed) await cubit.close();
    }
  });
  RoomCubit roomFor({
    required String beaconId,
    String? threadItemId,
    DateTime? initialUnreadAnchorAt,
    RoomCapabilities? capabilities,
  }) {
    final cubit = RoomCubit(
      beaconId: beaconId,
      threadItemId: threadItemId,
      initialUnreadAnchorAt: initialUnreadAnchorAt,
      beaconRoomCase: roomCubitMakeCase(repo),
      coordinationItemRoomSync: CoordinationItemRoomSync(),
      presenceRepository: roomCubitFakePresenceRepository(),
      effects: FakeUiEffectPort(),
    );
    cubits.add(cubit);
    unawaited(cubit.load());
    return cubit;
  }

  final host = ThreadHostCubit(
    beaconId: kBeaconViewHarnessBeaconId,
    roomCubitFactory: roomFor,
  );
  return SeededRequestRoom(host, repo);
}

Future<SeededRequestRoom> openPhotoDiscussion(
  WidgetTester tester, {
  Locale locale = const Locale('ru'),
  TextScaler textScaler = TextScaler.noScaling,
  Size? liveBrowserSize,
}) async {
  if (liveBrowserSize == null) {
    await useComposerPhone(tester);
    addTearDown(tester.view.resetViewInsets);
  }
  final room = await seedRequestRoom(tester, messageCount: 20);
  final author = beaconViewHarnessAuthorState();
  await pumpBeaconViewHarness(
    tester,
    size: liveBrowserSize ?? kPhoneSurface,
    textScaler: textScaler,
    locale: locale,
    useViewInsets: true,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        title: kRequestLongRuTitle,
        images: const [kRequestPhoto],
      ),
    ),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: kBeaconViewTabThreads,
    host: room.host,
    roomRepo: room.repo,
  );
  if (liveBrowserSize != null) {
    // The test harness normally fixes the render surface. Let the browser
    // deliver the actual size and IME changes on a connected device.
    await tester.binding.setSurfaceSize(null);
  }
  await _pumpUntilFound(tester, find.byType(RoomMessageTile));
  await pumpSendFrames(tester);
  expect(inputField(tester).enabled, isTrue);
  return room;
}

/// These transitions simulate Flutter view metrics even on headless Chrome.
/// They exercise browser focus and scrolling, not a device's native IME.
Future<void> simulateKeyboard(WidgetTester tester, double bottom) async {
  tester.view.viewInsets = FakeViewPadding(bottom: bottom);
  await pumpSendFrames(tester);
}

void expectScrollingDraft(WidgetTester tester) {
  final editor = find.descendant(
    of: roomInput,
    matching: find.byType(EditableText),
  );
  final scroll = find.descendant(of: editor, matching: find.byType(Scrollable));
  final position = tester.state<ScrollableState>(scroll).position;
  expect(position.maxScrollExtent, greaterThan(0));
  expect(position.pixels, greaterThan(0));
  final render = tester.state<EditableTextState>(editor).renderEditable;
  final draft = inputField(tester).controller!;
  expect(draft.selection.extentOffset, draft.text.length);
  final caret = render
      .getLocalRectForCaret(draft.selection.extent)
      .shift(render.localToGlobal(Offset.zero));
  final field = tester.getRect(roomInput);
  expect(
    field.expandToInclude(caret),
    field,
    reason: 'The last line caret is in view',
  );
  expect(tester.getSize(roomViewport).height, greaterThan(0));
  final tabs = tester.getRect(find.byType(BeaconSurfaceTabs));
  expect(tabs.top, greaterThanOrEqualTo(0));
  expect(tabs.bottom, lessThanOrEqualTo(tester.getTopLeft(roomViewport).dy));
}

void expectLatestMessageAboveComposer(
  WidgetTester tester,
  SeededRequestRoom room,
) {
  final last = find.byWidgetPredicate(
    (w) => w is RoomMessageTile && w.message.id == room.repo.messages.last.id,
  );
  expect(last, findsOneWidget);
  final viewport = tester.getRect(roomViewport);
  expect(viewport.bottom, lessThanOrEqualTo(tester.getTopLeft(roomBar).dy));
  expect(
    viewport.expandToInclude(tester.getRect(last)),
    viewport,
    reason: 'The latest message must fit entirely inside the visible list',
  );
}

void requestComposerPhoneScenario() {
  group('Phone Discussion composer', () {
    setUpAll(loadBundledBodyFont);
    for (final locale in const [Locale('ru'), Locale('en')]) {
      testWidgets(
        '${locale.languageCode} photo Request keeps 70% of the phone for messages',
        (tester) async {
          await openPhotoDiscussion(tester, locale: locale);
          expectPhoneMessageSpace(tester);
          expectCompactBar(tester);
          expectRequestHint(tester, locale);
        },
      );
    }

    testWidgets(
      'tabs stay pinned and the latest message and draft survive simulated keyboard changes',
      (tester) async {
        final room = await openPhotoDiscussion(tester);
        final tabs = _RequestGeometry(tester);
        final initialY = tabs.tabsTop;
        final position = tester.state<ScrollableState>(roomViewport).position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        await pumpSendFrames(tester);
        await tester.tap(roomInput);
        await pumpSendFrames(tester);
        expect(inputField(tester).focusNode!.hasFocus, isTrue);
        expect(tabs.tabsTop, closeTo(initialY, 0.5));
        const draft = 'Как\nдела?';
        await tester.enterText(roomInput, draft);
        await pumpSendFrames(tester);
        expect(tester.getSize(roomInput).height, greaterThan(48));
        for (final inset in [0.0, 300.0, 0.0]) {
          await simulateKeyboard(tester, inset);
          expect(tabs.tabsTop, closeTo(initialY, 0.5));
          expect(
            tester.getBottomLeft(roomBar).dy,
            closeTo(kPhoneSurface.height - inset, 0.5),
          );
          expectLatestMessageAboveComposer(tester, room);
          expect(inputField(tester).controller!.text, draft);
          expect(inputField(tester).focusNode!.hasFocus, isTrue);
        }
        await tester.enterText(roomInput, '');
        await pumpSendFrames(tester);
        expectCompactBar(tester);
      },
    );

    testWidgets(
      'a long draft scrolls inside the input, then emoji and Send restore a compact bar',
      (tester) async {
        final room = await openPhotoDiscussion(tester);
        await tester.tap(roomInput);
        await pumpSendFrames(tester);
        expect(inputField(tester).focusNode!.hasFocus, isTrue);
        await tester.enterText(roomInput, 'А\nБ');
        await pumpSendFrames(tester);
        expect(tester.getSize(roomInput).height, greaterThan(48));
        final draft = List.generate(30, (i) => 'Строка $i').join('\n');
        await tester.enterText(roomInput, draft);
        await pumpSendFrames(tester);
        expectScrollingDraft(tester);
        await simulateKeyboard(tester, 300);
        expectScrollingDraft(tester);
        await simulateKeyboard(tester, 0);
        await openAttachmentMenu(tester);
        await pickSmileAndSend(tester, draft);
        expect(room.repo.createMessageCalls, 1);
        expectCompactBar(tester);
      },
    );
  });
}

final _tabs = find.byType(BeaconSurfaceTabs);
final _strip = find.descendant(
  of: _tabs,
  matching: find.byType(TenturaUnderlineTabs),
);

void expectWholeMessage(WidgetTester tester, String id) {
  final tile = reading.messageTile(id);
  expect(tile, findsOneWidget);
  final viewport = tester.getRect(roomViewport);
  expect(viewport.bottom, lessThanOrEqualTo(tester.getTopLeft(roomBar).dy));
  expect(
    viewport.expandToInclude(tester.getRect(tile)),
    viewport,
    reason: 'Message $id must fit entirely inside the visible message list',
  );
}

void _expectChat(WidgetTester tester, Size size) {
  final strip = tester.widget<TenturaUnderlineTabs>(_strip);
  expect(strip.tabIds![strip.selectedIndex], TestIds.beaconTabRoom);
  final screen = Offset.zero & size;
  for (final finder in [_tabs, roomBar, roomInput]) {
    final rect = tester.getRect(finder);
    expect(rect.isEmpty, isFalse);
    expect(screen.expandToInclude(rect), screen);
  }
  expect(roomInput.hitTestable(), findsOneWidget);
}

void _measureFirstOpen(WidgetTester tester, Size size, Locale locale) {
  final context = tester.element(roomInput);
  expect(Localizations.localeOf(context), locale);
  expect(MediaQuery.sizeOf(context), size);
  expect(MediaQuery.viewInsetsOf(context).bottom, 0);
  expect(MediaQuery.paddingOf(context), EdgeInsets.zero);
  expect(inputField(tester).controller!.text, isEmpty);
  for (final type in [
    ClosedRequestBanner,
    BeaconMyInviteBanner,
    RequestAccessReasonBanner,
    MaterialBanner,
  ]) {
    expect(find.byType(type), findsNothing);
  }
  final viewport = tester.getRect(roomViewport);
  final tabs = tester.getRect(_tabs);
  final bar = tester.getRect(roomBar);
  debugPrint(
    'Request $locale $size viewport=$viewport tabs=$tabs top=${tabs.top} composer=$bar fraction=${viewport.height / size.height}',
  );
  expect(viewport.top, greaterThanOrEqualTo(tabs.bottom));
  expect(viewport.bottom, lessThanOrEqualTo(bar.top));
  if (size == kPhoneSurface) {
    expect(
      viewport.height,
      greaterThanOrEqualTo(.70 * size.height),
      reason:
          'The visible message list alone occupies 70% of the app on first open',
    );
  }
}

Future<void> _touchHistory(
  WidgetTester tester,
  String oldest,
  String newest,
) async {
  final top = tester.getTopLeft(_tabs).dy;
  for (final target in [oldest, newest]) {
    final direction = target == oldest ? 1.0 : -1.0;
    for (var n = 0; n < 32; n++) {
      final position = tester.state<ScrollableState>(roomViewport).position;
      if ((target == oldest ? position.extentBefore : position.extentAfter) <
          .5) {
        break;
      }
      await tester.drag(
        roomViewport,
        Offset(0, direction * tester.getSize(roomViewport).height * .8),
      );
      await _settleBriefly(tester);
      expect(tester.getTopLeft(_tabs).dy, closeTo(top, .5));
    }
    expectWholeMessage(tester, target);
    final y = tester.getTopLeft(_tabs).dy;
    debugPrint('Request reached $target tabs.top=$y initial=$top');
    expect(y, closeTo(top, .5));
  }
}

void _expectAccessibleControls(WidgetTester tester) {
  final strip = tester.widget<TenturaUnderlineTabs>(_strip);
  final ids = strip.tabIds!;
  expect(
    ids,
    containsAll([
      TestIds.beaconTabNow,
      TestIds.beaconTabRoom,
      TestIds.beaconTabPeople,
    ]),
  );
  for (final control in [
    for (final id in ids) find.byKey(ValueKey(id)),
    roomInput,
    roomSend,
  ]) {
    expect(control.hitTestable(), findsOneWidget, reason: '$control');
    final size = tester.getSize(control);
    expect(
      size.shortestSide,
      greaterThanOrEqualTo(kMinInteractiveDimension),
      reason: '$control: $size',
    );
    expect(
      tester.getSemantics(control).label.trim(),
      isNotEmpty,
      reason: '$control',
    );
  }
}

void requestPhoneSpaceScenario(Size size) {
  group('Request first open at $size', () {
    tearDown(unregisterBeaconViewHarnessGetIt);
    for (final locale in [const Locale('ru'), const Locale('en')]) {
      testWidgets(
        '$locale photo Discussion gives messages the available height and pins navigation during touch scroll',
        (tester) async {
          if (size == kPhoneSurface) await usePhoneSurface(tester);
          await withPhotoDiscussion(tester, size, locale, (wire) async {
            _measureFirstOpen(tester, size, locale);
            _expectChat(tester, size);
            expect(reading.toolbarTitle(challengeTitle), findsOneWidget);
            expectWholeMessage(tester, wire.newest);
            expect(
              find.textContaining('Идея проекта 24', findRichText: true),
              findsWidgets,
            );
            await _touchHistory(tester, wire.oldest, wire.newest);
          });
        },
      );
    }
    testWidgets('Discussion controls have labelled 48 px touch targets', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await withPhotoDiscussion(tester, size, const Locale('ru'), (
          wire,
        ) async {
          _expectAccessibleControls(tester);
        });
      } finally {
        semantics.dispose();
      }
    });
    testWidgets(
      'both the Overview tab and the photo Request title open its content',
      (tester) async {
        await withPhotoDiscussion(tester, size, const Locale('ru'), (
          wire,
        ) async {
          for (final target in [
            reading.overviewTab,
            reading.toolbarTitle(challengeTitle),
          ]) {
            expect(reading.discussion, findsOneWidget);
            await tester.tap(target);
            await reading.settleReading(tester);
            reading.expectOverviewStart(tester);
            await tester.tap(reading.discussionTab);
            await reading.settleReading(tester);
          }
        });
      },
    );
  });
}

// Overview also reads a personal result when the helper returns after close.
class _FinalizedWithoutPersonalResult extends FakeBeaconViewClosureRepository {
  @override
  Future<ClosureResult?> fetchResultForViewer(String beaconId) async => null;

  @override
  Future<ClosureState> fetchState(String beaconId) async => ClosureState(
    epoch: 1,
    status: 1,
    role: ClosureRole.voter,
    members: const [],
    closesAt: kBeaconViewHarnessNow,
  );
}

void requestPhoneContentScenario() {
  group('Russian Request on a 375×667 phone', () {
    setUpAll(loadBundledBodyFont);
    tearDown(unregisterBeaconViewHarnessGetIt);
    const ru = Locale('ru');
    for (final photos in [0, 1, 3]) {
      for (final count in [0, 1, 24]) {
        for (final plan in [false, if (photos == 1 && count == 24) true]) {
          testWidgets(
            '$photos photos and $count messages, Plan=$plan: pinned tabs, visible composer and Discussion content',
            (tester) async {
              await usePhoneSurface(tester);
              final room = await seedRequestRoom(tester, messageCount: count);
              final author = beaconViewHarnessAuthorState();
              await pumpBeaconViewHarness(
                tester,
                size: kPhoneSurface,
                locale: ru,
                beaconState: author.copyWith(
                  beacon: author.beacon.copyWith(
                    title: challengeTitle,
                    images: [
                      for (var i = 0; i < photos; i++)
                        kRequestPhoto.copyWith(id: 'Irequestphoto$i'),
                    ],
                  ),
                ),
                threadsState: beaconViewHarnessThreadsState(),
                plan: plan ? kBeaconViewHarnessOneStepPlan : null,
                viewTab: kBeaconViewTabThreads,
                host: room.host,
                roomRepo: room.repo,
              );
              await _settleBriefly(tester);
              expect(
                find.byKey(TestIds.key(TestIds.beaconTabPlan)),
                plan ? findsOneWidget : findsNothing,
              );
              _expectChat(tester, kPhoneSurface);
              final top = tester.getTopLeft(_tabs).dy;
              if (count == 0) {
                final empty = find.byKey(const Key('beaconRoomEmptyState'));
                expect(empty, findsOneWidget);
                expect(
                  tester.getCenter(empty).dy,
                  inInclusiveRange(
                    tester.getBottomLeft(_tabs).dy,
                    tester.getTopLeft(roomBar).dy,
                  ),
                );
              } else {
                expectLatestMessageAboveComposer(tester, room);
              }
              if (count > 1) {
                _measureFirstOpen(tester, kPhoneSurface, ru);
                await _touchHistory(
                  tester,
                  room.repo.messages.first.id,
                  room.repo.messages.last.id,
                );
              } else {
                await tester.drag(reading.discussion, const Offset(0, 120));
                await _settleBriefly(tester);
              }
              expect(tester.getTopLeft(_tabs).dy, closeTo(top, .5));
              expect(tester.takeException(), isNull);
            },
          );
        }
      }
    }
    testWidgets(
      'double text size keeps every tab label, the composer and the latest message fully visible',
      (tester) async {
        await usePhoneSurface(tester);
        final room = await openPhotoDiscussion(
          tester,
          textScaler: const TextScaler.linear(2),
        );
        _expectChat(tester, kPhoneSurface);
        expectLatestMessageAboveComposer(tester, room);
        final tabs = tester.getRect(_tabs);
        for (final label in tester.widget<TenturaUnderlineTabs>(_strip).tabs) {
          final text = find.descendant(of: _tabs, matching: find.text(label));
          expect(text, findsOneWidget);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          expect(paragraph.didExceedMaxLines, isFalse, reason: label);
          expect(
            tabs.expandToInclude(tester.getRect(text)),
            tabs,
            reason: label,
          );
        }
        await _touchHistory(
          tester,
          room.repo.messages.first.id,
          room.repo.messages.last.id,
        );
        _expectChat(tester, kPhoneSurface);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'sending my own message clears the draft and keeps the reply above the composer',
      (tester) async {
        await usePhoneSurface(tester);
        await withPhotoDiscussion(tester, kPhoneSurface, ru, (wire) async {
          final top = tester.getTopLeft(_tabs).dy;
          const body = 'Готовлю презентацию';
          await tester.enterText(roomInput, body);
          await pumpSendFrames(tester);
          await tester.tap(roomSend);
          await _settleBriefly(tester);
          expect(
            wire.requestsFor('RoomMessageCreate').single.variables['body'],
            body,
          );
          expect(reading.draftText(tester), isEmpty);
          expect(find.textContaining(body, findRichText: true), findsOneWidget);
          expectWholeMessage(tester, wire.newest);
          expect(tester.getTopLeft(_tabs).dy, closeTo(top, .5));
        });
      },
    );
    for (final status in [
      BeaconStatus.open,
      BeaconStatus.enoughHelp,
      BeaconStatus.closed,
    ]) {
      final slow = status == BeaconStatus.enoughHelp;
      testWidgets(
        'admitted helper opens ${status.name} Discussion ${slow ? 'after a delayed first read' : 'immediately'} and retains access across tabs',
        (tester) async {
          await usePhoneSurface(tester);
          if (status == BeaconStatus.closed) {
            GetIt.I.registerSingleton<ClosureCase>(
              ClosureCase(_FinalizedWithoutPersonalResult()),
            );
            addTearDown(() => GetIt.I.unregister<ClosureCase>());
          }
          const helper = Profile(id: 'Uhelper000001', displayName: 'Мария');
          final base = beaconViewHarnessAuthorState();
          final state = base.copyWith(
            beacon: base.beacon.copyWith(
              title: challengeTitle,
              images: const [kRequestPhoto],
              status: status,
              accessLevel: BeaconAccessLevel.member,
            ),
            myProfile: helper,
            isHelpOffered: true,
            offersRead: BeaconContextSlice.loaded,
            helpOffers: [
              TimelineHelpOffer(
                user: helper,
                message: 'Помогу',
                createdAt: kBeaconViewHarnessNow,
                updatedAt: kBeaconViewHarnessNow,
                coordinationResponse: CoordinationResponseType.useful,
                admissionAction: HelpOfferAdmissionAction.accept,
                roomAccess: RoomAccessBits.admitted,
              ),
            ],
            roomParticipants: [
              ...base.roomParticipants,
              BeaconParticipant(
                id: 'p-helper',
                beaconId: kBeaconViewHarnessBeaconId,
                userId: helper.id,
                role: BeaconParticipantRoleBits.helper,
                status: BeaconParticipantStatusBits.committed,
                roomAccess: RoomAccessBits.admitted,
                createdAt: kBeaconViewHarnessNow,
                updatedAt: kBeaconViewHarnessNow,
              ),
            ],
          );
          final gate = slow ? Completer<void>() : null;
          final repo = FakeBeaconThreadsRepository(userId: helper.id)
            ..participants = state.roomParticipants
            ..fetchMessagesCompleter = gate;
          final room = await seedRequestRoom(
            tester,
            messageCount: 24,
            repository: repo,
          );
          try {
            await pumpBeaconViewHarness(
              tester,
              size: kPhoneSurface,
              locale: ru,
              beaconState: state,
              threadsState: beaconViewHarnessThreadsState(
                authorId: helper.id,
                threads: [
                  RequestThread(
                    threadId: RequestThread.generalId,
                    kind: RequestThreadKind.general,
                    lastSeenAt: repo.messages.last.createdAt,
                  ),
                ],
              ),
              viewTab: kBeaconViewTabThreads,
              host: room.host,
              roomRepo: repo,
            );
            if (slow) {
              await tester.pump(const Duration(milliseconds: 250));
              expect(firstLoadGateOverlayCount(), 1);
              expect(roomInput, findsNothing);
              expect(reading.messageTile(repo.messages.last.id), findsNothing);
            }
          } finally {
            gate?.complete();
          }
          await _settleBriefly(tester);
          final top = tester.getTopLeft(_tabs).dy;
          void expectAccess() {
            expectLatestMessageAboveComposer(tester, room);
            if (status == BeaconStatus.closed) {
              expect(inputField(tester).enabled, isFalse);
              expect(
                find.text(lookupL10n(ru).beaconRoomMessageReadOnlyHint),
                findsOneWidget,
              );
            } else {
              _expectChat(tester, kPhoneSurface);
              expect(inputField(tester).enabled, isTrue);
            }
          }

          expectAccess();
          if (status != BeaconStatus.closed) {
            _measureFirstOpen(tester, kPhoneSurface, ru);
          }
          await tester.tap(reading.overviewTab, kind: PointerDeviceKind.mouse);
          await _settleBriefly(tester);
          expect(reading.overview, findsOneWidget);
          expect(tester.getTopLeft(_tabs).dy, closeTo(top, .5));
          await tester.tap(
            reading.discussionTab,
            kind: PointerDeviceKind.mouse,
          );
          await _settleBriefly(tester);
          expectAccess();
          expect(tester.getTopLeft(_tabs).dy, closeTo(top, .5));
        },
      );
    }
    for (final invited in [false, true]) {
      testWidgets(
        invited
            ? 'a pending invite offers a decision but no access to Discussion'
            : 'an observer following a Discussion link only has the public showcase',
        (tester) async {
          await usePhoneSurface(tester);
          final author = beaconViewHarnessAuthorState();
          const note = 'Нужна помощь с презентацией';
          final viewer = invited ? 'invitee' : 'outsider';
          await pumpBeaconViewHarness(
            tester,
            size: kPhoneSurface,
            locale: ru,
            afterGetItRegistered: invited
                ? () async {
                    final invites = FakeAuthorInvitePort()
                      ..pending = [
                        PendingAuthorInvite(
                          id: 'Iinvite',
                          beaconId: kBeaconViewHarnessBeaconId,
                          beaconTitle: challengeTitle,
                          inviterId: author.myProfile.id,
                          createdAt: kBeaconViewHarnessNow,
                          note: note,
                        ),
                      ];
                    await GetIt.I.unregister<AuthorInviteCase>();
                    await GetIt.I.unregister<AttentionActorProfilesCase>();
                    GetIt.I
                      ..registerSingleton<AuthorInviteCase>(
                        buildAuthorInviteCase(invites),
                      )
                      ..registerSingleton<AttentionActorProfilesCase>(
                        buildActorProfiles([author.myProfile]),
                      );
                  }
                : null,
            beaconState: author.copyWith(
              beacon: author.beacon.copyWith(
                title: challengeTitle,
                accessLevel: BeaconAccessLevel.observer,
              ),
              myProfile: Profile(id: viewer, displayName: viewer),
              roomParticipants: const [],
            ),
            threadsState: beaconViewHarnessThreadsState(authorId: viewer),
            viewTab: kBeaconViewTabThreads,
          );
          await _settleBriefly(tester);
          expect(find.byType(BeaconShowcaseSurface), findsOneWidget);
          expect(find.text(challengeTitle), findsWidgets);
          expect(_tabs, findsNothing);
          expect(reading.discussion, findsNothing);
          expect(roomInput, findsNothing);
          expect(roomSend, findsNothing);
          for (final decision in [
            find.text(note),
            find.byKey(BeaconMyInviteBanner.acceptKey),
            find.byKey(BeaconMyInviteBanner.declineKey),
          ]) {
            expect(decision, invited ? findsOneWidget : findsNothing);
          }
        },
      );
    }
  });
}
