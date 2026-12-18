import 'package:flutter/material.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_sync.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/field_back_harness.dart';
import 'fixtures/field_choose_caller.dart';
import 'fixtures/field_selection_home.dart';

void main() {
  testWidgets(
    'Nested Field Back suppresses only the programmatic pop from Done',
    (tester) async {
      final h = await arrangeHarness();
      final home = await mountFieldHome(tester, cubit: h.cubit);
      final selection = home.selection;
      final browser = FieldBrowser(tester, selection);
      selection.enterArranging();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('constellation.arranging.done')));
      await tester.pumpAndSettle();
      expect(browser.calls, ['push', 'back']);
      expect(browser.sync.backInvocationCount, 1);
      expect(browser.sync.onPopState(), isTrue);
      expect(browser.callbacks, 0);
      expect(browser.sync.onPopState(), isFalse);
      selection.enterArranging();
      await tester.pumpAndSettle();
      h.cubit.previewRearrangeAll();
      await tester.pumpAndSettle();
      expect(find.byType(ConstellationRearrangePreviewBar), findsOneWidget);
      expect(browser.sync.onPopState(), isTrue);
      await tester.pumpAndSettle();
      expect(browser.callbacks, 1);
      expect(find.byType(ConstellationRearrangePreviewBar), findsNothing);
      expect(selection.state.arranging, isTrue);
      expect(browser.calls, ['push', 'back', 'push', 'push']);
      expect(browser.sync.backInvocationCount, 1);
    },
  );

  group('Field selection dismissal by browser Back', () {
    for (final sector in [true, false]) {
      testWidgets(
        sector
            ? 'a sector consumes one Back and re-arms the Field for a second Back'
            : 'Back without a sector releases Select and both Arrange targets',
        (tester) async {
          final (:tabs, :selection) = await mountFieldHome(tester);
          final history = <String>[];
          final sync = FieldArrangingBrowserBackSync(
            pushState: () => history.add('push'),
            back: () => history.add('back'),
            replaceState: () => history.add('replace'),
          );
          // Send the pop through the installed router BackButtonListener.
          // Neither the port nor the test decides which mode to dismiss.
          bindFieldHistory(
            selection,
            sync,
            onPop: tester.binding.handlePopRoute,
          );
          selection
            ..enterArranging()
            ..setSelecting(true)
            ..addAll([
              ConstellationAnchorTarget.person('am'),
              ConstellationAnchorTarget.person('in'),
            ]);
          await tester.pump();
          expect(sync.sentinelPushed, isTrue);
          final before = selection.state;
          if (sector) {
            selection.beginSector(
              const ConstellationSectorDraft(
                centre: (x: 100, y: 200),
                radius: 300,
                direction: 1,
              ),
            );
            await tester.pump();
            expect(selection.state.sector, isNotNull);
            expect(sync.onPopState(), isTrue);
            await tester.pump();
            expect(selection.state, before);
            expect(sync.sentinelPushed, isTrue);
            expect(history, ['push', 'push']);
          }
          expect(sync.onPopState(), isTrue);
          await tester.pump();
          expect(
            tabs.activeIndex,
            HomeTabSpec.forTab(HomeTab.constellation).index,
          );
          expect(selection.state, ConstellationMultiSelection.empty);
          expect(sync.sentinelPushed, isFalse);
          expect(sync.onPopState(), isFalse);
          expect(history, ['push', if (sector) 'push']);
        },
      );
    }
  });

  group('FieldArrangingBrowserBackSync (#1062)', () {
    late FieldArrangingBrowserBackSync sync;

    setUp(() {
      sync = FieldArrangingBrowserBackSync(
        pushState: () {},
        back: () {},
        replaceState: () {},
      );
    });

    test('user dismiss pops the sentinel with history.back()', () {
      sync.sync(arranging: true, onPopWhileArranging: () {});
      expect(sync.sentinelPushed, isTrue);

      sync.sync(arranging: false, onPopWhileArranging: () {});
      expect(sync.backInvocationCount, 1);
      expect(sync.replaceStateInvocationCount, 0);
      expect(sync.sentinelPushed, isFalse);
    });

    test('navigation exit replaces the sentinel without history.back()', () {
      sync
        ..sync(arranging: true, onPopWhileArranging: () {})
        ..onExitForNavigation()
        ..sync(arranging: false, onPopWhileArranging: () {});

      expect(sync.backInvocationCount, 0);
      expect(sync.replaceStateInvocationCount, 1);
      expect(sync.sentinelPushed, isFalse);
    });

    test('browser back while arranging only exits the mode', () {
      var arrangeExitCount = 0;
      sync
        ..sync(
          arranging: true,
          onPopWhileArranging: () => arrangeExitCount++,
        )
        ..onPopState();
      expect(arrangeExitCount, 1);
      expect(sync.sentinelPushed, isFalse);
      expect(sync.backInvocationCount, 0);
    });

    test('suppressed pop after programmatic back is ignored once', () {
      var arrangeExitCount = 0;
      sync
        ..sync(
          arranging: true,
          onPopWhileArranging: () => arrangeExitCount++,
        )
        ..sync(
          arranging: false,
          onPopWhileArranging: () => arrangeExitCount++,
        );
      expect(sync.backInvocationCount, 1);
      sync.onPopState();
      expect(arrangeExitCount, 0, reason: 'synthetic pop from history.back()');
    });
  });
}
