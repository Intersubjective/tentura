import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/app/router/root_router.dart' show ProfileViewRoute;
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura/ui/test_ids.dart';

import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/e2e_test_helpers.dart';

final _bar = find.byKey(const Key('constellation.selection.bar'));
final _nav = find.byType(HomeBottomNavigationBar);
final _rail = find.byType(NavigationRail);
final _body = find.byType(ConstellationBody);
final _field = HomeTabSpec.forTab(HomeTab.constellation).index;

void _expectDestination(WidgetTester tester, int index, {required bool wide}) {
  if (wide) {
    expect(_nav, findsNothing);
    expect(tester.widget<NavigationRail>(_rail).selectedIndex, index);
  } else {
    expect(_rail, findsNothing);
    expect(tester.widget<HomeBottomNavigationBar>(_nav).selectedIndex, index);
  }
  if (index == _field) {
    final context = tester.element(wide ? _rail : _nav);
    final label = L10n.of(context)!.constellationNavLabel;
    final labels = wide
        ? tester
              .widget<NavigationRail>(_rail)
              .destinations
              .map((d) => (d.label as Text).data)
        : tester
              .widget<HomeBottomNavigationBar>(_nav)
              .destinations
              .map((d) => d.label);
    expect(labels.toList().indexOf(label), 2);
  }
}

