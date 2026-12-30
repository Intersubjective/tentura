import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_state.dart';
import 'package:tentura/features/inbox/ui/widget/activity_for_you_header_count.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart' show GetIt;
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/count_badge_expectations.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

void main() {
  // Exercise the existing public Activity surface rather than assuming a new
  // signature for the pure helper: the count must reflect what is rendered.
  group('For you visible entry counts', () {
    for (final (description, offers, joiners, hasMore, count) in const [
      ('one offer and three setup receipts count as four', 1, 3, false, '4'),
      ('one offer and one pinned setup receipt count as two', 1, 1, false, '2'),
      ('five joiners count as five pinned receipts', 0, 5, false, '5'),
      (
        'keeps the aggregate with several setup receipts on a partial page',
        1,
        3,
        true,
        '25',
      ),
      (
        'keeps the aggregate with a pinned setup receipt on a partial page',
        1,
        1,
        true,
        '25',
      ),
    ]) {
      for (final themeMode in [ThemeMode.light, ThemeMode.dark]) {
        testWidgets(
          'Unread marker: $description with a neutral header in ${themeMode.name}',
          (tester) async {
            final inbox = FakeInboxRepository();
            final repo = ActivityTestAttentionRepo(
              firstPage: [
                for (var i = 0; i < joiners; i++)
                  pendingActivityInviteReceipt(i),
              ],
            );
            wireActivityOffersV2(
              inbox: inbox,
              attention: repo,
              items: [
                for (var i = 0; i < offers; i++) activityTestOffer('offer-$i'),
              ],
              nextCursor: hasMore ? 'next-offers' : null,
              totalCount: hasMore ? 25 : offers,
            );
            final setup = PendingActivityPromptSetup();
            GetIt.I.registerSingleton<InviteAcceptedSetupPort>(setup);
            addTearDown(() => GetIt.I.unregister<InviteAcceptedSetupPort>());
            final boot = await bootActivityStream(
              inboxRepo: inbox,
              attentionRepo: repo,
              setup: setup,
            );
            addTearDown(boot.dispose);
            await pumpActivityStream(
              tester,
              boot: boot,
              themeMode: themeMode,
              logicalSize: const Size(800, 900),
            );

            expect(find.byType(RequestAttentionCard), findsNWidgets(offers));
            // Every joiner has a pinned card of their own; the list is lazy, so
            // only the first is certainly built.
            expect(
              find.descendant(
                of: find.byKey(
                  TestIds.key(TestIds.activityPromptPin('prompt-batch-0')),
                ),
                matching: find.byType(InviteAcceptedReceiptCard),
              ),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            final header = find.bySemanticsIdentifier(
              TestIds.activityForYouHeader,
            );
            expect(header, findsOneWidget);
            final badge = find.descendant(
              of: header,
              matching: find.byType(TenturaCountBadge),
            );
            final tokens = tester.element(header).tt;
            expectCountBadge(
              tester,
              badge: badge,
              count: count,
              background: tokens.neutralCounter,
              foreground: tokens.onNeutralCounter,
            );
            expect(
              find.descendant(of: header, matching: find.text('For you')),
              findsOneWidget,
            );
          },
        );
      }
    }
  });

  const base = ActivityOffersState();

  test('no aggregate when pinned list is empty and fully loaded', () {
    expect(
      activityForYouHeaderCount(
        offersState: base.copyWith(totalCount: 1, hasMore: false),
        visiblePinnedCount: 0,
      ),
      isNull,
    );
  });

  test('matches visible cards when fully loaded', () {
    expect(
      activityForYouHeaderCount(
        offersState: base.copyWith(totalCount: 99, hasMore: false),
        visiblePinnedCount: 2,
      ),
      2,
    );
  });

  test('keeps server aggregate while another page exists', () {
    expect(
      activityForYouHeaderCount(
        offersState: base.copyWith(totalCount: 25, hasMore: true),
        visiblePinnedCount: 20,
      ),
      25,
    );
  });

  test('includes exiting motion cards in visible count', () {
    expect(
      activityForYouHeaderCount(
        offersState: base.copyWith(totalCount: 0, hasMore: false),
        visiblePinnedCount: 1,
      ),
      1,
    );
  });

  group('activityForYouPinnedZoneHasRows (#1068)', () {
    const zoneInput = (
      offersState: base,
      visiblePinnedCount: 0,
      pinnedPromptRows: false,
    );

    test('false when the pinned zone is empty', () {
      expect(
        activityForYouPinnedZoneHasRows(
          offersState: zoneInput.offersState,
          visiblePinnedCount: zoneInput.visiblePinnedCount,
          pinnedPromptRows: zoneInput.pinnedPromptRows,
        ),
        isFalse,
      );
    });

    test('true for visible offers', () {
      expect(
        activityForYouPinnedZoneHasRows(
          offersState: zoneInput.offersState,
          visiblePinnedCount: 1,
          pinnedPromptRows: false,
        ),
        isTrue,
      );
    });

    test('true while an offer is animating out', () {
      expect(
        activityForYouPinnedZoneHasRows(
          offersState: zoneInput.offersState.copyWith(items: []),
          visiblePinnedCount: 1,
          pinnedPromptRows: false,
        ),
        isTrue,
        reason: 'exitingOffers still count as pinned-zone rows',
      );
    });

    test(
      'true for pinned prompts, load failure, or unseen pages',
      () {
        expect(
          activityForYouPinnedZoneHasRows(
            offersState: zoneInput.offersState,
            visiblePinnedCount: 0,
            pinnedPromptRows: true,
          ),
          isTrue,
        );
        expect(
          activityForYouPinnedZoneHasRows(
            offersState: zoneInput.offersState.copyWith(pageLoadFailed: true),
            visiblePinnedCount: 0,
            pinnedPromptRows: false,
          ),
          isTrue,
        );
        expect(
          activityForYouPinnedZoneHasRows(
            offersState: zoneInput.offersState.copyWith(
              hasMore: true,
              totalCount: 3,
            ),
            visiblePinnedCount: 0,
            pinnedPromptRows: false,
          ),
          isTrue,
        );
      },
    );
  });
}
