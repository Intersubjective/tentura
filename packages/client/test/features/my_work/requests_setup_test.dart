import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/features/home/ui/widget/home_account_avatar_button.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/entity/notification_permissions.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/settings/ui/widget/email_discoverability_control.dart';

import 'requests_setup_test_support.dart';
import 'requests_title_test_support.dart';

void main() {
  group('Requests setup chip and panel', () {
    setUpRequestsTitleTests();
    const en = Locale('en');
    const ru = Locale('ru');

    testWidgets(
      'hydrated setup counts both unanswered choices without opening a panel',
      (
        tester,
      ) async {
        await mountRequestsWithSetup(tester);
        expectSetupCount(2);
        expect(setupPanel, findsNothing);
      },
    );

    testWidgets('setup counts one when only email is unanswered', (
      tester,
    ) async {
      await mountRequestsWithSetup(tester, notificationDismissed: true);
      expectSetupCount(1);
    });

    testWidgets(
      'fresh Requests shows no chip with two saved choices, but one with only email saved',
      (tester) async {
        // Hydrate two independent screen instances. A UI that never renders
        // the chip would otherwise pass the zero-count assertion alone.
        for (final notificationsResolved in [true, false]) {
          // The shared fixture resets all GetIt scopes outside widget time.
          GetIt.I.pushNewScope();
          await mountRequestsWithSetup(
            tester,
            emailDismissed: true,
            notificationDismissed: notificationsResolved,
          );
          expect(requestsChipRow, findsOneWidget);
          expect(setupPanel, findsNothing);
          expectSetupCount(notificationsResolved ? 0 : 1);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    for (final (label, result, remaining) in [
      ('allows notifications', NotificationPermissionStatus.granted, 1),
      ('blocks notifications', NotificationPermissionStatus.denied, 1),
      (
        'closes the prompt without answering',
        NotificationPermissionStatus.notDetermined,
        2,
      ),
      ('chooses Not now', null, 1),
    ]) {
      testWidgets('setup counts $remaining when the person $label', (
        tester,
      ) async {
        final fcm = await mountRequestsWithSetup(tester);
        fcm.local
          ..permissionAfterRequest = result
          ..permissionResult = NotificationPermissions(
            authorized: result == NotificationPermissionStatus.granted,
          );
        expectSetupCount(2);
        await openSetup(tester);
        final l10n = setupL10n(en);
        await tester.tap(
          setupAction(
            result == null
                ? l10n.notificationPromptDismiss
                : l10n.notificationPromptAllow,
          ),
        );
        await tester.pumpAndSettle();
        expect(fcm.local.requestPermissionCalls, result == null ? 0 : 1);
        if (setupPanel.evaluate().isNotEmpty) {
          Navigator.of(tester.element(setupPanel)).pop();
          await tester.pumpAndSettle();
        }
        expectSetupCount(remaining);
      });
    }

    testWidgets('answering the last setup choice removes the chip', (
      tester,
    ) async {
      await mountRequestsWithSetup(tester, emailDismissed: true);
      expectSetupCount(1);
      await openSetup(tester);
      await tester.tap(setupAction(setupL10n(en).notificationPromptDismiss));
      await tester.pumpAndSettle();
      if (setupPanel.evaluate().isNotEmpty) {
        Navigator.of(tester.element(setupPanel)).pop();
        await tester.pumpAndSettle();
      }
      expectSetupCount(0);
    });

    testWidgets('phone bar orders setup, add, sort and account left to right', (
      tester,
    ) async {
      await mountRequestsWithSetup(tester);
      expectSetupCount(2);
      final controls = [
        descendantOf(requestsBar, setupChip),
        requestsAdd('New request'),
        descendantOf(requestsBar, find.byTooltip('Filter and sort')),
        descendantOf(
          requestsBar,
          find.byKey(HomeAccountAvatarButton.buttonKey),
        ),
      ];
      double? previous;
      for (final control in controls) {
        expect(control.hitTestable(), findsOneWidget);
        final x = tester.getCenter(control).dx;
        if (previous != null) expect(x, greaterThan(previous));
        previous = x;
      }
    });

    for (final (size, expanded) in const [
      (Size(768, 1024), false),
      (Size(1440, 900), true),
    ]) {
      testWidgets(
        '$size keeps setup and sorting outside the bar and responds to filter and sort choices',
        (tester) async {
          final desk = stubRequestsDesk(loadedRequests(inProgress: 1));
          await mountRequestsWithSetup(tester, size: size, desk: desk);
          final controls = expanded ? requestsFilterPane : requestsPageTitle;
          expectSetupCount(2);
          expect(
            descendantOf(controls, setupChip).hitTestable(),
            findsOneWidget,
          );
          expect(descendantOf(requestsBar, setupChip), findsNothing);
          expect(
            descendantOf(requestsBar, find.byTooltip('Filter and sort')),
            findsNothing,
          );
          expect(
            descendantOf(requestsBar, find.text('Newest first')),
            findsNothing,
          );
          expect(
            descendantOf(controls, find.text('Newest first')).hitTestable(),
            findsOneWidget,
          );
          if (!expanded) {
            await tester.tap(descendantOf(controls, find.text('Newest first')));
            await tester.pumpAndSettle();
          }
          final oldest = find.text('Oldest first');
          expect(oldest.hitTestable(), findsOneWidget);
          await tester.tap(oldest);
          await tester.pumpAndSettle();
          expect(desk.sorts, [MyWorkSort.oldest]);
          final drafts = requestsChip('Drafts');
          expect(drafts.hitTestable(), findsOneWidget);
          await tester.tap(drafts);
          await tester.pumpAndSettle();
          expect(desk.filters, [MyWorkFilter.drafts]);
          expect(find.text('Garden project open-0'), findsNothing);
          expect(requestsAdd('New request').hitTestable(), findsOneWidget);
        },
      );
    }

    for (final brightness in Brightness.values) {
      testWidgets(
        'desktop ${brightness.name}: the setup chip stands beside the Requests summary',
        (tester) async {
          await mountRequestsWithSetup(
            tester,
            size: requestsTablet,
            brightness: brightness,
            desk: stubRequestsDesk(loadedRequests(inProgress: 1)),
          );
          final summary = descendantOf(
            requestsPageTitle,
            find.text(setupL10n(en).myWorkSummaryInProgress(1)),
          );
          expect(summary.hitTestable(), findsOneWidget);
          expectSetupCount(2);
          final chipBounds = _expectChipIn(tester, requestsPageTitle);
          expect(
            chipBounds.left,
            greaterThanOrEqualTo(tester.getRect(summary).right),
          );
        },
      );

      for (final (size, compact) in [
        (requestsPhone, true),
        (requestsTablet, false),
      ]) {
        final surface = compact ? 'phone' : 'desktop';
        testWidgets(
          '$surface ${brightness.name}: setup stands by the title before filters, even in an empty filter',
          (tester) async {
            await mountRequestsWithSetup(
              tester,
              size: size,
              brightness: brightness,
            );
            void expectTitlePlacement() {
              expectSetupCount(2);
              final home = compact ? requestsBar : requestsPageTitle;
              final chip = _expectChipIn(tester, home);
              final title = tester.getRect(home);
              expect(
                chip.bottom,
                lessThanOrEqualTo(tester.getTopLeft(requestsChipRow).dy),
              );
              if (!compact) {
                expect(
                  chip.right,
                  lessThanOrEqualTo(title.right + 1),
                  reason: 'The desktop chip stays inside the title area',
                );
              }
            }

            expect(
              find.text('Garden project open-0').hitTestable(),
              findsOneWidget,
            );
            expectTitlePlacement();
            await tester.tap(requestsChip('Drafts'));
            await tester.pumpAndSettle();
            expect(find.text('Garden project open-0'), findsNothing);
            expectTitlePlacement();
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets(
          '$surface ${brightness.name}: setup opens one ${compact ? 'bottom sheet' : 'dialog'} with notifications before email',
          (tester) async {
            await mountRequestsWithSetup(
              tester,
              size: size,
              brightness: brightness,
            );
            final panel = await openSetup(tester);
            expect(
              find.byType(BottomSheet),
              compact ? findsOneWidget : findsNothing,
            );
            expect(
              find.byType(Dialog),
              compact ? findsNothing : findsOneWidget,
            );
            final notification = descendantOf(
              panel,
              find.byType(NotificationPermissionBanner),
            );
            final email = descendantOf(
              panel,
              find.byType(EmailDiscoverabilityControl),
            );
            expect(notification, findsOneWidget);
            // The explanation may be laid out as several items.
            expect(
              descendantOf(
                notification,
                find.textContaining('sends you a request'),
              ),
              findsWidgets,
            );
            expect(
              descendantOf(
                notification,
                find.text(setupL10n(en).notificationPromptAllow),
              ).hitTestable(),
              findsOneWidget,
            );
            expect(
              descendantOf(
                notification,
                find.text(setupL10n(en).notificationPromptDismiss),
              ).hitTestable(),
              findsOneWidget,
            );
            expect(email, findsOneWidget);
            expect(
              descendantOf(email, find.byType(Switch)).hitTestable(),
              findsOneWidget,
            );
            expect(
              tester.getRect(notification).bottom,
              lessThanOrEqualTo(tester.getRect(email).top),
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    for (final locale in [en, ru]) {
      testWidgets(
        '${locale.languageCode}: setup opens with localized title, notification actions and email label',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            await mountRequestsWithSetup(tester, locale: locale);
            expectSetupCount(2);
            final chip = descendantOf(
              setupChip,
              find.bySemanticsLabel(finishSetupLabel(locale)),
            );
            expect(chip, findsOneWidget);
            await openSetup(tester);
            final l10n = setupL10n(locale);
            expect(setupTitle(locale), findsOneWidget);
            expect(
              setupAction(l10n.notificationPromptAllow).hitTestable(),
              findsOneWidget,
            );
            expect(
              setupAction(l10n.notificationPromptDismiss).hitTestable(),
              findsOneWidget,
            );
            expect(
              setupAction(l10n.emailDiscoverabilityExplainerTitle),
              findsOneWidget,
            );
          } finally {
            semantics.dispose();
          }
        },
      );
    }

    testWidgets(
      'Russian portrait at large text keeps setup in the bar without overflow',
      (tester) async {
        await mountRequestsWithSetup(
          tester,
          desk: stubRequestsDesk(
            loadedRequests(needsYou: 1, inProgress: 1, finished: 1),
          ),
          size: const Size(375, 667),
          locale: ru,
          textScale: 1.3,
        );
        final l10n = setupL10n(ru);
        final barContext = tester.element(requestsBar);
        expect(MediaQuery.sizeOf(barContext), const Size(375, 667));
        expect(
          MediaQuery.textScalerOf(barContext).scale(10),
          closeTo(13, 0.001),
        );
        final title = descendantOf(requestsBar, find.text(l10n.myWork));
        expect(title.hitTestable(), findsOneWidget);
        expectSetupCount(2);
        final chip = _expectChipIn(tester, requestsBar);
        expect(
          chip.left,
          greaterThanOrEqualTo(tester.getRect(title).right),
        );
        expect(tester.takeException(), isNull);
        await openSetup(tester);
        expect(setupTitle(ru), findsOneWidget);
        expect(
          setupAction(l10n.notificationPromptAllow).hitTestable(),
          findsOneWidget,
        );
        expect(
          setupAction(l10n.emailDiscoverabilityExplainerTitle),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}

Rect _expectChipIn(WidgetTester tester, Finder home) {
  expect(descendantOf(home, setupChip), findsOneWidget);
  final chip = tester.getRect(setupChip);
  final bounds = tester.getRect(home);
  expect(chip.left, greaterThanOrEqualTo(bounds.left));
  expect(chip.right, lessThanOrEqualTo(bounds.right));
  return chip;
}
