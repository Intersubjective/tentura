import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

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
          expect(requestsPageTitle, findsOneWidget);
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

    for (final brightness in Brightness.values) {
      testWidgets(
        '390px ${brightness.name}: a short Requests summary shares one line with the trailing setup chip',
        (tester) async {
          await mountRequestsWithSetup(
            tester,
            brightness: brightness,
            desk: stubRequestsDesk(loadedRequests(inProgress: 1)),
          );
          final summary = descendantOf(
            requestsPageTitle,
            find.text(setupL10n(en).myWorkSummaryInProgress(1)),
          );
          expect(summary.hitTestable(), findsOneWidget);
          expect(MediaQuery.sizeOf(tester.element(summary)), requestsPhone);
          expectSetupCount(2);
          final summaryBounds = tester.getRect(summary);
          final chipBounds = _expectChipWithinTitle(tester);
          expect(chipBounds.left, greaterThanOrEqualTo(summaryBounds.right));
          expect(
            chipBounds.center.dy,
            closeTo(summaryBounds.center.dy, 2),
            reason: 'Same row, not just overlapping vertical bounds',
          );
        },
      );

      testWidgets(
        '390px ${brightness.name}: a long Requests summary puts the setup chip on a new line inside the title',
        (tester) async {
          await mountRequestsWithSetup(
            tester,
            brightness: brightness,
            locale: ru,
            desk: stubRequestsDesk(
              loadedRequests(needsYou: 1, inProgress: 1, finished: 1),
            ),
          );
          final l10n = setupL10n(ru);
          final summary = descendantOf(
            requestsPageTitle,
            find.text(
              [
                l10n.myWorkSummaryNeedsYou(1),
                l10n.myWorkSummaryInProgress(1),
                l10n.myWorkSummaryFinished(1),
              ].join(' · '),
            ),
          );
          expect(summary.hitTestable(), findsOneWidget);
          final context = tester.element(summary);
          expect(MediaQuery.sizeOf(context), requestsPhone);
          expect(MediaQuery.textScalerOf(context).scale(10), 10);
          expectSetupCount(2);
          final chip = _expectChipWithinTitle(tester);
          final summaryWidth = tester
              .renderObject<RenderParagraph>(summary)
              .getMaxIntrinsicWidth(double.infinity);
          expect(
            summaryWidth + chip.width,
            greaterThan(tester.getSize(requestsPageTitle).width),
            reason: 'The full summary and chip cannot fit side by side',
          );
          expect(
            chip.top,
            greaterThanOrEqualTo(tester.getRect(summary).bottom),
          );
          expect(
            chip.bottom,
            lessThanOrEqualTo(tester.getRect(requestsChipRow).top),
          );
          expect(tester.takeException(), isNull);
        },
      );

      for (final (size, compact) in [
        (requestsPhone, true),
        (requestsDesktop, false),
      ]) {
        final surface = compact ? 'phone' : 'desktop';
        testWidgets(
          '$surface ${brightness.name}: setup belongs to the title before filters, even in an empty filter',
          (tester) async {
            await mountRequestsWithSetup(
              tester,
              size: size,
              brightness: brightness,
            );
            void expectTitlePlacement() {
              expectSetupCount(2);
              final chip = _expectChipWithinTitle(tester);
              final title = tester.getRect(requestsPageTitle);
              expect(
                chip.bottom,
                lessThanOrEqualTo(tester.getTopLeft(requestsChipRow).dy),
              );
              if (!compact) {
                expect(
                  chip.right,
                  closeTo(title.right, 1),
                  reason:
                      'The desktop chip ends at the trailing edge of the title area',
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
      'Russian portrait at large text wraps setup below the summary without overflow',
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
        final titleContext = tester.element(requestsPageTitle);
        expect(MediaQuery.sizeOf(titleContext), const Size(375, 667));
        expect(
          MediaQuery.textScalerOf(titleContext).scale(10),
          closeTo(13, 0.001),
        );
        final summary = descendantOf(
          requestsPageTitle,
          find.textContaining(l10n.myWorkSummaryInProgress(1)),
        );
        expect(summary, findsOneWidget);
        expectSetupCount(2);
        final chip = _expectChipWithinTitle(tester);
        expect(
          chip.top,
          greaterThanOrEqualTo(tester.getRect(summary).bottom),
        );
        expect(
          chip.bottom,
          lessThanOrEqualTo(tester.getRect(requestsChipRow).top),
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

Rect _expectChipWithinTitle(WidgetTester tester) {
  expect(descendantOf(requestsPageTitle, setupChip), findsOneWidget);
  final chip = tester.getRect(setupChip);
  final title = tester.getRect(requestsPageTitle);
  expect(chip.left, greaterThanOrEqualTo(title.left));
  expect(chip.right, lessThanOrEqualTo(title.right));
  return chip;
}