// Traverse an entire cycle. A second stop in the same button counts as a
// duplicate even if the two focus nodes share the same semantics label.
Future<void> _tabThroughActions(WidgetTester tester) async {
  final buttons = find
      .descendant(
        of: _bar,
        matching: find.byWidgetPredicate(
          (w) => switch (w) {
            TextButton() => w.enabled,
            FilledButton() => w.enabled,
            OutlinedButton() => w.enabled,
            IconButton() => w.onPressed != null,
            _ => false,
          },
        ),
      )
      .evaluate()
      .toSet();
  final clear = tester.element(
    find.byKey(const Key('constellation.selection.clear')),
  );
  expect(buttons, contains(clear));
  expect(
    buttons,
    contains(
      tester.element(find.byKey(const Key('constellation.selection.arrange'))),
    ),
  );
  final visited = <Element>{};
  FocusNode? start;
  for (var step = 0; step < 100; step++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final focus = FocusManager.instance.primaryFocus;
    Element? button;
    focus?.context?.visitAncestorElements((e) {
      if (buttons.contains(e)) button = e;
      return button == null;
    });
    if (button == null) continue;
    if (focus == start) {
      expect(visited, unorderedEquals(buttons));
      return;
    }
    if (button == clear) start ??= focus;
    if (start != null) {
      expect(visited.add(button!), isTrue, reason: 'duplicate stop: $button');
    }
  }
  fail('Tab did not cycle back to Clear; visited $visited of $buttons');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Set size and locale before each cold launch, independent of the height
  // Chrome reserves for its own controls in the outer browser window.
  for (final (window, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'group actions and Home navigation share one keyboard path after reload at $window $locale',
      (tester) async {
        final (first, second) = await reloadFieldWithTwoContacts(
          tester,
          window,
          locale,
        );
        final wide = window.width == 1280;
        final selection = tester
            .element(_body)
            .read<ConstellationSelectionCubit>();
        final tabs = tester.element(_body).tabsRouter;
        final router = tester.element(_body).router.root;
        final l10n = L10n.of(tester.element(_body))!;
        _expectDestination(tester, _field, wide: wide);
        readConstellationCubit(tester).dismissFieldHoldHint();
        await pumpSettleBounded(tester);

        Future<void> selectGroup() async {
          // Shift-add is available on both layouts without entering Arrange.
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          try {
            // The first selection must not cover the other contact.
            for (final target in [second, first]) {
              final marker = find.byKey(
                TestIds.key(TestIds.graphNode(target.graphNodeId)),
              );
              expect(
                marker.hitTestable(),
                findsOneWidget,
                reason:
                    'marker at ${tester.getCenter(marker)}, '
                    'body ${tester.getRect(_body)}, '
                    'bar ${_bar.evaluate().isEmpty ? null : tester.getRect(_bar)}',
              );
              await tester.tap(
                marker,
                kind: wide ? PointerDeviceKind.mouse : PointerDeviceKind.touch,
              );
              await pumpSettleBounded(
                tester,
                step: const Duration(milliseconds: 16),
              );
              expect(selection.state.targets, contains(target));
            }
          } finally {
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          }
          expect(selection.state.targets, {first, second});
          expect(_bar, findsOneWidget);
          expect(_nav, findsNothing);
          expect(
            find.descendant(of: _body, matching: _bar),
            wide ? findsOneWidget : findsNothing,
          );
          if (wide) _expectDestination(tester, _field, wide: true);
          expect(
            find.text(l10n.constellationSelectionCount(2)),
            findsOneWidget,
          );
          expect(
            find.semantics.byLabel(l10n.constellationArrangeSector),
            findsOneWidget,
          );
          if (!wide) {
            expect(
              find.semantics.byLabel(l10n.constellationSelectionClear),
              findsOneWidget,
            );
            expect(find.semantics.byLabel(l10n.homeNavLandmark), findsNothing);
          }
          expect(
            tester
                .hitTestOnBinding(tester.getCenter(_bar))
                .path
                .map((e) => e.target),
            contains(tester.renderObject(_bar)),
          );
        }

        for (final key in [
          LogicalKeyboardKey.escape,
          LogicalKeyboardKey.enter,
        ]) {
          await selectGroup();
          await _tabThroughActions(tester);
          await tester.sendKeyEvent(key);
          await pumpSettleBounded(tester);
          expect(selection.state.isEmpty, isTrue);
          expect(_bar, findsNothing);
          _expectDestination(tester, _field, wide: wide);
          final focused = FocusManager.instance.primaryFocus?.context;
          expect(focused?.mounted, isTrue);
          expect(
            focused!.findAncestorWidgetOfExactType<ConstellationScreen>(),
            isNotNull,
          );
        }

        await selectGroup();
        // Open the one-way contact from this group. The mutual contact
        // also triggers the separate tag-suggestion flow (tentura-tp4kb).
        unawaited(router.push<void>(ProfileViewRoute(id: second.id)));
        final detail = find.byType(ProfileViewScreen);
        await pumpUntilVisible(tester, detail);
        await pumpSettleBounded(tester);
        expect(tester.widget<ProfileViewScreen>(detail).id, second.id);
        expect(_nav, findsNothing);
        expect(_bar, findsNothing);
        router.pop();
        await pumpUntilVisible(tester, _body);
        await pumpSettleBounded(tester);
        if (selection.state.isEmpty) {
          _expectDestination(tester, _field, wide: wide);
          await selectGroup();
        } else {
          expect(_bar, findsOneWidget);
        }
        // Preserve the rail when leaving the wide Field for another tab.
        final people = HomeTabSpec.forTab(HomeTab.network).index;
        if (wide) {
          tabs.setActiveIndex(people);
          await pumpSettleBounded(tester);
          _expectDestination(tester, people, wide: true);
          expect(_bar, findsNothing);
          tabs.setActiveIndex(_field);
          await pumpUntilVisible(tester, _body);
          await pumpSettleBounded(tester);
          if (selection.state.isEmpty) await selectGroup();
        }
        // A wide window still has to hand its active group to Home on resize.
        if (wide) {
          tester.view.physicalSize =
              const Size(375, 667) * tester.view.devicePixelRatio;
          await pumpSettleBounded(tester);
          expect(_rail, findsNothing);
          expect(_nav, findsNothing);
          expect(_bar, findsOneWidget);
          expect(find.descendant(of: _body, matching: _bar), findsNothing);
        }
        tabs.setActiveIndex(people);
        await pumpSettleBounded(tester);
        _expectDestination(tester, people, wide: false);
        expect(_bar, findsNothing);
        expect(
          find.semantics.byLabel(l10n.constellationArrangeSector),
          findsNothing,
        );
      },
    );
  }
}
