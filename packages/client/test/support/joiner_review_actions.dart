import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'fact_sheet_feedback.dart' show expectPhoneFeedback;

enum ReviewInput { mouse, touch, keyboard }

Future<void> activateReviewAction(
  WidgetTester tester,
  Finder label,
  ReviewInput input,
) async {
  expect(label, findsOneWidget);
  await tester.ensureVisible(label);
  await tester.pump();
  expect(label.hitTestable(), findsOneWidget);
  if (input == ReviewInput.keyboard) {
    // Begin traversal in the review, not the underlying tab shell. Profile
    // and dialog actions must stay in their own focus scopes.
    final review = tester
        .element(label)
        .findAncestorWidgetOfExactType<JoinerReviewScreen>();
    if (review != null) {
      final scaffold = find.descendant(
        of: find.byType(JoinerReviewScreen),
        matching: find.byType(Scaffold),
      );
      Focus.of(tester.element(scaffold)).requestFocus();
      await tester.pump();
    }
    final focus = Focus.of(tester.element(label));
    for (var i = 0; i < 8 && !focus.hasFocus; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(focus.hasFocus, isTrue, reason: 'Tab must reach $label');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    await tester.tap(
      label,
      kind: input == ReviewInput.mouse
          ? PointerDeviceKind.mouse
          : PointerDeviceKind.touch,
    );
  }
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> activateRemoval(
  WidgetTester tester,
  L10n l10n,
  ReviewInput input,
) async {
  await activateReviewAction(tester, find.text(l10n.joinerReviewRemove), input);
}

Future<void> decideRemoval(
  WidgetTester tester,
  ReviewInput input, {
  required bool confirm,
}) async {
  final dialog = find.byType(TenturaConfirmDialog);
  expect(dialog, findsOneWidget);
  final action = find.descendant(
    of: dialog,
    matching: find.byType(confirm ? FilledButton : TextButton),
  );
  await activateReviewAction(
    tester,
    find.descendant(of: action, matching: find.byType(Text)),
    input,
  );
  expect(dialog, findsNothing);
}

void expectRemovalExplanation(
  WidgetTester tester,
  L10n l10n, {
  required bool hasOwners,
  required bool hasPending,
}) {
  final dialog = find.byType(TenturaConfirmDialog);
  expect(dialog, findsOneWidget);
  final body = tester.widget<TenturaConfirmDialog>(dialog).content;
  expect(body, isNotNull);
  expect(body!.trim(), isNot(l10n.joinerReviewRemove));
  // D21: explain the effect on existing links, and on pending proposals
  // when there are any. A repeated title or generic confirmation is not enough.
  final en = l10n.localeName == 'en';
  final copy = body.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  // Allow either word order ("unlink entries" / "entries will be unlinked")
  // but require both the action and what it affects in the same sentence.
  Matcher effect(String action, String subject) {
    const gap = '[^.!?]{0,70}';
    return matches('(?:$action)$gap(?:$subject)|(?:$subject)$gap(?:$action)');
  }

  if (hasOwners) {
    expect(
      copy,
      en
          ? effect(
              'remov|unlink|disconnect|detach|no longer',
              'maps|entries|links|matches',
            )
          : effect(
              'убер|убра|удал|отвяз|разорв|разорван|отсоедин|отключ|исчез|больше не',
              'карт|связ|запис|совпад',
            ),
      reason: 'Explain removal from owners’ maps or unlinking their entries',
    );
  }
  if (hasPending) {
    expect(
      copy,
      en
          ? effect(
              'reject|declin|dismiss',
              'proposal|request|match|is this you|suggestion',
            )
          : effect('отклон|откаж', 'предлож|запрос|совпад|это вы'),
      reason: 'Explain that pending matches will be declined',
    );
  }
  expectPhoneFeedback(tester, body);
}

void expectRemovalSuccess(WidgetTester tester, L10n l10n) {
  expect(find.text(l10n.errorGenericAction), findsNothing);
  final success = RegExp(
    l10n.localeName == 'en'
        ? r'\b(removed|requested|sent|unlinked|marked|done|no longer|disconnected|declined|rejected)\b'
        : 'убран|удален|удалён|отправлен|отмечен|отвязан|разорван|готово|больше не|отклонен|отклонён',
    caseSensitive: false,
  );
  final result = find.textContaining(success).hitTestable();
  expect(
    result,
    findsOneWidget,
    reason: 'A disappearing review is not confirmation of success',
  );
  final message = tester.widget<Text>(result);
  expectPhoneFeedback(tester, message.data ?? message.textSpan!.toPlainText());
}
