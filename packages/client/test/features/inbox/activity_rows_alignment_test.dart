import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/inbox/ui/widget/activity_offer_bounded_shell.dart';
import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/inbox/ui/widget/tombstone_row.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';

import '../../support/activity_stream_row_fixtures.dart';
import 'activity_offers_test_support.dart';
import 'activity_stream_test_support.dart';
import 'inbox_case_test.dart' show FakeInboxRepository;

const _tolerance = 0.5;

/// The first two joiners are still to be set up; Lena is not.
final class _Setup extends PendingActivityPromptSetup {
  @override
  Future<Map<String, InviteSeedPromptState>> fetchPrompts(
    Set<String> subjectIds,
  ) async => {
    for (final id in subjectIds)
      if (id != activityJoiner.id)
        id: InviteSeedPromptState(
          inviterUserId: 'inv',
          inviteeUserId: id,
          state: PromptStateValue.pending,
        ),
  };

  @override
  Future<Profile> fetchProfile(String subjectId) async =>
      subjectId == activityJoiner.id
      ? activityJoiner
      : Profile(id: subjectId, displayName: 'Invitee');
}

/// «5 min», «5 мин»: every entry has its own number, so its age is unique.
Finder _age(int minutes) => find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      RegExp('^$minutes\\s?(m|м)').hasMatch(widget.data ?? ''),
  description: 'the age $minutes min',
);

