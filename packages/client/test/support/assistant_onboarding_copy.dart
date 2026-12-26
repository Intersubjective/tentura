import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/ui/widget/shell_banner_slot.dart';

const onboardingTitleEn = 'Bring your network to Tentura';
const onboardingPromptEn =
    "Help me bring people into Tentura for something we're already doing. "
    'Use my existing communications to suggest a first group and prepare '
    'personal invitations without sending them. Help me organize the people '
    'I invite and get the work started.';
const onboardingPromptRu =
    'Помоги мне пригласить людей в Тентуру для дела, которым мы уже '
    'занимаемся. По моей переписке предложи первый круг участников и '
    'подготовь личные приглашения без отправки. Помоги организовать тех, '
    'кого я приглашу, и начать совместную работу.';

// Only the approved English title and prompt text are exact copy contracts.
// Find other controls by their user-facing meaning, not their widget class.
/// Home shows the offer after the empty state's main action, which on a phone
/// is below the fold.
Future<void> scrollToHomeOffer(WidgetTester tester, String title) async {
  final offer = find.text(title, findRichText: true);
  // The slot appears once the first load has settled that Home is empty.
  final slot = find.byType(ShellBannerSlot, skipOffstage: false);
  for (var i = 0; i < 100 && slot.evaluate().isEmpty; i++) {
    const step = Duration(milliseconds: 20);
    await tester.pump(step);
    await tester.runAsync(() => Future<void>.delayed(step));
  }
  expect(slot, findsOneWidget, reason: 'Home is empty');
  final page = find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable && widget.axisDirection == AxisDirection.down,
  );
  await tester.scrollUntilVisible(offer, 100, scrollable: page.first);
  await tester.pump(const Duration(milliseconds: 300));
}

Finder onboardingResume({bool ru = false}) => _localizedControl(
  ru
      ? r'^(?:(?:продолжить|вернуться к).*(?:настрой|ассистент)|.{0,30}(?:сеть|людей|круг|связи).{0,15}тентур.{0,4})$'
      : r'^(?:resume\b.*(?:onboarding|setup|assistant)|bring your network to tentura)$',
);

Finder onboardingLater({bool ru = false}) =>
    _localizedControl(ru ? r'^(позже|не сейчас)$' : r'^(later|not now)$');

Finder onboardingCopyPrompt({bool ru = false}) => _localizedControl(
  ru
      ? '^скопировать (запрос|промпт|подсказку|текст|в буфер)'
      : r'^copy (prompt|to clipboard)$',
);

Finder onboardingManualSetup({bool ru = false}) => _localizedControl(
  ru
      ? r'^(настроить вручную|вручную|без ассистента|добавить людей вручную)$'
      : r'^(manual setup|set up manually|continue without an assistant|add people manually)$',
);

Finder _localizedControl(String pattern) => find.textContaining(
  RegExp(pattern, caseSensitive: false, unicode: true),
  findRichText: true,
);

Finder onboardingUnsupportedAssistant({bool ru = false}) => _localizedControl(
  ru
      ? '(моего (?:помощника|ассистента) нет в списке|другой (?:ассистент|помощник))'
      : "(my assistant (isn['’]t|is not) listed|other assistant)",
);

Finder onboardingConnectionClaim({bool ru = false}) => _localizedControl(
  ru
      ? '(уже подключ[её]н|успешно подключ[её]н|подключение выполнено)'
      : '(already connected|connection successful|successfully connected)',
);

Finder onboardingCopiedConfirmation({bool ru = false}) =>
    _localizedControl(ru ? 'скопирован' : r'\bcopied\b');

// The fallback must explain the next steps, not merely leave always-visible
// copy/manual buttons unchanged after choosing an unsupported assistant.
Finder onboardingFallbackGuidance({bool ru = false}) => _localizedControl(
  ru
      ? r'копир[\s\S]*вручную|вручную[\s\S]*копир'
      : r'\bcopy\b[\s\S]*\bmanual(?:ly)?\b|\bmanual(?:ly)?\b[\s\S]*\bcopy\b',
);

Finder onboardingClose({required bool ru}) {
  final label = RegExp(
    ru ? '^(закрыть|скрыть)' : '^(close|dismiss)',
    caseSensitive: false,
  );
  return find.byWidgetPredicate(
    (widget) => switch (widget) {
      IconButton(:final tooltip) => tooltip != null && label.hasMatch(tooltip),
      _ => false,
    },
    description: 'the banner close or dismiss control',
  );
}
