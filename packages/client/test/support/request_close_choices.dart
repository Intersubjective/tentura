import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show CheckedState, SemanticsAction, Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/exception/server_error_copy.dart';
import 'package:tentura/ui/test_ids.dart';

import '../features/my_work/my_work_offer_wire_support.dart';
import 'a11y_focus.dart';
import 'request_close_wire.dart';

Finder get choice => find.byType(Checkbox);

// Match the English translation of the RU label without prescribing the new
// getter's name or the translator's wording.
String successLabel(Locale locale) {
  if (locale == ru) return 'Получилось';
  Map<String, dynamic> strings(Locale language) =>
      jsonDecode(
            File('l10n/app_${language.languageCode}.arb').readAsStringSync(),
          )
          as Map<String, dynamic>;
  final keys = strings(
    ru,
  ).entries.where((e) => e.value == 'Получилось').map((e) => e.key);
  expect(keys, isNotEmpty, reason: 'Localize the success checkbox');
  final label = strings(en)[keys.first] as String;
  expect(label, matches(RegExp('[A-Za-z]')));
  return label;
}

void expectChoice(WidgetTester tester, bool checked, [Locale locale = ru]) {
  expect(choice, findsOneWidget);
  expect(find.text(successLabel(locale), findRichText: true), findsOneWidget);
  expect(tester.widget<Checkbox>(choice).value, checked);
}

Future<void> chooseResult(WidgetTester tester, int taps) async {
  expectChoice(tester, false);
  for (var i = 1; i <= taps; i++) {
    await activate(tester, choice);
    expectChoice(tester, i.isOdd);
  }
}

void expectNoChoice() {
  expect(choice, findsNothing);
  expect(find.text('Получилось', findRichText: true), findsNothing);
}

/// Check the visible disclosure itself, not words elsewhere in the branch
/// preview or evidence rows. Leave inflections and sentence order free.
Finder disclosure(Locale locale, {required bool card, required bool review}) {
  final russian = locale == ru;
  final concepts = russian
      ? [
          'если|отмет|при выборе|постав|галоч|выбер|выбор',
          'результат|итог(?!ов|и)|успех|получил|успеш|исход',
          'имена|имён|имен|имя',
          'разреш|доступные|доступных|допустим|можно|публичн|соглас|открыт|позвол|не скрыт|не скрыв',
          'приня|одобр|подтвержд',
          'помощ|помог|помож',
          'увид|видн|покаж|показан|доступн',
          'все|кажд|любо',
          'чит|доступ|видит|просматрив|видеть',
          'запрос',
          if (!review || card) 'закр',
          if (!card && review)
            'подведени|проверк|итогов|подводим|подведут итоги|подведены итоги',
          if (!card && !review) 'сразу|сейчас|немедлен|как только',
          if (review || card)
            'после|когда|заверш|закон|по окончан|закро|по итогам|по закрытии|как только|по завершении',
        ]
      : [
          'if |tick|check(ed|ing)|mark|select|choos|opt in|confirm|enable|turn on|check this',
          'result|outcome|success|worked',
          'names?',
          'permi|allow|public|consent|agreed|shareable|can be shown|can share|may be shown|approved|authori|chosen|chose to share',
          'accept|approv',
          'help',
          'see|show|visible|appear|display|view|learn',
          'every|any|all',
          'read|access|view|can see|who see',
          'request',
          if (!review || card) 'clos',
          if (!card && review) 'final check|review|wrap.up',
          if (!card && !review) 'now|immediat|right away|as soon',
          if (review || card) 'after|once|when|end|complet|finish',
        ];
  final result = find.byWidgetPredicate(
    (widget) {
      if (widget is! RichText) return false;
      final text = widget.text.toPlainText().toLowerCase();
      return concepts.every((pattern) => text.contains(RegExp(pattern)));
    },
    description:
        '${locale.languageCode} disclosure of result, permitted accepted-helper names, audience and timing',
  );
  expect(result, findsOneWidget);
  final text = (result.evaluate().single.widget as RichText).text
      .toPlainText()
      .toLowerCase();
  if (card || review) {
    expect(
      text,
      isNot(
        matches(
          RegExp(
            'при запуске|после начала|как только начн|when .*starts|once .*begins|at the start|during the final check',
          ),
        ),
      ),
    );
  }
  if (card) {
    expect(
      text,
      isNot(
        matches(
          RegExp(
            'проверк|подведени|final check|review|сейчас|закроется сразу|closes now|closes immediately',
          ),
        ),
      ),
    );
  }
  return result;
}

