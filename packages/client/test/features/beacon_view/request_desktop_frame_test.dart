// Owner 2026-12-27, design round 2 item A: a wide Request keeps the labelled
// rail, stands in the same centred frame as an opened Post, names itself in
// the top bar and shows its cover inside Overview.
import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_surface_tabs.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_loading_shell.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/beacon_image_gallery.dart';

import 'beacon_detail_header_finders.dart';
import 'beacon_view_screen_harness.dart';
import 'request_overview_fixtures.dart' show overviewGallery, overviewSituation;

const _title = 'Перевезти пианино и библиотеку с Лейдсеграхт в новый дом';

Finder get _bar => find.byType(TenturaTopBar);
Finder get _room => find.byType(BeaconRoomSurface);
Finder get _details => find.byType(PaneScaffoldMessenger);
Finder get _back => inside(_bar, find.byIcon(Icons.arrow_back));
Finder get _menu => inside(_bar, find.byIcon(Icons.more_vert));

BeaconViewState _request() {
  final state = beaconViewHarnessAuthorState();
  return state.copyWith(
    beacon: state.beacon.copyWith(
      title: _title,
      images: [ImageEntity(id: 'cover', authorId: state.beacon.author.id)],
    ),
  );
}

Future<void> _open(
  WidgetTester tester,
  Size size, {
  BeaconViewState? state,
}) async {
  await pumpBeaconViewHarness(
    tester,
    size: size,
    locale: const Locale('ru'),
    beaconState: state ?? _request(),
    threadsState: beaconViewHarnessThreadsState(),
    viewTab: 'now',
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);

  testWidgets('the rail keeps its labels beside an open Request', (
    tester,
  ) async {
    await _open(tester, const Size(1440, 900));
    final rail = find.byType(NavigationRail);
    expect(tester.widget<NavigationRail>(rail).extended, isTrue);
    expect(tester.getSize(rail).width, 220);
  });

  // The rail and its hairline: 221 from 1200 px on, 89 below.
  for (final (size, left, width) in const [
    (Size(1920, 1080), 221 + (1699 - 1008) / 2, 1008.0),
    (Size(1440, 900), 221 + (1219 - 1008) / 2, 1008.0),
    (Size(1024, 768), 89.0, 935.0),
  ]) {
    testWidgets(
      'at ${size.width.toInt()} both panes stand in the Post frame',
      (tester) async {
        await _open(tester, size);
        final room = tester.getRect(_room);
        final details = tester.getRect(_details);
        expect(room.left, moreOrLessEquals(left, epsilon: 0.5));
        // As high as the Post's (post_view_route_test.dart).
        expect(room.top, 68);
        expect(details.right, moreOrLessEquals(left + width, epsilon: 0.5));
        expect(details.width, moreOrLessEquals(440, epsilon: 0.5));
        expect(room.width, greaterThan(details.width));
        if (width == 1008) {
          expect(tester.getRect(_back).left, moreOrLessEquals(left));
          expect(tester.getRect(_menu).right, moreOrLessEquals(left + width));
        }
      },
    );
  }

  for (final size in const [Size(1440, 900), Size(1024, 768)]) {
    testWidgets('at ${size.width.toInt()} the top bar names the Request', (
      tester,
    ) async {
      await _open(tester, size);
      final title = inside(_bar, find.text(_title));
      final pill = inside(_bar, find.byType(TenturaStatusPill));
      expect(find.text(_title), findsOneWidget);
      expect(title.hitTestable(), findsOneWidget);
      expect(inside(_bar, find.byTooltip(_title)), findsOneWidget);
      expect(find.byType(TenturaStatusPill), findsOneWidget);
      final titleRect = tester.getRect(title);
      expect(titleRect.left, greaterThan(tester.getRect(_back).right));
      // The state follows the title, not the far edge of the bar.
      expect(
        tester.getRect(pill).left - titleRect.right,
        inInclusiveRange(0, 16),
      );
      expect(tester.getRect(pill).right, lessThan(tester.getRect(_menu).left));
      expect(find.byIcon(Icons.more_vert), findsOneWidget);

      // From another tab the title leads back to Overview.
      await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
      await tester.pumpAndSettle();
      expect(overviewSituation, findsNothing);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(overviewSituation, findsOneWidget);
    });

    testWidgets('at ${size.width.toInt()} the cover belongs to Overview', (
      tester,
    ) async {
      await _open(tester, size);
      final tabs = tester.getRect(find.byType(BeaconSurfaceTabs));
      expect(tabs.top, moreOrLessEquals(tester.getRect(_details).top));
      expect(overviewGallery, findsOneWidget);
      expect(
        tester.getRect(overviewGallery).top,
        greaterThanOrEqualTo(tester.getRect(overviewSituation).bottom),
      );
      await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabPeople)));
      await tester.pumpAndSettle();
      expect(find.byType(BeaconImageGallery), findsNothing);
      expect(
        tester.getRect(find.byType(BeaconSurfaceTabs)),
        tabs,
        reason: 'The tabs stay where they are on every tab',
      );
    });
  }

  for (final size in const [
    Size(1440, 900),
    Size(1024, 768),
    Size(375, 667),
  ]) {
    testWidgets(
      'at ${size.width.toInt()} the back arrow stands still while loading',
      (tester) async {
        await _open(tester, size);
        final loaded = tester.getRect(_back);
        // The shell shown before the Request (or Post) is known, in its place.
        await tester.pumpWidget(
          StackRouterScope(
            controller: BeaconViewHarnessRouter(),
            stateHash: 0,
            child: MaterialApp(
              theme: TenturaTheme.light(),
              locale: const Locale('ru'),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: BeaconViewResizableMediaQuery(
                size: size,
                child: BlocProvider<ProfileCubit>.value(
                  value: GetIt.I<ProfileCubit>(),
                  child: BeaconViewLoadingShellFrame(
                    entry: null,
                    onBack: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        final shell = tester.getRect(find.byIcon(Icons.arrow_back));
        expect(shell.left, moreOrLessEquals(loaded.left, epsilon: 0.5));
      },
    );
  }
}
