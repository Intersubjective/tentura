import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_indicators.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import '../../support/shared_activity_controls.dart';
import '../../support/unread_title_expectations.dart';
import '../../support/phone_surface.dart';
import 'requests_title_test_support.dart';

const _tol = 1.0;

AttentionReceipt _latestUnseen() => AttentionReceipt(
  id: 'room-1',
  category: 'room',
  kind: 'roomMessagePosted',
  priority: 'normal',
  title: 'Owner',
  body: 'New message',
  actionUrl: '/#/',
  createdAt: DateTime.utc(2026, 11, 1, 12),
  collapsedCount: 1,
  presentationKey: 'room_message_posted',
  presentationPayloadJson: '{}',
  surface: AttentionSurface.myWork,
  beaconId: 'help-0',
);

double _contentEnd(WidgetTester tester, Finder card) {
  final cardRect = tester.getRect(card);
  final tt = tester.element(card).tt;
  final isLtr = Directionality.of(tester.element(card)) == TextDirection.ltr;
  return isLtr
      ? cardRect.right - tt.cardPadding.right
      : cardRect.left + tt.cardPadding.left;
}

void main() {
  setUpRequestsTitleTests();

  for (final size in [kPhoneSurface, const Size(1440, 900)]) {
    testWidgets(
      'the unread dot stands right after the title at ${size.width} ru',
      (tester) async {
        final loaded = loadedRequests(helping: 1);
        final vm = loaded.nonArchivedCards.single;
        final desk = stubRequestsDesk(
          loaded.copyWith(
            nonArchivedCards: [
              vm.copyWith(
                authorResponseType: CoordinationResponseType.useful,
                roomLatestMessageText: 'See you tomorrow',
                roomLatestMessageAuthorId: 'author',
                roomLatestMessageAuthorName: 'Owner',
                roomLatestMessageAt: DateTime.utc(2026, 11, 1, 11),
                beacon: vm.beacon.copyWith(
                  title: 'Garden fence',
                  author: const Profile(id: 'author', displayName: 'Owner'),
                  admittedHelperUsers: [
                    GetIt.I<ProfileCubit>().state.profile,
                  ],
                  admittedHelperCount: 1,
                ),
              ),
            ],
            attentionByBeacon: {
              vm.beaconId: MyWorkBeaconAttention(
                beaconId: vm.beaconId,
                unseenCount: 1,
                latestUnseen: _latestUnseen(),
              ),
            },
          ),
        );
        await mountRequests(
          tester,
          desk,
          size: size,
          locale: const Locale('ru'),
        );
        await tester.pumpAndSettle();
        final card = find.byType(BeaconCardShell).first;
        final menu = find.descendant(
          of: card,
          matching: find.byType(BeaconOverflowMenu),
        );
        final dot = find.descendant(
          of: card,
          matching: find.byKey(RequestAttentionIndicators.dotKey),
        );
        expect(menu, findsOneWidget);
        expect(dot, findsOneWidget);
        final end = _contentEnd(tester, card);
        final menuRect = tester.getRect(menu);
        expect(menuRect.right, closeTo(end, _tol));
        // One place on every card: what is new is the Request, so the dot
        // follows its title (owner 2026-12-27; #1652 had it before the menu).
        expectDotAfterTitle(tester, dot);
        expectUnreadDot(tester, dot);
        expect(tester.getRect(dot).right, lessThan(menuRect.left));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
