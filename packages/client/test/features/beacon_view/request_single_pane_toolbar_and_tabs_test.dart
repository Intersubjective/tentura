import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_plan/ui/widget/beacon_plan_surface.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/popup_menu_geometry.dart';

import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'request_phone_fixtures.dart';

const _kAuthorPhoto = ImageEntity(
  id: 'Iauthorphoto01',
  authorId: kBeaconViewHarnessAuthorId,
  width: 400,
  height: 400,
);

BeaconViewState _request({required bool authorHasPhoto}) {
  final base = beaconViewHarnessAuthorState();
  final author = Profile(
    id: kBeaconViewHarnessAuthorId,
    displayName: 'Author',
    image: authorHasPhoto ? _kAuthorPhoto : null,
  );
  return base.copyWith(
    beacon: base.beacon.copyWith(title: kRequestLongRuTitle, author: author),
    myProfile: author,
  );
}

Future<void> _pumpPhone(
  WidgetTester tester, {
  bool authorHasPhoto = false,
  String? viewTab,
}) async {
  await pumpBeaconViewHarness(
    tester,
    size: kRequestRuPhone,
    locale: const Locale('ru'),
    beaconState: _request(authorHasPhoto: authorHasPhoto),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: viewTab,
    plan: kBeaconViewHarnessOneStepPlan,
  );
  await _pumpFor(tester);
}

