import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_empty_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../ui/effect/fake_ui_effect_port.dart';
import '../home/ui/rail_expectations.dart';
import 'requests_title_test_support.dart';

const _smallPhone = Size(375, 667);
const _tablet = Size(768, 1024);
final _l10n = lookupL10n(const Locale('en'));

Finder _expectAdd(WidgetTester tester) {
  expect(requestsBar, findsOneWidget);
  expect(descendantOf(requestsBar, find.byIcon(Icons.add)), findsOneWidget);
  final add = requestsAdd(_l10n.newBeacon);
  expect(add, findsOneWidget);
  expect(descendantOf(add, find.byIcon(Icons.add)), findsOneWidget);
  expect(add.hitTestable(), findsOneWidget);
  final button = tester.getRect(add);
  expect(tester.getRect(requestsBar).intersect(button), button);
  expect(tester.takeException(), isNull);
  return add;
}

ScreenCubit _screen(FakeUiEffectPort effects) {
  final screen = ScreenCubit.local(effects);
  addTearDown(screen.close);
  return screen;
}

void _expectOneComposerPush(FakeUiEffectPort effects) {
  expect(effects.emitted, hasLength(1));
  expect(
    effects.emitted.single,
    isA<NavigatePush>().having(
      (effect) => effect.path,
      'path without query parameters',
      kPathBeaconNew,
    ),
  );
}

void main() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    for (final size in [_smallPhone, requestsDesktop]) {
      testWidgets(
        '$size $locale Requests retains filters and only phones have a bar',
        (tester) async {
          await mountRequests(
            tester,
            stubRequestsDesk(loadedRequests(inProgress: 1)),
            size: size,
            locale: locale,
          );
          final l10n = lookupL10n(locale);
          expect(find.text(l10n.myWork), findsOneWidget);
          if (size == requestsDesktop) {
            expect(requestsBar, findsNothing);
            expect(
              descendantOf(
                find.byKey(MyWorkScreen.filterPaneKey),
                find.text(l10n.myWorkSortOldest),
              ),
              findsOneWidget,
            );
            expect(find.byTooltip(l10n.newBeacon), findsNothing);
          } else {
            expect(requestsAdd(l10n.newBeacon).hitTestable(), findsOneWidget);
            expect(
              find.byTooltip(l10n.myWorkFilterSortTitle).hitTestable(),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  setUpRequestsTitleTests();

  for (final size in [
    requestsPhone,
    _smallPhone,
    _tablet,
    shortWindow,
  ]) {
    testWidgets(
      '$size has one hit-testable add action inside the Requests bar',
      (tester) async {
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests(inProgress: 1)),
          size: size,
          wrap: (child) =>
              HomeRailFrame(selectedTab: HomeTab.work, child: child),
        );
        final compact = size.width < 600;
        expect(railFab, compact ? findsNothing : findsOneWidget);
        _expectAdd(tester);
      },
    );
  }

  for (final size in [_smallPhone, _tablet]) {
    testWidgets('$size opens the composer directly with one bar tap', (
      tester,
    ) async {
      final effects = FakeUiEffectPort();
      await mountRequests(
        tester,
        stubRequestsDesk(loadedRequests(inProgress: 1)),
        size: size,
        screen: _screen(effects),
      );
      await tester.tap(_expectAdd(tester));
      await tester.pumpAndSettle();
      _expectOneComposerPush(effects);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      expect(
        navigator.canPop(),
        isFalse,
        reason: 'No intermediate menu or sheet',
      );
      expect(find.byType(BottomSheet), findsNothing);
    });

    for (final (label, state, body) in [
      (
        'the first load',
        const MyWorkState(),
        find.textContaining(_l10n.firstLoadStageMyWorkDesk),
      ),
      (
        'a load error',
        MyWorkState(loadError: Exception('Request list unavailable')),
        find.byType(ScreenLoadErrorPanel),
      ),
      ('an empty list', loadedRequests(), find.byType(MyWorkEmptyBody)),
    ]) {
      testWidgets('$size keeps the bar add usable during $label', (
        tester,
      ) async {
        await mountRequests(tester, stubRequestsDesk(state), size: size);
        expect(body, findsOneWidget, reason: 'The desk shows $label');
        try {
          _expectAdd(tester);
        } finally {
          // Unmount the first-load gate before the widget test checks timers.
          await tester.pumpWidget(const SizedBox.shrink());
        }
      });
    }

    testWidgets(
      '$size keeps the bar add usable with the Archived filter selected',
      (tester) async {
        final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
        await mountRequests(tester, desk, size: size);
        final archived = requestsChip(_l10n.myWorkFilterArchived);
        await tester.ensureVisible(archived);
        expect(archived.hitTestable(), findsOneWidget);
        await tester.tap(archived);
        await tester.pumpAndSettle();
        expect(desk.filters, [MyWorkFilter.archived]);
        expect(find.text(_l10n.myWorkArchivedIntro), findsOneWidget);
        _expectAdd(tester);
      },
    );

    testWidgets(
      '$size keeps the bar add usable after scrolling the list 300 px',
      (tester) async {
        await mountRequests(
          tester,
          stubRequestsDesk(loadedRequests(inProgress: 24)),
          size: size,
        );
        final position = tester
            .state<ScrollableState>(requestsListScrollable)
            .position;
        expect(position.maxScrollExtent, greaterThan(300));
        position.jumpTo(300);
        await tester.pumpAndSettle();
        expect(position.pixels, 300);
        _expectAdd(tester);
      },
    );
  }

  testWidgets('the empty Requests body and its bar open the same composer', (
    tester,
  ) async {
    final effects = FakeUiEffectPort();
    await mountRequests(
      tester,
      stubRequestsDesk(loadedRequests()),
      size: _tablet,
      screen: _screen(effects),
    );
    final bodyAdd = descendantOf(
      find.byType(MyWorkEmptyBody),
      find.text(_l10n.myWorkEmptyActiveCreateCta),
    );
    expect(bodyAdd.hitTestable(), findsOneWidget);
    await tester.tap(bodyAdd);
    await tester.pumpAndSettle();
    _expectOneComposerPush(effects);
    effects.clear();
    await tester.tap(_expectAdd(tester));
    await tester.pumpAndSettle();
    _expectOneComposerPush(effects);
  });
}
