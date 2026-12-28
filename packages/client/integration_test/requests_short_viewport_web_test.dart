// The local web runner should give this journey a 667×375 app viewport.
// A 667×518 outer window is the legacy reproduction; its content height
// varies with Chrome. BROWSER_DIMENSION=667x375@1 pins the content viewport.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'support/e2e_test_helpers.dart';
import 'support/requests_setup_web_harness.dart';

const _shortViewport = Size(667, 375);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'short Russian Requests shows the first card and one setup chip without scrolling',
    (tester) async {
      await launchRequestsSetupApp(tester);
      final runId = uniqueRunId('short-requests-setup');
      const title = 'Ремонт садовой ограды';
      final fixture = await bootstrapFixture(runId: runId);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await createPublishedBeacon(title: title);
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('ru');
      await openRequestsForSetup(tester);

      final screen = find.byType(MyWorkScreen);
      Size appViewport() => MediaQuery.sizeOf(tester.element(screen));
      final viewport = appViewport();
      final legacyWindow =
          web.window.outerWidth == 667 && web.window.outerHeight == 518;
      if (legacyWindow && viewport != _shortViewport) {
        expect(viewport.width, _shortViewport.width);
        // Exercise the raw 667×518 invocation before making its content
        // height independent of Chrome's toolbar height.
        _expectRequestsAboveFold(tester, screen, title, viewport);
        await binding.takeScreenshot('set-content-viewport', {
          'width': _shortViewport.width.toInt(),
          'height': _shortViewport.height.toInt(),
        });
        await pumpUntil(
          tester,
          () => appViewport() == _shortViewport,
          label: 'Requests app viewport $_shortViewport',
        );
        await pumpSettleBounded(tester);
      }
      expect(
        appViewport(),
        _shortViewport,
        reason: 'The runner must open the short Requests viewport by default.',
      );
      _expectRequestsAboveFold(tester, screen, title, _shortViewport);
    },
  );
}

void _expectRequestsAboveFold(
  WidgetTester tester,
  Finder screen,
  String title,
  Size viewport,
) {
  final context = tester.element(screen);
  expect(
    context.read<MyWorkCubit>().state.visibleCards.first.beacon.title,
    title,
  );
  expect(Localizations.localeOf(context).languageCode, 'ru');
  final list = find.descendant(
    of: screen,
    matching: find.byType(CustomScrollView),
  );
  final scroll = tester.widget<CustomScrollView>(list).controller;
  expect(
    scroll,
    isNotNull,
    reason: 'The Requests list must be scrollable.',
  );
  expect(scroll!.offset, 0);
  expect(find.byType(TenturaSetupChip).hitTestable(), findsOneWidget);
  expect(find.byType(TenturaSetupChip), findsOneWidget);
  final firstCard = find.descendant(
    of: list,
    matching: find.widgetWithText(BeaconCardShell, title),
  );
  expect(
    firstCard,
    findsOneWidget,
    reason: 'The published Request must be rendered in the $viewport list.',
  );
  final requestTitle = find.descendant(
    of: firstCard,
    matching: find.text(title),
  );
  expect(requestTitle, findsOneWidget);
  final visibleList = tester.getRect(list).intersect(Offset.zero & viewport);
  final cardBounds = tester.getRect(firstCard);
  expect(
    cardBounds.top,
    inInclusiveRange(visibleList.top, visibleList.bottom),
  );
  final titleBounds = tester.getRect(requestTitle);
  expect(titleBounds.top, greaterThanOrEqualTo(visibleList.top));
  expect(titleBounds.bottom, lessThanOrEqualTo(visibleList.bottom));
  expect(requestTitle.hitTestable(), findsOneWidget);
  expect(find.byType(EmailDiscoverabilityControl), findsNothing);
  expect(find.byType(NotificationPermissionBanner), findsNothing);
  expect(
    find.byWidgetPredicate(
      (widget) =>
          widget.runtimeType.toString() == 'NotificationPermissionPromptFrame',
    ),
    findsNothing,
  );
}
