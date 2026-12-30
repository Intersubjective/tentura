import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/home/ui/widget/home_rail_account_footer.dart';
import 'package:tentura/features/home/ui/widget/home_rail_frame.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'short Russian Requests keeps its own add action and both rails scroll to each control and open Me',
    (tester) async {
      expect(kIsWeb, isTrue);
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final fixture = await bootstrapClosureFixture(
        runId: uniqueRunId('short-window-rail'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('ru');

      final rail = find.byType(NavigationRail);
      final footer = find.byKey(HomeRailAccountFooter.footerKey);
      (int, int)? requestsBarAddCounts;
      for (final (path, pushed) in [
        (kPathMyWork, false),
        ('$kPathBeaconView/${fixture.beaconId}', true),
      ]) {
        await goToPath(tester, path);
        await pumpSettleBounded(tester);
        expect(
          find.byType(HomeRailFrame),
          pushed ? findsOneWidget : findsNothing,
        );
        expect(rail, findsOneWidget);
        final context = tester.element(rail);
        // The driver sets the outer window. Match the actual viewport: use
        // 667 × 514 for 139 px of Chrome UI, or 667 × 518 for 143 px.
        final viewport = MediaQuery.sizeOf(context);
        expect(viewport, const Size(667, 375));
        expect(Localizations.localeOf(context).languageCode, 'ru');
        expect(
          tester.takeException(),
          isNull,
          reason: 'short rail must fit its viewport',
        );
        final l10n = L10n.of(context)!;
        if (!pushed) {
          final requests = find.byType(MyWorkScreen);
          expect(requests, findsOneWidget);
          final bar = find.descendant(
            of: requests,
            matching: find.byType(TenturaTopBar),
          );
          final add = find.descendant(
            of: bar,
            matching: find.byTooltip(l10n.newBeacon),
          );
          requestsBarAddCounts = (
            add.evaluate().length,
            add.hitTestable().evaluate().length,
          );
        }
        final scrollable = find.descendant(
          of: rail,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
          ),
        );
        expect(scrollable, findsOneWidget, reason: '$path rail must scroll');
        final position = tester.state<ScrollableState>(scrollable).position;
        expect(
          position.maxScrollExtent,
          greaterThan(position.minScrollExtent),
          reason: '$path rail must offer scrolling beyond the viewport',
        );

        Future<void> dragRail(double dy) async {
          await tester.dragFrom(tester.getCenter(scrollable), Offset(0, dy));
          await pumpSettleBounded(tester);
        }

        final initialOffset = position.pixels;
        final midpoint =
            (position.minScrollExtent + position.maxScrollExtent) / 2;
        await dragRail(initialOffset <= midpoint ? -60 : 60);
        expect(
          position.pixels,
          isNot(initialOffset),
          reason: 'dragging the $path rail must move its contents',
        );

        Rect visibleBounds(Finder control) {
          final window = Offset.zero & viewport;
          final inScrollable = find.ancestor(of: control, matching: scrollable);
          return inScrollable.evaluate().isEmpty
              ? window
              : window.intersect(tester.getRect(scrollable));
        }

        Future<void> reveal(Finder control) async {
          final target = control.describeMatch(Plurality.one);
          final reason = '$path rail control $target';
          for (var swipe = 0; swipe < 15; swipe++) {
            final rect = control.evaluate().isEmpty
                ? null
                : tester.getRect(control);
            final bounds = visibleBounds(control);
            if (rect != null &&
                rect.top >= bounds.top &&
                rect.bottom <= bounds.bottom &&
                control.hitTestable().evaluate().isNotEmpty) {
              break;
            }
            await dragRail(rect != null && rect.top < bounds.top ? 42 : -42);
          }
          expect(control.hitTestable(), findsOneWidget, reason: reason);
          final rect = tester.getRect(control);
          final bounds = visibleBounds(control);
          expect(rect.top, greaterThanOrEqualTo(bounds.top), reason: reason);
          expect(rect.bottom, lessThanOrEqualTo(bounds.bottom), reason: reason);
        }

        expect(
          tester
              .widget<NavigationRail>(rail)
              .destinations
              .map((d) => (d.label as Text).data),
          ['Посты', 'Запросы', 'Поле', 'Активность', 'Люди'],
        );
        for (final control in [
          find.descendant(
            of: rail,
            matching: find.bySemanticsLabel(l10n.newBeacon),
          ),
          for (final label in [
            l10n.activityTabConversations,
            l10n.myWork,
            l10n.constellationNavLabel,
            l10n.inbox,
            l10n.network,
          ])
            find.descendant(of: rail, matching: find.text(label)),
          footer,
        ]) {
          await reveal(control);
        }
        await tapAndSettle(tester, footer);
        expect(
          currentAppUrl(),
          kPathProfile,
          reason: 'one tap on the signed-in account footer must open Me',
        );
      }
      expect(
        requestsBarAddCounts,
        (1, 1),
        reason:
            'short Requests must have one hit-testable add action in its own bar',
      );
    },
  );
}
