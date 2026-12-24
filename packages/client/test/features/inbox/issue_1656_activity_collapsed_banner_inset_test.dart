import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_pane.dart';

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
  );
}

void main() {
  testWidgets(
    'Refs #1656: pinned setup prompt matches feed keyline N=1 ru 375',
    (tester) async {
      await _pumpCollapsedBanner(tester, count: 1);
      final pin = find.byType(InviteAcceptedReceiptCard);
      expect(pin, findsOneWidget);
      final pinRect = tester.getRect(pin);
      final tt = tester.element(pin).tt;
      expect(pinRect.left, closeTo(tt.listRowPadding.left, 3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Refs #1656: collapsed setup banner matches feed keyline N=20 ru 375',
    (tester) async {
      await _pumpCollapsedBanner(tester, count: 20);
      final row = find.byType(UpdatesCollapsedInvitePromptRow);
      expect(row, findsOneWidget);
      final rowRect = tester.getRect(row);
      final tt = tester.element(row).tt;
      final surface = MediaQuery.sizeOf(tester.element(row));
      expect(rowRect.left, closeTo(tt.listRowPadding.left, 3));
      expect(
        rowRect.right,
        closeTo(surface.width - tt.listRowPadding.right, 3),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
