import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/ui/test_ids.dart';

final forwardFooterButton = find.byKey(TestIds.key(TestIds.forwardSubmit));
final forwardFormSendButton = find.byKey(
  TestIds.key(TestIds.forwardSendFormSubmit),
);

/// Opens the send form as a person does. On a wide window it already stands
/// beside the list once someone is picked.
Future<void> openForwardSendForm(WidgetTester tester) async {
  if (find.byType(ForwardSendForm).evaluate().isEmpty) {
    await tester.tap(forwardFooterButton);
    await tester.pumpAndSettle();
  }
  expect(find.byType(ForwardSendForm), findsOneWidget);
}

/// Opens the send form and presses its send button.
Future<void> sendFromForwardForm(WidgetTester tester) async {
  await openForwardSendForm(tester);
  await tester.ensureVisible(forwardFormSendButton);
  await tester.tap(forwardFormSendButton);
  await tester.pumpAndSettle();
}

/// Opens the note of [userId] in the open send form.
Future<void> openForwardFormNote(WidgetTester tester, String userId) async {
  final button = find.byKey(ForwardSendForm.noteButtonKey(userId));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}
