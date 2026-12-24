import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/attention/entity/my_work_beacon_attention.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

import 'requests_title_test_support.dart';

const _tol = 1.0;
const _title = 'Garden cleanup';
final _now = DateTime.utc(2026, 12, 1, 12);
const _offerers = [
  Profile(id: 'helper-z', displayName: 'Anna Visser'),
  Profile(id: 'helper-a', displayName: 'Borislav'),
  Profile(id: 'helper-m', displayName: 'Clara'),
];

AttentionReceipt _receipt(Profile offerer, int index) => AttentionReceipt(
  id: 'offer-${offerer.id}-$index',
  category: 'coordination',
  kind: 'helpOfferSubmitted',
  priority: 'normal',
  title: offerer.shownName,
  body: 'Offer $index',
  actionUrl: '/#/',
  createdAt: _now.subtract(Duration(minutes: 16 + index)),
  collapsedCount: 1,
  presentationKey: 'help_offer_submitted',
  presentationPayloadJson: '{}',
  surface: AttentionSurface.myWork,
  beaconId: 'review-0',
  actorUserId: offerer.id,
  targetEntityId: offerer.id,
  requiresAction: true,
);

void main() {
  setUpRequestsTitleTests();

  for (final width in [343.0, 900.0]) {
    testWidgets(
      'Refs #1653: needs-you header spans the card and is inset once '
      '($width)',
      (tester) async {
        final loaded = loadedRequests(needsYou: 1);
        final initial = loaded.nonArchivedCards.single;
        final people = _offerers.take(1).toList();
        final desk = stubRequestsDesk(
          loaded.copyWith(
            nonArchivedCards: [
              initial.copyWith(
                beacon: initial.beacon.copyWith(
                  title: _title,
                  helpOfferCount: 1,
                  unansweredHelpOfferCount: 1,
                  helpOfferUsers: people,
                ),
                showReviewHelpOffersCta: true,
                roomLatestMessageText: 'Hi there',
                roomLatestMessageAuthorId: 'participant',
                roomLatestMessageAuthorName: 'Mila',
                roomLatestMessageAt: _now.subtract(const Duration(minutes: 1)),
              ),
            ],
            attentionByBeacon: {
              initial.beaconId: MyWorkBeaconAttention(
                beaconId: initial.beaconId,
                unseenCount: 0,
                liveObligations: [_receipt(people.first, 0)],
              ),
            },
          ),
        );
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<MyWorkCubit>.value(value: desk),
                  BlocProvider<ProfileCubit>.value(
                    value: GetIt.I<ProfileCubit>(),
                  ),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: width,
                      child: MyWorkCardRouter(
                        vm: desk.state.nonArchivedCards.single,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cardFinder = find.byType(BeaconCardShell);
        final card = tester.getRect(cardFinder);
        final menu = tester.getRect(find.byType(BeaconOverflowMenu));
        final tt = tester.element(cardFinder).tt;
        expect(menu.top, closeTo(card.top + tt.cardPadding.top, _tol));
        expect(menu.right, closeTo(card.right - tt.cardPadding.right, _tol));
        // The header outside the body column still opens the card.
        expect(
          find.ancestor(of: find.text(_title), matching: find.byType(InkWell)),
          findsWidgets,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
