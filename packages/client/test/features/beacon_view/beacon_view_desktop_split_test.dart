import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/ui/widget/thread_detail.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import 'beacon_detail_header_finders.dart';
import 'beacon_view_desktop_split_scenario.dart';
import 'beacon_view_screen_harness.dart';

const _desktop = Size(1440, 900);
const _minimumSplitWidth = 360.0 + 560.0 + TenturaSpacing.row;
Finder get _room => find.byType(BeaconRoomSurface);
Finder get _handle => find.byType(TenturaVerticalResizeHandle);
Finder get _detailPane => find.byType(PaneScaffoldMessenger);
Finder get _toolbar => find.byType(TenturaTopBar);

Scaffold _requestScaffold(WidgetTester tester) => tester.widget<Scaffold>(
  inside(find.byType(HomeRailFrame), find.byType(Scaffold)).first,
);

Finder _body(WidgetTester tester) =>
    find.byWidget(_requestScaffold(tester).body!);

Future<BeaconViewHarness> _openAuthorRequest(
  WidgetTester tester, {
  Size size = _desktop,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
  TextScaler textScaler = TextScaler.noScaling,
  BeaconViewState? authorState,
}) async {
  final harness = await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: locale,
    brightness: brightness,
    textScaler: textScaler,
    beaconState: authorState ?? beaconViewHarnessAuthorState(),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: 'now',
  );
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _openAtBodyWidth(WidgetTester tester, double width) async {
  // Open fresh, rather than shrinking an open split: the latter keeps the
  // reader on Discussion when the panes turn into tabs.
  final railWidth = TenturaTokens.light.railWidth + 1; // rail and hairline
  await _openAuthorRequest(tester, size: Size(width + railWidth, 900));
  expect(tester.element(_body(tester)).windowClass, WindowClass.expanded);
  expect(tester.getSize(_body(tester)).width, closeTo(width, 0.01));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadBundledBodyFont);
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final (window, bodyWidth, roomWidth) in [
    (1280, 1191, 678.9),
    (1440, 1351, 770.1),
    (1920, 1831, 1043.7),
  ]) {
    testWidgets('Discussion and detail fill the $window px desktop split', (
      tester,
    ) async {
      await _openAuthorRequest(tester, size: Size(window.toDouble(), 900));
      expect(inside(_room, find.byType(ThreadDetail)), findsOneWidget);
      final room = tester.getRect(_room);
      final handle = tester.getRect(_handle);
      final detail = tester.getRect(_detailPane);
      final body = tester.getRect(_body(tester));
      expect(tester.element(_body(tester)).windowClass, WindowClass.expanded);
      expect(tester.element(_room).tt.discussionPaneWidth, 400);
      expect(
        [body.width, room.width],
        [closeTo(bodyWidth, 0.01), closeTo(roomWidth, 0.5)],
        reason:
            'Request body after the 88 px rail and hairline, then Discussion',
      );
      expect(handle.width, closeTo(12, 0.01));
      expect(detail.width, closeTo(bodyWidth - roomWidth - 12, 0.5));
      expect(detail.width, greaterThanOrEqualTo(440));
      expect(room.width, greaterThan(detail.width));
      expect(room.left, closeTo(body.left, 0.01));
      expect(room.right, closeTo(handle.left, 0.01));
      expect(detail.left, closeTo(handle.right, 0.01));
      expect(detail.right, closeTo(body.right, 0.01));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dragging the 1440 px desktop split trades space between panes', (
    tester,
  ) async {
    await _openAuthorRequest(tester);
    expect(Directionality.of(tester.element(_handle)), TextDirection.ltr);
    final roomBefore = tester.getSize(_room).width;
    final detailBefore = tester.getSize(_detailPane).width;

    await tester.drag(
      _handle,
      const Offset(100, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    final roomAfter = tester.getSize(_room).width;
    final detailAfter = tester.getSize(_detailPane).width;
    await tester.drag(
      _handle,
      const Offset(-1000, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(_room).width, closeTo(360, 0.01));
    expect(detailAfter, closeTo(detailBefore - 100, 1));
    expect(
      [roomBefore, roomAfter],
      [closeTo(770.1, 0.5), closeTo(870.1, 1)],
      reason: 'Discussion widths before and after the +100 px drag',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Discussion introduces an author-only room in English', (
    tester,
  ) async {
    await _openAuthorRequest(tester);
    expect(inside(_room, find.byType(ThreadDetail)), findsOneWidget);
    expect(
      inside(_room, find.text('Only you so far').hitTestable()),
      findsOneWidget,
    );
    expect(
      inside(_room, find.byType(BeaconInvolvedPeopleFacePile)),
      findsNothing,
    );
    expect(
      inside(_room, find.text('Discussion').hitTestable()),
      findsOneWidget,
    );
  });

  testWidgets('Discussion shows the author and helper in its subtitle', (
    tester,
  ) async {
    const helper = Profile(id: 'helper', displayName: 'Jo');
    final author = beaconViewHarnessAuthorState();
    await _openAuthorRequest(
      tester,
      authorState: author.copyWith(
        beacon: author.beacon.copyWith(
          admittedHelperCount: 1,
          admittedHelperUsers: const [helper],
        ),
      ),
    );
    final title = inside(_room, find.text('Discussion').hitTestable());
    final subtitle = inside(_room, find.byType(BeaconInvolvedPeopleFacePile));
    expect(title, findsOneWidget);
    expect(subtitle.hitTestable(), findsOneWidget);
    expect(inside(_room, find.text('Only you so far')), findsNothing);
    final stack = inside(subtitle, find.byType(TenturaAvatarStack));
    expect(
      tester
          .widget<TenturaAvatarStack>(stack)
          .profiles
          .map((person) => person.id),
      [author.myProfile.id, helper.id],
    );
    expect(
      tester.getRect(stack).top,
      greaterThanOrEqualTo(tester.getRect(title).bottom),
    );
    expect(
      tester.getRect(stack).bottom,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(ThreadDetail)).dy),
    );
  });

  testWidgets('the Request title and only overflow belong to the detail pane', (
    tester,
  ) async {
    final state = beaconViewHarnessAuthorState();
    await _openAuthorRequest(tester, authorState: state);
    final title = find.text(state.beacon.title);
    final overflow = find.byIcon(Icons.more_vert);
    expect(title, findsOneWidget);
    expect(requestDetailHeader, findsOneWidget);
    expect(inside(_detailPane, requestDetailHeader), findsOneWidget);
    expect(inside(requestDetailHeader, title), findsOneWidget);
    for (final other in [_room, _toolbar]) {
      expect(inside(other, title), findsNothing);
      expect(inside(other, requestDetailHeader), findsNothing);
      expect(inside(other, overflow), findsNothing);
    }
    expect(overflow, findsOneWidget);
    expect(inside(_detailPane, overflow.hitTestable()), findsOneWidget);
  });

  testWidgets('a 932 px body fits the details beside a wider Discussion', (
    tester,
  ) async {
    await _openAtBodyWidth(tester, _minimumSplitWidth);
    expect(_handle, findsOneWidget);
    expect(inside(_room, find.byType(ThreadDetail)), findsOneWidget);
    expect(inside(_room, find.byType(BeaconSurfaceTabs)), findsNothing);
    expect(find.byKey(TestIds.key(TestIds.beaconTabRoom)), findsNothing);
    expect(tester.getSize(_room).width, closeTo(480, 0.01));
    expect(tester.getSize(_detailPane).width, closeTo(440, 0.01));
  });

  for (final body in [920.0, _minimumSplitWidth - 1]) {
    testWidgets('a $body px body uses a tab to reach Discussion', (
      tester,
    ) async {
      await _openAtBodyWidth(tester, body);
      expect(_handle, findsNothing);
      expect(find.byType(ThreadDetail), findsNothing);
      expect(
        inside(
          requestDetailHeader,
          find.text(beaconViewHarnessAuthorState().beacon.title),
        ).hitTestable(),
        findsOneWidget,
      );
      final tabs = find.byType(BeaconSurfaceTabs);
      final discussion = find.byKey(TestIds.key(TestIds.beaconTabRoom));
      expect(inside(tabs, discussion.hitTestable()), findsOneWidget);
      await tapBeaconChatTabAndWaitForRoom(tester);
      expect(inside(_room, find.byType(ThreadDetail)), findsOneWidget);
      expect(_handle, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'Request fits phone tabs and desktop panes in ${brightness.name} mode',
      (
        tester,
      ) async {
        final harness = await _openAuthorRequest(
          tester,
          size: kBeaconViewHarnessCompact,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(BeaconSurfaceTabs), findsOneWidget);
        expect(inside(_body(tester), requestDetailHeader), findsOneWidget);
        expect(inside(_toolbar, requestDetailHeader), findsNothing);
        expect(_handle, findsNothing);
        expect(_detailPane, findsNothing);

        await resizeBeaconViewHarness(tester, harness, _desktop);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_handle, findsOneWidget);
        expect(inside(_detailPane, requestDetailHeader), findsOneWidget);
        expect(
          inside(_room, find.text('Discussion').hitTestable()),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'Russian Request fits large phone text and localizes the desktop Discussion header',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const phone = Size(375, 667);
      const title = 'Нужна лестница';
      final author = beaconViewHarnessAuthorState();
      final harness = await _openAuthorRequest(
        tester,
        size: phone,
        locale: const Locale('ru'),
        textScaler: const TextScaler.linear(1.3),
        authorState: author.copyWith(
          beacon: author.beacon.copyWith(title: title),
        ),
      );
      expect(tester.getSize(find.byType(HomeRailFrame)), phone);
      expect(tester.takeException(), isNull);
      expect(
        inside(requestDetailHeader, find.text(title).hitTestable()),
        findsOneWidget,
      );
      expect(
        inside(
          find.byType(BeaconSurfaceTabs),
          find.text('Обсуждение').hitTestable(),
        ),
        findsOneWidget,
      );
      expect(_handle, findsNothing);

      await resizeBeaconViewHarness(tester, harness, _desktop);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        inside(_room, find.text('Обсуждение').hitTestable()),
        findsOneWidget,
      );
      expect(
        inside(_room, find.text('Пока только вы').hitTestable()),
        findsOneWidget,
      );
      expect(
        inside(_room, find.byType(BeaconInvolvedPeopleFacePile)),
        findsNothing,
      );
      expect(tester.getSize(_room).width, closeTo(770.1, 0.5));
    },
  );

  requestDesktopSplitScrollScenario();
}
