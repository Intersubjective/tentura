import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_capabilities.dart';
import 'package:tentura_root/domain/entity/beacon_hierarchy_summary.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/beacon_hierarchy_state.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';

const _childCount = 22;
String _childId(int index) => 'child-$index';

class _HierarchyWithActiveChildren extends Cubit<BeaconHierarchyState>
    implements BeaconHierarchyCubit {
  _HierarchyWithActiveChildren()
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
      final hierarchy = _HierarchyWithActiveChildren();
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
      Rect bodyViewport() => Rect.fromLTRB(
        phoneViewport.left,
        barBottom(),
        phoneViewport.right,
        phoneViewport.bottom,
      );

      void expectHeaderFullyVisibleAboveTabs() {
        final header = tester.getRect(requestDetailHeader);
        expect(
          bodyViewport().inflate(0.5).intersect(header),
          header,
          reason:
              'The full detail header must fit in the viewport below the toolbar',
        );
        expect(
          tabsTop(),
          closeTo(header.bottom + tester.element(row).tt.rowGap, 0.5),
        );
        expect(tabsTop(), greaterThan(barBottom()));
      }

      expectHeaderFullyVisibleAboveTabs();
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
      expectHeaderFullyVisibleAboveTabs();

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
      expect(peopleOffset, closeTo(200, 0.5));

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
}