Future<void> _pumpFor(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder get _bar => find.descendant(
  of: find.byType(BeaconViewScreen),
  matching: find.byType(TenturaTopBar),
);

Finder get _barTitle => inside(_bar, find.text(kRequestLongRuTitle));

Finder get _barAvatar => inside(
  _bar,
  find.byWidgetPredicate(
    (widget) =>
        widget is TenturaAvatar &&
        widget.profile.id == kBeaconViewHarnessAuthorId,
  ),
);

Finder get _barBack => inside(_bar, find.byIcon(Icons.arrow_back));

Finder get _barOverflow =>
    inside(_bar, find.byKey(TestIds.key(TestIds.beaconOverflowMenu)));

Future<void> _selectTab(WidgetTester tester, String tab) async {
  await tester.tap(find.byKey(TestIds.key(tab)));
  await _pumpFor(tester);
}

void _expectTabsUnderToolbar(WidgetTester tester, String moment) {
  final tabs = find.byType(BeaconSurfaceTabs);
  expect(tabs, findsOneWidget, reason: moment);
  expect(
    tester.getTopLeft(tabs).dy,
    closeTo(tester.getBottomLeft(_bar).dy, 0.5),
    reason: '$moment: the tabs touch the fixed toolbar',
  );
  expect(tester.getSize(tabs).height, closeTo(48, 0.5), reason: moment);
}

void _expectHeaderOnlyInOverview(WidgetTester tester) {
  expect(requestDetailHeader, findsOneWidget);
  final pill = inside(requestDetailHeader, find.byType(TenturaStatusPill));
  expect(
    pill,
    findsOneWidget,
    reason: 'The Overview header still shows the lifecycle status',
  );
  final lookingForHelpers = lookupL10n(
    const Locale('ru'),
  ).beaconPhaseLookingForHelpers;
  expect(inside(pill, find.text(lookingForHelpers)), findsOneWidget);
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

void _expectBodyWithoutHeader(Finder body, String tab) {
  expect(body, findsOneWidget, reason: tab);
  expect(requestDetailHeader, findsNothing, reason: tab);
  expect(
    find.ancestor(of: body, matching: find.byType(NestedScrollView)),
    findsNothing,
    reason: '$tab has no parent vertical scroll around its body',
  );
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets(
    'mobile Request toolbar shows Back, the title on one ellipsized line and '
    'the overflow menu',
    (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpPhone(tester, viewTab: 'threads');

      expect(_bar, findsOneWidget);
      expect(tester.widget<TenturaTopBar>(_bar).toolbarHeight, 56);
      expect(
        tester.getSize(inside(_bar, find.byType(NavigationToolbar))).height,
        closeTo(56, 0.5),
        reason: 'The laid-out toolbar row is the compact 56px bar',
      );
      expect(
        tester.getSize(_bar).height,
        lessThanOrEqualTo(56 + LinearPiActive.height + 0.5),
        reason: 'Only the existing loading strip slot sits under the row',
      );
      expect(_barBack, findsOneWidget);
      expect(_barTitle, findsOneWidget);
      expect(_barOverflow, findsOneWidget);

      final title = tester.widget<Text>(_barTitle);
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(
        tester.getSemantics(_barTitle).label,
        contains(kRequestLongRuTitle),
        reason: 'Screen readers hear the full title even when it is cut',
      );
      final back = tester.getRect(_barBack);
      final titleRect = tester.getRect(_barTitle);
      final overflow = tester.getRect(_barOverflow);
      expect(back.right, lessThanOrEqualTo(titleRect.left));
      expect(titleRect.right, lessThanOrEqualTo(overflow.left + 0.5));
      expect(
        titleRect.bottom,
        lessThanOrEqualTo(tester.getBottomLeft(_bar).dy),
      );
      expect(tester.takeException(), isNull);
      semantics.dispose();
    },
  );

  testWidgets(
    'mobile Request toolbar Back on Overview leaves the Request',
    (tester) async {
      await _pumpPhone(tester, viewTab: 'now');
      expect(_barTitle, findsOneWidget);

      await tester.tap(_barBack);
      await _pumpFor(tester);

      final navigator = GetIt.I<AppNavigator>() as FakeAppNavigator;
      expect(navigator.named('leaveRequestDetail'), isNotEmpty);
    },
  );

  testWidgets(
    'mobile Request toolbar overflow opens the Request actions menu',
    (tester) async {
      await _pumpPhone(tester, viewTab: 'threads');
      expect(_barTitle, findsOneWidget);

      await tester.tap(_barOverflow);
      await _pumpFor(tester);

      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowActivity)),
        findsNothing,
        reason: 'Request Log was removed from the toolbar overflow menu',
      );
      final labels = openOverflowMenuLabels(tester);
      expect(labels, isNot(contains('Журнал')));
      expect(labels, isNot(contains('Log')));
    },
  );

  testWidgets(
    'mobile Request toolbar shows the author photo between Back and the title',
    (tester) async {
      await _pumpPhone(tester, authorHasPhoto: true, viewTab: 'threads');

      expect(_barAvatar, findsOneWidget);
      final avatar = tester.getRect(_barAvatar);
      expect(tester.getRect(_barBack).right, lessThanOrEqualTo(avatar.left));
      expect(avatar.right, lessThanOrEqualTo(tester.getRect(_barTitle).left));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mobile Request toolbar shows no avatar when the author has no photo',
    (tester) async {
      await _pumpPhone(tester, viewTab: 'threads');

      expect(_barTitle, findsOneWidget);
      expect(_barAvatar, findsNothing);
    },
  );

  testWidgets(
    'mobile Discussion opens with pinned tabs and no Request header',
    (tester) async {
      await _pumpPhone(tester, viewTab: 'threads');

      _expectTabsUnderToolbar(tester, 'Discussion');
      _expectBodyWithoutHeader(find.byType(ThreadDetail), 'Discussion');
    },
  );

  testWidgets(
    'mobile tab changes keep the header inside Overview only',
    (tester) async {
      await _pumpPhone(tester, viewTab: 'now');

      _expectTabsUnderToolbar(tester, 'Overview');
      _expectHeaderOnlyInOverview(tester);

      await tapBeaconChatTabAndWaitForRoom(tester);
      await _pumpFor(tester);
      _expectTabsUnderToolbar(tester, 'Discussion');
      _expectBodyWithoutHeader(find.byType(ThreadDetail), 'Discussion');

      await _selectTab(tester, TestIds.beaconTabPlan);
      _expectTabsUnderToolbar(tester, 'Plan');
      _expectBodyWithoutHeader(find.byType(BeaconPlanSurface), 'Plan');

      await _selectTab(tester, TestIds.beaconTabPeople);
      _expectTabsUnderToolbar(tester, 'People');
      _expectBodyWithoutHeader(find.byType(BeaconPeopleSurface), 'People');

      await _selectTab(tester, TestIds.beaconTabNow);
      _expectTabsUnderToolbar(tester, 'Overview again');
      _expectHeaderOnlyInOverview(tester);
      expect(_barTitle, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'split Request keeps the full header in the detail pane beside Discussion '
    'and an untitled toolbar',
    (tester) async {
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessExpanded,
        locale: const Locale('ru'),
        beaconState: _request(authorHasPhoto: true),
        threadsState: beaconViewHarnessThreadsState(),
        plan: kBeaconViewHarnessOneStepPlan,
      );
      await _pumpFor(tester);

      expect(
        _bar,
        findsOneWidget,
        reason: 'The split screen still has its toolbar to inspect',
      );
      expect(requestDetailHeader, findsOneWidget);
      expect(
        inside(requestDetailHeader, find.text(kRequestLongRuTitle)),
        findsOneWidget,
      );
      expect(inside(_bar, requestDetailHeader), findsNothing);
      final room = find.byType(BeaconRoomSurface);
      final detailPane = find.byType(PaneScaffoldMessenger);
      expect(
        inside(room, find.byType(ThreadDetail)),
        findsOneWidget,
        reason: 'Discussion keeps its own pane in the split',
      );
      expect(
        inside(detailPane, requestDetailHeader),
        findsOneWidget,
        reason: 'The detail pane keeps the full header',
      );
      expect(
        tester.getRect(room).right,
        lessThanOrEqualTo(tester.getRect(detailPane).left),
        reason: 'Discussion and the detail pane sit side by side',
      );
      expect(
        tester.getTopLeft(find.byType(BeaconSurfaceTabs)).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(requestDetailHeader).dy),
        reason: 'The detail pane keeps its header above the tabs',
      );
      expect(_barTitle, findsNothing);
      expect(_barAvatar, findsNothing);
      expectNoAppBarTitleText(tester);
      expect(tester.takeException(), isNull);
    },
  );
}