void main() {
  for (final (size, locale) in [
    (const Size(320, 2400), const Locale('ru')),
    (const Size(375, 2400), const Locale('ru')),
    (const Size(1024, 2400), const Locale('ru')),
    (const Size(1440, 2400), const Locale('en')),
  ]) {
    testWidgets('Activity rows share their columns at ${size.width.toInt()}', (
      tester,
    ) async {
      final now = DateTime.now();
      DateTime ago(int minutes) =>
          now.subtract(Duration(minutes: minutes, seconds: 20));

      AttentionReceipt event(String id, int minutes) => AttentionReceipt(
        id: id,
        category: 'requestProgress',
        kind: 'helpOfferSubmitted',
        priority: 'normal',
        title: activityOfferActor.displayName,
        body: 'Paint the fence',
        actionUrl: '/#/',
        createdAt: ago(minutes),
        collapsedCount: 1,
        presentationKey: 'help_offer_submitted',
        presentationPayloadJson: jsonEncode({
          'eventType': 'helpOfferSubmitted',
          'beaconTitle': 'Paint the fence',
        }),
        surface: AttentionSurface.activity,
        actorUserId: activityOfferActor.id,
        beaconId: 'Bfence000001',
      );

      final inbox = FakeInboxRepository();
      final repo = ActivityTestAttentionRepo(
        firstPage: [
          for (final minutes in [2, 3])
            pendingActivityInviteReceipt(
              minutes,
            ).copyWith(createdAt: ago(minutes)),
          activityOfferReceipt(createdAt: ago(4), withPhoto: true),
          activityTestReceipt(
            id: 'outcome',
            itemKind: AttentionItemKind.forward,
            forwardOutcome: AttentionForwardOutcome.helping,
            createdAt: ago(5),
          ),
          activityTestReceipt(
            id: 'post',
            itemKind: AttentionItemKind.requestActivity,
            beaconKind: 1,
            eventTotal: 1,
            eventsPreview: [event('post-event', 6)],
            createdAt: ago(6),
          ),
          activityTestReceipt(
            id: 'request',
            itemKind: AttentionItemKind.requestActivity,
            beaconKind: 0,
            eventTotal: 1,
            eventsPreview: [event('request-event', 7)],
            createdAt: ago(7),
          ),
          activityInviteReceipt(ago(8)),
        ],
      );
      wireActivityOffersV2(
        inbox: inbox,
        attention: repo,
        items: [
          for (final (minutes, sender) in [(9, 'Li'), (10, 'Aleksandra Long')])
            activityTestOffer(
              'Boffer$minutes',
              provenanceJson: jsonEncode({
                'senders': [
                  {'id': 'S$minutes', 'displayName': sender},
                ],
              }),
            ).copyWith(latestForwardAt: ago(minutes)),
        ],
      );
      final setup = _Setup();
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
        locale: locale,
      );
      expect(tester.takeException(), isNull);

      // Every kind is on the screen, or the rest proves nothing.
      final prompts = find.byType(ActivityOfferBoundedShell);
      expect(prompts, findsNWidgets(2));
      expect(find.byType(TombstoneRow), findsOneWidget);
      expect(find.byType(PostAttentionRow), findsOneWidget);
      expect(find.byType(RequestAttentionCard), findsNWidgets(3));
      expect(find.byType(UpdatesFeedTile), findsNWidgets(2));

      final tt = tester.element(prompts.first).tt;
      final card = tester.getRect(prompts.first);
      final keyline =
          card.left + tt.cardPadding.left + tt.avatarSize + tt.avatarTextGap;

      for (final minutes in [2, 3, 4, 5, 6, 7, 8, 9, 10]) {
        final age = _age(minutes);
        expect(age, findsOneWidget, reason: '$minutes min');
        final rect = tester.getRect(age);
        expect(
          rect.left,
          closeTo(keyline, _tolerance),
          reason: 'the age $minutes min starts in the text column',
        );
        expect(
          rect.right,
          lessThanOrEqualTo(card.right - tt.cardPadding.right),
          reason: 'the age $minutes min keeps the card padding',
        );
      }

      // Post, outcome, plain event and connection rows, and the event inside
      // the Request card.
      final dismiss = find.byType(TenturaDismissButton);
      expect(dismiss, findsAtLeastNWidgets(4));
      for (var i = 0; i < dismiss.evaluate().length; i++) {
        expect(
          tester.getRect(dismiss.at(i)).right,
          closeTo(card.right - tt.cardPadding.right, _tolerance),
          reason: 'dismiss button $i',
        );
      }

      // A forwarded Request is headed by its sender, at full size.
      for (final minutes in [9, 10]) {
        final face = find.byWidgetPredicate(
          (widget) =>
              widget is TenturaAvatar && widget.profile.id == 'S$minutes',
        );
        final rect = tester.getRect(face);
        expect(rect.size, Size.square(tt.avatarSize));
        expect(
          rect.left,
          closeTo(card.left + tt.cardPadding.left, _tolerance),
        );
      }

      // An avatar or glyph starts each row at the card padding.
      for (final row in [
        prompts.first,
        find.byType(TombstoneRow),
        find.byType(PostAttentionRow),
        find.byType(UpdatesFeedTile).first,
      ]) {
        final center = card.left + tt.cardPadding.left + tt.avatarSize / 2;
        final slot = tester.getRect(
          find.descendant(of: row, matching: find.byType(OverflowBox)).first,
        );
        expect(slot.width, tt.avatarSize);
        expect(slot.center.dx, closeTo(center, _tolerance));
        final faces = find.descendant(
          of: row,
          matching: find.byType(TenturaAvatar),
        );
        // A glyph stands where there is no actor.
        if (faces.evaluate().isEmpty) continue;
        // A tappable face includes its touch target; neither is scaled down.
        final face = faces.first;
        final rect = Rect.fromPoints(
          tester.getTopLeft(face),
          tester.getBottomRight(face),
        );
        expect(rect.width, anyOf(tt.avatarSize, kMinInteractiveDimension));
        expect(rect.width, tester.getSize(face).width);
        expect(rect.center.dx, closeTo(center, _tolerance));
      }

      expect(
        tester.getTopLeft(prompts.last).dy -
            tester.getBottomLeft(prompts.first).dy,
        closeTo(tt.cardGap, _tolerance),
        reason: 'cards in «For you» are apart',
      );
    });
  }
}
