import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/activity_stream_row_fixtures.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

/// Supplies the name of the accepted invite's existing account without
/// creating a separate setup prompt in the pinned zone.
final class _StreamJoinerSetup extends PendingActivityPromptSetup {
  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {};

  @override
  Future<Profile> fetchProfile(String subjectId) async => activityJoiner;
}

Finder _receiptRow(String id) =>
    find.bySemanticsIdentifier(TestIds.updatesReceipt(id));

/// Renders the three affected row kinds together and checks that none is
/// clipped, offscreen, or missing its redesigned content at this size.
Future<void> expectActivityRowsFit(
  WidgetTester tester, {
  required Size size,
  required ThemeMode theme,
  String language = 'en',
  double scale = 1,
}) async {
  final now = DateTime.now();
  final optional = activityOfferReceipt(
    createdAt: now,
    withPhoto: true,
  );
  final pending = activityOfferReceipt(
    createdAt: now.subtract(const Duration(minutes: 1)),
    pending: true,
  );
  final invite = activityInviteReceipt(
    now.subtract(const Duration(minutes: 2)),
  );
  final inbox = FakeInboxRepository();
  final repo = ActivityTestAttentionRepo(
    firstPage: [optional, pending, invite],
  );
  wireActivityOffersV2(inbox: inbox, attention: repo, items: const []);
  final setup = _StreamJoinerSetup();
  final boot = await bootActivityStream(
    inboxRepo: inbox,
    attentionRepo: repo,
    setup: setup,
  );
  addTearDown(boot.dispose);
  GetIt.I.registerSingleton<InviteAcceptedSetupPort>(setup);
  addTearDown(() => GetIt.I.unregister<InviteAcceptedSetupPort>());
  await pumpActivityStream(
    tester,
    boot: boot,
    logicalSize: size,
    themeMode: theme,
    locale: Locale(language),
    textScale: scale,
  );

  final update = _receiptRow(optional.id);
  final decision = _receiptRow(pending.id);
  final joined = find.byType(InviteAcceptedReceiptCard);
  for (final row in [update, decision, joined]) {
    expect(row, findsOneWidget);
    expect(tester.getRect(row).bottom, lessThanOrEqualTo(size.height));
  }
  final context = tester.element(update);
  expect(MediaQuery.sizeOf(context), size);
  expect(
    MediaQuery.textScalerOf(context).scale(10),
    closeTo(scale * 10, 0.001),
  );
  expect(
    Theme.of(context).brightness,
    theme == ThemeMode.dark ? Brightness.dark : Brightness.light,
  );
  expect(Localizations.localeOf(context).languageCode, language);
  expect(tester.takeException(), isNull);

  expect(
    find.descendant(of: update, matching: find.byType(TenturaPhoto)),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: update,
      matching: find.byType(TenturaDismissButton),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: decision,
      matching: activityWaitingText(language),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: decision,
      matching: find.byIcon(Icons.chevron_right),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: joined,
      matching: find.text(
        language == 'ru'
            ? 'Lena Smit принял(а) приглашение'
            : 'Lena Smit accepted your invite',
      ),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: joined,
      matching: activityConnectedText(language),
    ),
    findsOneWidget,
  );
}
