import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/test_ids.dart';

import 'beacon_view_screen_harness.dart';

void main() {
  group('Resizing an open Request', () {
    setUp(resetBeaconSplitNowPaneWidth);
    tearDown(unregisterBeaconViewHarnessGetIt);

    testWidgets('Discussion moves from pane to tab below the split minimum', (
      tester,
    ) async {
      const start = Size(1050, 900);
      final harness = await pumpBeaconViewHarness(
        tester,
        size: start,
        beaconState: beaconViewHarnessAuthorState(),
        threadsState: beaconViewHarnessThreadsState(),
        viewTab: 'now',
      );
      await tester.pumpAndSettle();
      final handle = find.byType(TenturaVerticalResizeHandle);
      final thread = find.byType(ThreadDetail);
      final tab = find.byKey(TestIds.key(TestIds.beaconTabRoom));
      Finder body() {
        final scaffold = find
            .descendant(
              of: find.byType(HomeRailFrame),
              matching: find.byType(Scaffold),
            )
            .first;
        return find.byWidget(tester.widget<Scaffold>(scaffold).body!);
      }

      final rail = start.width - tester.getSize(body()).width;
      Future<void> resizeBody(double width) async {
        await resizeBeaconViewHarness(tester, harness, Size(width + rail, 900));
        await tester.pumpAndSettle();
        expect(tester.getSize(body()).width, closeTo(width, 0.01));
      }

      const minimum = 360.0 + 560.0 + TenturaSpacing.row;
      await resizeBody(minimum);
      expect(handle, findsOneWidget);
      expect(thread, findsOneWidget);
      expect(tab, findsNothing);

      await resizeBody(minimum - 1);
      expect(handle, findsNothing, reason: '931 px cannot fit both panes');
      expect(
        find.descendant(of: find.byType(BeaconSurfaceTabs), matching: tab),
        findsOneWidget,
      );
      // A person already reading the Discussion stays there on narrowing.
      expect(thread, findsOneWidget);

      await resizeBody(minimum);
      expect(handle, findsOneWidget);
      expect(thread, findsOneWidget);
      expect(tab, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Beacon view expanded thread split contract', () {
    test('splits only for expanded loaded beacons with thread rows', () {
      expect(
        beaconViewUsesExpandedThreadSplit(
          windowClass: WindowClass.expanded,
          showBeaconContent: true,
          hasThreadRows: true,
        ),
        isTrue,
      );

      for (final windowClass in [WindowClass.compact, WindowClass.regular]) {
        expect(
          beaconViewUsesExpandedThreadSplit(
            windowClass: windowClass,
            showBeaconContent: true,
            hasThreadRows: true,
          ),
          isFalse,
        );
      }

      expect(
        beaconViewUsesExpandedThreadSplit(
          windowClass: WindowClass.expanded,
          showBeaconContent: false,
          hasThreadRows: true,
        ),
        isFalse,
      );
      expect(
        beaconViewUsesExpandedThreadSplit(
          windowClass: WindowClass.expanded,
          showBeaconContent: true,
          hasThreadRows: false,
        ),
        isFalse,
      );
    });

    test('a wide Post and Request share one 1008 px frame', () {
      final expanded = TenturaTokens.light.applyWindowClass(
        WindowClass.expanded,
      );
      expect(expanded.chatPanesMaxWidth, 1008);
    });

    for (final (body, discussion) in [
      (932.0, 480.0),
      (935.0, 483.0),
      (1008.0, 556.0),
    ]) {
      test('$body px of panes open Discussion at $discussion px', () {
        final width = beaconViewDiscussionSplitPaneWidth(bodyWidth: body);
        expect(width, discussion);
        expect(body - 12 - width, 440, reason: 'The rest is the detail');
      });
    }

    test('a preferred Discussion width leaves at least 440 px for detail', () {
      double width(double preferred) => beaconViewDiscussionSplitPaneWidth(
        bodyWidth: 1008,
        preferredWidth: preferred,
      );
      expect(width(500), 500);
      expect(width(1000), 556);
      expect(width(100), 360);
    });
  });
}
