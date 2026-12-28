import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/features/capability/ui/widget/capability_requirement_tags.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_title.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_create/ui/dialog/beacon_send_confirmation_dialog.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../test/support/cover_choices.dart';
import 'support/beacon_cover_list_identity_finder.dart';
import 'support/e2e_test_helpers.dart';

/// Web coverage for the resolved request identity (plan §9.6).
///
/// Choose a cover, then reset it before publishing. The author sees a neutral
/// cover on My Desk and the recipient sees no requirement tags on detail.
///
/// Not driven here, because the app exposes no seam for it: attaching photos
/// goes through `image_picker`, which opens a browser file dialog no widget test
/// can answer, so staged-photo cover marking, cover crop/replacement, a failed
/// stage with retry, and cover deletion are owned by
/// `test/features/beacon_create/beacon_create_case_test.dart` (staging,
/// reconciliation, partial-failure retry) and
/// `test/features/beacon_create/image_tab_cover_test.dart` (cover marking and
/// removal). An unreadable request's presentation needs a third
/// non-participant account the QA bootstrap does not create; it is owned by
/// `test/ui/widget/beacon_identity_tile_test.dart`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the resolved request identity is the same on every surface', (
    tester,
  ) async {
    await launchApp(app.main);
    await pumpSettleBounded(tester);

    final fixture = await bootstrapFixture(runId: uniqueRunId('beacon-cover'));
    final title = uniqueRequestTitle('IT cover');

    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await goToPath(tester, kPathBeaconNew);

    final titleField = find.byKey(TestIds.key(TestIds.requestTitle));
    await pumpUntilVisible(tester, titleField);
    await tester.enterText(titleField, title);
    await tester.enterText(
      find.byKey(TestIds.key(TestIds.requestDescription)),
      'Integration test cover request for $title',
    );
    syncBeaconCreateDraftFields(
      tester,
      title: title,
      description: 'Integration test cover request for $title',
    );
    await pumpSettleBounded(tester);

    final l10n = L10n.of(tester.element(titleField))!;
    final row = find.byKey(const Key('BeaconCreate.CoverRow'));
    await tester.ensureVisible(row);
    await tapAndSettle(tester, row);
    final opener = find.byKey(const Key('BeaconCover.SourceSymbol'));
    await pumpUntilVisible(tester, opener);
    final preview = find.byKey(const Key('BeaconCover.Preview'));
    expect(beaconCoverIdentityBranch(tester, preview), 'neutral');
    await tapAndSettle(tester, opener);
    await tapAndSettle(tester, spokenButton({l10n.beaconCoverHeart}));
    await tapAndSettle(tester, spokenButton({l10n.beaconCoverGreen}));
    await tapAndSettle(tester, spokenButton({l10n.beaconCoverDone}));
    expect(
      find.descendant(of: preview, matching: find.byIcon(Icons.favorite)),
      findsOneWidget,
    );
    await tapAndSettle(tester, opener);
    expect(isAnnouncedChosen(tester, l10n.beaconCoverHeart), isTrue);
    expect(isAnnouncedChosen(tester, l10n.beaconCoverGreen), isTrue);
    await tapAndSettle(tester, spokenButton({l10n.beaconCoverReset}));
    await tapAndSettle(tester, spokenButton({l10n.beaconCoverDone}));
    expect(beaconCoverIdentityBranch(tester, preview), 'neutral');
    await tapAndSettle(tester, _closeSheet());

    // Publish to the recipient and verify the author's My Desk.
    // Next: Recipients runs async prepare/flush before swapping the step;
    // wait for the recipients chrome (Make live) rather than racing an
    // offstage IndexedStack child (recipients are no longer built early).
    await tapAndSettle(
      tester,
      find.byKey(TestIds.key(TestIds.requestRecipientsTab)),
    );
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.requestMakeLive)),
      timeout: const Duration(seconds: 60),
      label: 'recipients step',
    );
    final selectRecipient = find.byKey(
      TestIds.key(TestIds.forwardRecipientCheckbox(fixture.helperUserId)),
    );
    await pumpUntilVisible(tester, selectRecipient);
    await tapAndSettle(tester, selectRecipient);
    await sendFromForwardPicker(tester);
    await pumpUntilVisible(
      tester,
      find.byType(BeaconSendConfirmationDialog),
      timeout: const Duration(seconds: 60),
      label: 'send confirmation',
    );
    await dismissOkDialogIfPresent(tester);

    await goToPath(tester, kPathMyWork);
    await _expectNeutralListIdentity(tester, title);

    // The recipient sees the forward on Activity (title only); identity is on detail.
    await logout(tester);
    await loginAs(tester, fixture.helperEmail);
    await goToPath(tester, kPathInbox);
    await pumpUntilVisible(tester, findRequestTitle(title));

    await openRequestFromInbox(tester, requestTitle: title);
    await pumpUntilVisible(tester, find.byType(BeaconDetailHeader));
    expect(
      find.descendant(
        of: find.byType(BeaconDetailHeader),
        matching: find.byType(CapabilityRequirementTags),
      ),
      findsNothing,
    );
  });
}

Finder _closeSheet() => find.descendant(
  of: find.byType(TenturaSheetHeader),
  matching: find.byType(TenturaDismissButton),
);

Future<void> _expectNeutralListIdentity(
  WidgetTester tester,
  String title,
) async {
  await pumpUntilVisible(tester, find.text(title));
  await pumpUntil(
    tester,
    () => beaconCoverListIdentityBesideTitle(tester, title) != null,
    label: 'identity glyph beside list title',
  );
  expect(beaconCoverListIdentityBesideTitle(tester, title), 'neutral');
}