Future<void> _tabTo(WidgetTester tester, String label) async {
  for (var i = 0; i < 12; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    if (focusedSemanticsNodes().any((node) => node.label.contains(label))) {
      return;
    }
  }
  fail('Tab did not reach $label');
}

void closeChoices({required bool card}) {
  CloseWire wire(WidgetTester tester, [Locale locale = ru]) =>
      CloseWire(tester, card: card, locale: locale);
  for (final taps in [0, 1, 2]) {
    final action = ['untouched', 'checked', 'checked then cleared'][taps];
    testWidgets('$action sends one explicit result choice to V2', (
      tester,
    ) async {
      final w = wire(tester);
      await w.mount();
      await w.open();
      if (taps > 0) await chooseResult(tester, taps);
      await activate(tester, confirmClose);
      w.expectCloses([taps.isOdd]);
    });
  }
  for (final dismissal in [
    'dismiss button',
    if (card) 'Escape' else 'Not now',
  ]) {
    testWidgets('$dismissal discards the check without a mutation', (
      tester,
    ) async {
      final w = wire(tester);
      final review = dismissal == 'Not now';
      await w.mount(review: review);
      await w.open();
      await chooseResult(tester, 1);
      if (dismissal == 'Escape') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      } else {
        await activate(
          tester,
          find.text(
            card
                ? w.l10n.buttonCancel
                : review
                ? w.l10n.beaconCloseSheetActionNotNow
                : w.l10n.beaconCloseSheetActionKeepActive,
          ),
        );
      }
      expect(confirmClose, findsNothing);
      w.expectCloses([]);
      await w.open();
      expectChoice(tester, false);
      w.expectCloses([]);
    });
  }
  testWidgets('rapid confirmation while waiting sends one close', (
    tester,
  ) async {
    final w = wire(tester);
    await w.mount();
    await w.open();
    await tester.ensureVisible(confirmClose);
    await tester.pumpAndSettle();
    final gate = w.hold = Completer<void>();
    final point = tester.getCenter(confirmClose.hitTestable());
    await tester.tapAt(point);
    await tester.tapAt(point);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(confirmClose, findsNothing);
    expect(w.variables('BeaconClose'), hasLength(1));
    if (!card) {
      expect(w.detail.state.isLoading, isTrue);
      await w.detail
          .closeBeacon(expectedRequiresReviewWindow: false)
          .timeout(const Duration(seconds: 2));
      await tester.pump();
      expect(w.variables('BeaconClose'), hasLength(1));
    }
    gate.complete();
    await tester.pumpAndSettle();
    w.expectCloses([false]);
  });
  for (final checked in [true, false]) {
    testWidgets(
      'failed close retains ${checked ? 'checked' : 'unchecked'} on retry',
      (tester) async {
        final w = wire(tester)..rejectNext = true;
        await w.mount();
        await w.open();
        if (checked) await chooseResult(tester, 1);
        await activate(tester, confirmClose);
        expect(confirmClose, findsNothing);
        expect(
          find
              .textContaining(
                card
                    ? w.closeError['message'] as String
                    : serverErrorCopyFor(kStaleBeaconStatusCode)!.ru,
                findRichText: true,
              )
              .hitTestable(),
          findsOneWidget,
        );
        if (!card) expect(w.detail.state.beacon.status, BeaconStatus.open);
        expect(w.variables('BeaconClose'), hasLength(1));
        await w.open();
        expectChoice(tester, checked);
        await activate(tester, confirmClose);
        w.expectCloses([checked, checked]);
      },
    );
  }
  for (final leave in [false, true]) {
    testWidgets(
      '${leave ? "Leaving" : "Cancelling"} a failed retry clears the previous result choice',
      (tester) async {
        final w = wire(tester)..rejectNext = true;
        await w.mount();
        await w.open();
        await chooseResult(tester, 1);
        await activate(tester, confirmClose);
        w.expectCloses([true]);
        if (leave) {
          await expectAuthorChoice(tester, card: card);
        } else {
          await w.open();
          expectChoice(tester, true);
          await activate(
            tester,
            find.text(
              card
                  ? w.l10n.buttonCancel
                  : w.l10n.beaconCloseSheetActionKeepActive,
            ),
          );
          await w.open();
          expectChoice(tester, false);
        }
        w.expectCloses([true]);
      },
    );
  }
  for (final locale in [ru, en]) {
    testWidgets(
      '${locale.languageCode} explains who sees the result and when, with or without accepted helpers',
      (tester) async {
        final disclosures = <String>[];
        for (final review in [false, true]) {
          if (review) await tester.pumpWidget(const SizedBox.shrink());
          final w = wire(tester, locale);
          await w.mount(review: review);
          await w.open();
          if (!card) {
            final l = w.l10n;
            for (final line in [
              l.beaconCloseSheetEvidenceNoOpenBlocker,
              if (review) ...[
                l.beaconCloseSheetReadyReviewTitle,
                l.beaconCloseSheetReadyReviewBody,
                l.beaconCloseSheetBranchWrappingUp,
                l.beaconCloseSheetEvidenceEnoughHelp,
                l.beaconCloseSheetEvidenceUsefulOrDone,
                l.beaconCloseSheetActionNotNow,
              ] else ...[
                l.beaconCloseSheetPrematureTitle,
                l.beaconCloseSheetPrematureBody,
                l.beaconCloseSheetBranchClosedImmediate,
                l.beaconCloseSheetEvidenceEnoughHelpMissing,
                l.beaconCloseSheetEvidenceUsefulOrDoneMissing,
                l.beaconCloseSheetActionKeepActive,
              ],
            ]) {
              expect(find.text(line), findsOneWidget);
            }
            expect(
              find.descendant(
                of: confirmClose,
                matching: find.text(
                  review
                      ? l.beaconCloseSheetActionStartFinalCheck
                      : l.beaconCloseSheetActionCloseAnyway,
                ),
              ),
              findsOneWidget,
            );
          }
          expectChoice(tester, false, locale);
          final copy = disclosure(locale, card: card, review: review);
          disclosures.add(tester.widget<RichText>(copy).text.toPlainText());
        }
        expect(
          disclosures.last,
          card ? equals(disclosures.first) : isNot(disclosures.first),
        );
      },
    );
    testWidgets(
      '${locale.languageCode} Tab and Space operate a labelled checkbox and reach confirm',
      (tester) async {
        final w = wire(tester, locale);
        await w.mount();
        await w.open();
        expectChoice(tester, false, locale);
        final label = successLabel(locale);
        void spoken(bool checked) {
          final nodes = find.semantics
              .byPredicate(
                (node) =>
                    !node.isMergedIntoParent &&
                    node.getSemanticsData().flagsCollection.isChecked !=
                        CheckedState.none,
              )
              .evaluate();
          expect(nodes, hasLength(1));
          final data = nodes.single.getSemanticsData();
          expect(data.label, contains(label));
          expect(data.flagsCollection.isToggled, Tristate.none);
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          expect(
            data.flagsCollection.isChecked,
            checked ? CheckedState.isTrue : CheckedState.isFalse,
          );
        }

        spoken(false);
        await _tabTo(tester, label);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expectChoice(tester, true, locale);
        spoken(true);
        expect(focusedSemanticsNodes().single.label, contains(label));
        await _tabTo(
          tester,
          card ? w.l10n.closeBeacon : w.l10n.beaconCloseSheetActionCloseAnyway,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        w.expectCloses([true]);
      },
    );
  }
  for (final review in [false, if (!card) true]) {
    for (final size in [const Size(375, 667), wide]) {
      testWidgets(
        'RU ${size.width.toInt()}px ${review ? "final check" : "close"} enlarged copy is readable and actions remain tappable',
        (tester) async {
          final w = wire(tester);
          await w.mount(size: size, scale: 1.3, review: review);
          await w.open();
          expect(tester.takeException(), isNull);
          expectChoice(tester, false);
          for (final text in [
            find.text('Получилось', findRichText: true),
            disclosure(ru, card: card, review: review),
          ]) {
            await tester.ensureVisible(text);
            await tester.pumpAndSettle();
            final paragraph = tester.renderObject<RenderParagraph>(text);
            expect(paragraph.didExceedMaxLines, isFalse);
            expect(tester.getRect(text).left, greaterThanOrEqualTo(0));
            expect(tester.getRect(text).right, lessThanOrEqualTo(size.width));
            expect(text.hitTestable(), findsOneWidget);
          }
          await activate(tester, choice);
          expectChoice(tester, true);
          await activate(tester, confirmClose);
          expect(tester.takeException(), isNull);
          w.expectCloses([true]);
        },
      );
    }
  }
  testWidgets('only an author gets Close and its result choice', (
    tester,
  ) async {
    final viewer = wire(tester);
    await viewer.mount(author: false);
    for (final action in ['wrapUpForReview', 'sumUp', 'closeNow']) {
      expect(
        find.byKey(TestIds.key(TestIds.beaconHudAuthorAction(action))),
        findsNothing,
      );
    }
    for (final menuOpen in [false, true]) {
      if (menuOpen) await activate(tester, overflow);
      expect(find.text(viewer.l10n.requestCloseAction), findsNothing);
      expect(find.text(viewer.l10n.closeBeacon), findsNothing);
      expectNoChoice();
    }
    for (final id in [
      TestIds.beaconOverflowClose,
      TestIds.beaconOverflowCloseNow,
    ]) {
      expect(find.byKey(TestIds.key(id)), findsNothing);
    }
    await expectAuthorChoice(tester, card: card);
  });
  testWidgets('only closing, not cancelling a Request, offers a result', (
    tester,
  ) async {
    final w = wire(tester);
    await w.mount();
    if (card) {
      await activate(tester, overflow);
      await activate(tester, find.text(w.l10n.cancelBeacon));
    } else {
      await w.statusRow('cancelled');
      expect(find.text(w.l10n.beaconStatusCancelTitle), findsOneWidget);
      expectNoChoice();
      await activate(tester, find.text(w.l10n.beaconStatusCancelConfirm));
    }
    expectNoChoice();
    expect(w.variables('BeaconCancel'), [
      {'id': offerDeskId},
    ]);
    w.expectCloses([]);
    await expectAuthorChoice(tester, card: card);
  });
  for (final source in card ? ['card'] : ['HUD', 'status']) {
    testWidgets(
      '$source Finish now sends just ID and epoch, unlike initial Close',
      (tester) async {
        final w = wire(tester);
        await w.mount(finishing: true);
        if (source == 'status') {
          await w.statusRow('closed');
        } else {
          await activate(
            tester,
            find.byKey(
              TestIds.key(
                card
                    ? TestIds.myWorkCloseNow(offerDeskId)
                    : TestIds.beaconHudAuthorAction('closeNow'),
              ),
            ),
          );
        }
        expect(find.text(w.l10n.beaconReviewCloseNowBody), findsOneWidget);
        expectNoChoice();
        await activate(
          tester,
          find.text(w.l10n.beaconHudConfirmCloseNowAction).hitTestable(),
        );
        expect(w.variables('BeaconCloseNow'), [
          {'beaconId': offerDeskId, 'expectedEpoch': 7},
        ]);
        w.expectCloses([]);
        await expectAuthorChoice(tester, card: card);
      },
    );
  }
}

Future<void> expectAuthorChoice(
  WidgetTester tester, {
  required bool card,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  final author = CloseWire(tester, card: card);
  await author.mount();
  await author.open();
  expectChoice(tester, false);
}
