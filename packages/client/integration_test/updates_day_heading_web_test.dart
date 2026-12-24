import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/features/invitation/data/gql/_g/invitation_accept.req.gql.dart';
import 'package:tentura/features/invitation/data/gql/_g/invitation_create.req.gql.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the Updates day label is a heading in the browser accessibility tree',
    (tester) async {
      await launchApp(app.main);
      await pumpSettleBounded(tester);
      final people = await bootstrapWitnessFixture(
        runId: uniqueRunId('updates-day-heading'),
      );
      await logout(tester);
      await loginAs(tester, people.aliceEmail);
      final invitation = await postGraphQlAsUser(
        email: people.aliceEmail,
        restoreEmail: people.aliceEmail,
        request: GInvitationCreateReq((b) => b.vars.addresseeName = 'Bob'),
      );
      final invitationId =
          ((invitation['data'] as Map)['invitationCreate'] as Map)['id']
              as String;
      await postGraphQlAsUser(
        email: people.bobEmail,
        restoreEmail: people.aliceEmail,
        request: GInvitationAcceptReq((b) => b.vars.id = invitationId),
      );
      final id = await createPublishedBeacon(
        title: uniqueRequestTitle('Updates heading'),
      );
      await forwardBeaconTo(beaconId: id, recipientId: people.bobUserId);
      await logout(tester);
      await loginAs(tester, people.bobEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('en');
      await pumpBounded(tester, frames: 12);

      await goToPath(tester, kPathInboxHistory);
      await GetIt.I<AttentionCase>().refresh();
      final receipt = find.byWidgetPredicate(
        (widget) => widget is UpdatesFeedTile && widget.receipt.beaconId == id,
      );
      await pumpUntilVisible(tester, receipt);
      final context = tester.element(receipt.first);
      final l10n = L10n.of(context)!;
      final at = tester
          .widget<UpdatesFeedTile>(receipt.first)
          .receipt
          .createdAt
          .toLocal();
      final now = DateTime.now();
      final label =
          (DateUtils.isSameDay(now, at)
                  ? l10n.beaconRoomDateToday
                  : l10n.beaconRoomDateYesterday)
              .toUpperCase();
      final title = find.text(label);
      expect(title, findsOneWidget);
      await pumpBounded(tester, frames: 20);
      final node = tester.getSemantics(title);
      final element = web.document.getElementById(
        'flt-semantic-node-${node.id}',
      );
      expect(
        element,
        isNotNull,
        reason: 'the visible day label has a browser semantics element',
      );
      final role = element!.getAttribute('role');
      final nativeHeading = RegExp(r'^H[1-6]$').hasMatch(element.tagName);
      expect(
        (
          isHeader: node.getSemanticsData().flagsCollection.isHeader,
          hasHeadingRole: role == 'heading' || (role == null && nativeHeading),
          label:
              element.getAttribute('aria-label') ?? element.textContent?.trim(),
        ),
        (isHeader: true, hasHeadingRole: true, label: label),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
