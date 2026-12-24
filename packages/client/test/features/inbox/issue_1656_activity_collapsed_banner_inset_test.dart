import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';

import '../../support/phone_surface.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _joiners = ['Lena Smit', 'Luca Dias'];

final class _NamedPromptSetup extends PendingActivityPromptSetup {
  @override
  Future<Profile> fetchProfile(String subjectId) async => Profile(
    id: subjectId,
    displayName: _joiners[int.parse(subjectId.split('-').last)],
  );
}

Future<void> _pumpCollapsedBanner(
  WidgetTester tester, {
  required int count,
}) async {
  await usePhoneSurface(tester);
  final receipts = [
    for (var i = 0; i < count; i++)
      pendingActivityInviteReceipt(
        i,
      ).copyWith(title: _joiners[i % _joiners.length]),
  ];
  final inbox = FakeInboxRepository();
  final attention = ActivityTestAttentionRepo(firstPage: receipts);
  wireActivityOffersV2(inbox: inbox, attention: attention, items: const []);
  final setup = _NamedPromptSetup();
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(setup);
  addTearDown(() => GetIt.I.unregister<InviteAcceptedSetupPort>());
  final boot = await bootActivityStream(
    inboxRepo: inbox,
    attentionRepo: attention,
    setup: setup,
  );
  addTearDown(boot.dispose);
  final prompts = await setup.fetchPrompts({
    for (final receipt in receipts) receipt.actorUserId!,
  });
  for (final entry in prompts.entries) {
    boot.stream.applyKnownPrompt(entry.key, entry.value);
  }
  await pumpActivityStream(
    tester,
    boot: boot,
    logicalSize: kPhoneSurface,
    locale: const Locale('ru'),
    // The screen's own horizontal padding, as in InboxScreen.
    body: Builder(
      builder: (context) => SafeArea(
        minimum: EdgeInsets.symmetric(horizontal: context.tt.screenHPadding),
        child: const TenturaContentColumn(child: ActivityStreamView()),
      ),
    ),
  );
}

void main() {
  for (final (count, matching) in [
    (1, InviteAcceptedReceiptCard),
    (20, TenturaAttentionSummaryRow),
  ]) {
    testWidgets(
      'Refs #1656: setup prompt shares the section header edges N=$count',
      (tester) async {
        await _pumpCollapsedBanner(tester, count: count);
        final header = tester.getRect(find.byType(TenturaSectionHeader).first);
        // The painted surface, not a padded wrapper around it.
        final prompt = tester.getRect(find.byType(matching));
        expect(prompt.left, header.left);
        expect(prompt.right, header.right);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
