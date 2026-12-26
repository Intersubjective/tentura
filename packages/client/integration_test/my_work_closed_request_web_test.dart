// The closed-Request card in a real browser against the real server: scrolling
// and switching tabs do not mark the closure as seen; opening the Request and
// returning does.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;

import 'support/e2e_test_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a closed Request stays new through scrolling and tab switches, '
      'and is seen after it is opened', (tester) async {
    await launchApp(app.main);
    e2eDrainExceptions = false;
    await pumpSettleBounded(tester);
    final pair = await bootstrapFixture(runId: uniqueRunId('closed-card'));
    await logout(tester);
    await loginAs(tester, pair.authorEmail);
    final title = uniqueRequestTitle('Garden tools');
    final id = await createPublishedBeacon(title: title);
    await forwardBeaconTo(beaconId: id, recipientId: pair.helperUserId);
    final offer = await postGraphQlAsUser(
      email: pair.helperEmail,
      restoreEmail: pair.authorEmail,
      request: GBeaconOfferHelpReq((b) => b.vars.beaconId = id),
    );
    expect(offer['data'], containsPair('beaconOfferHelp', true));
    await closeBeaconForReview(id);
    // The author is not told about their own closure; the helper is.
    await logout(tester);
    await loginAs(tester, pair.helperEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference('ru');

    final card = find.byWidgetPredicate(
      (w) => w is MyWorkCardRouter && w.vm.beaconId == id,
    );
    Finder inCard(Finder matching) =>
        find.descendant(of: card, matching: matching);
    final dot = inCard(find.byType(TenturaUnreadDot));
    final navDot = find.byKey(MyWorkNavbarItem.dotKey);
    final status = inCard(
      find.textContaining(RegExp(r'^закрыт($| ·)', caseSensitive: false)),
    );
    final archive = inCard(find.text('В архив'));

    void expectClosedCard() {
      expect(card, findsOneWidget);
      expect(status, findsOneWidget);
      expect(archive, findsOneWidget);
    }

    Future<void> expectStillNew() async {
      // Give any clear that looking might have started time to take effect.
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expectClosedCard();
      expect(dot, findsOneWidget);
      expect(navDot, findsOneWidget);
    }

    await showMyWorkList(tester);
    await pumpUntilVisible(tester, card);
    await pumpUntil(
      tester,
      () => finderHasMatch(dot) && finderHasMatch(navDot),
      label: 'the new closure dot and the Requests nav badge',
    );
    expectClosedCard();

    final list = find.ancestor(
      of: card,
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(list, const Offset(0, -200));
    await pumpSettleBounded(tester);
    await tester.drag(list, const Offset(0, 100));
    await pumpSettleBounded(tester);
    await expectStillNew();

    await goToPath(tester, kPathInbox);
    await pumpUntil(
      tester,
      () => !finderHasMatch(card.hitTestable()),
      label: 'another tab covers the Requests list',
    );
    await tapAndSettle(tester, find.byType(MyWorkNavbarItem));
    await pumpUntilVisible(tester, card);
    await expectStillNew();

    await tapAndSettle(tester, inCard(find.text(title)));
    await pumpUntil(
      tester,
      () => currentAppUrl().contains(id),
      label: 'the closed Request is open',
    );
    // Stay until the Request has displayed, then use the browser's Back.
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    web.window.history.back();
    await pumpUntil(
      tester,
      () => currentAppUrl().startsWith(kPathMyWork),
      label: 'browser Back returns to the Requests tab',
    );
    await pumpUntilVisible(tester, card);
    await pumpUntil(
      tester,
      () => !finderHasMatch(dot) && !finderHasMatch(navDot),
      label: 'the opened closure is no longer new',
    );
    expectClosedCard();
  });
}
