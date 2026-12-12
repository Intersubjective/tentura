import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';
import 'support/reveal_forward_recipient.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Secondary click on a Forward recipient opens Add to tag', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('forward-menu'));
    await loginAs(tester, fixture.authorEmail);
    final requestId = await createPublishedBeacon(
      title: uniqueRequestTitle('Forward recipient menu'),
    );
    await goToDeepLink(tester, '$kPathForwardBeacon/$requestId');
    final recipientId = fixture.helperUserId;
    await revealForwardRecipientCheckbox(tester, recipientId);
    final standardRow = find.byWidgetPredicate(
      (widget) =>
          widget is ForwardRecipientRow &&
          widget.host == ForwardRecipientRowHost.pickerStandard &&
          widget.candidate.id == recipientId,
    );
    final row = find.descendant(
      of: standardRow,
      matching: find.byKey(TestIds.key(TestIds.forwardRecipient(recipientId))),
    );
    await pumpUntilVisible(tester, row.hitTestable());
    final l10n = L10n.of(tester.element(row))!;

    await tester.tap(
      row,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await pumpSettleBounded(tester);

    expect(find.text(l10n.peopleTagsAddToTag).hitTestable(), findsOneWidget);
    expect(find.byType(ProfileViewScreen), findsNothing);
  });
}
