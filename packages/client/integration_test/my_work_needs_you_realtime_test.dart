import 'package:ferry/ferry.dart' show OperationRequest;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/data/gql/_g/schema.schema.gql.dart'
    show Gv2_RoomBatonCandidateInput;
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/withdraw_reason.dart';
import 'package:tentura/features/beacon/data/gql/_g/beacon_create.req.gql.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/room_baton_create.req.gql.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_keep_standby.req.gql.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/set_beacon_status.req.gql.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_withdraw.req.gql.dart';
import 'package:tentura/features/forward/data/gql/_g/forward_beacon.req.gql.dart';
import 'package:tentura/features/home/ui/widget/my_work_navbar_item.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/e2e_test_helpers.dart';

typedef _Request = ({
  String authorEmail,
  String authorId,
  String relayEmail,
  String helperEmail,
  String helperId,
  String id,
  String title,
});

Future<Map<String, dynamic>> _write(
  _Request request,
  OperationRequest<Object?, Object?> operation, {
  required String email,
}) async {
  // The helper mints a separate token. The desk keeps its author account,
  // route, and in-memory WebSocket session for the entire mutation.
  final response = await postGraphQlAsUser(
    email: email,
    restoreEmail: request.authorEmail,
    request: operation,
  );
  return (response['data'] as Map).cast<String, dynamic>();
}

Future<void> _offer(
  _Request request, {
  required String email,
  required int kind,
  required String quote,
}) async {
  final data = await _write(
    request,
    GBeaconOfferHelpReq(
      (b) => b.vars
        ..beaconId = request.id
        ..expectedOfferKind = kind
        ..message = quote,
    ),
    email: email,
  );
  expect(data['beaconOfferHelp'], isTrue);
}

Future<_Request> _setUpRequest(WidgetTester tester) async {
  await launchApp(app.main);
  e2eDrainExceptions = false;
  await pumpSettleBounded(tester);
  final pair = await bootstrapFixture(runId: uniqueRunId('offer-desk'));
  final helpers = await bootstrapFixture(
    runId: uniqueRunId('offer-relay'),
    authorEmail: pair.helperEmail,
  );
  await logout(tester);
  await loginAs(tester, pair.authorEmail);
  await GetIt.I<SettingsCubit>().setLocalePreference('en');
  final title = uniqueRequestTitle('Garden tools');
  final id = await createPublishedBeacon(title: title);
  final request = (
    authorEmail: pair.authorEmail,
    authorId: pair.authorUserId,
    relayEmail: pair.helperEmail,
    helperEmail: helpers.helperEmail,
    helperId: helpers.helperUserId,
    id: id,
    title: title,
  );
  await forwardBeaconTo(beaconId: id, recipientId: pair.helperUserId);
  final forwarded = await _write(
    request,
    GForwardBeaconReq(
      (b) => b.vars
        ..beaconId = id
        ..recipientIds.add(request.helperId),
    ),
    email: request.relayEmail,
  );
  expect(
    (forwarded['beaconForward'] as Map)['deliveredRecipientIds'],
    contains(request.helperId),
  );
  // The relay is admitted so they can later ask the Request's author in Chat.
  // The indirect helper's offer still awaits an author decision.
  await _offer(
    request,
    email: request.relayEmail,
    kind: 0,
    quote: 'I can help plan',
  );
  await _write(
    request,
    GAcceptHelpOfferReq(
      (b) => b.vars
        ..beaconId = id
        ..offerUserId = pair.helperUserId,
    ),
    email: request.authorEmail,
  );
  return request;
}

/// A genuine incoming ask needs an admitted participant, not just the
/// Request owner's implicit permission to open Chat.
Future<({String id, String title})> _setUpBatonRequest(_Request request) async {
  final title = uniqueRequestTitle('Soil pickup');
  final data = await _write(
    request,
    GBeaconCreateReq(
      (b) => b.vars
        ..title = title
        ..description = title
        ..draft = false,
    ),
    email: request.relayEmail,
  );
  final id = (data['beaconCreate'] as Map<String, dynamic>)['id'] as String;
  final forward = await _write(
    request,
    GForwardBeaconReq(
      (b) => b.vars
        ..beaconId = id
        ..recipientIds.add(request.authorId),
    ),
    email: request.relayEmail,
  );
  expect(
    (forward['beaconForward'] as Map)['deliveredRecipientIds'],
    contains(request.authorId),
  );
  final offer = await _write(
    request,
    GBeaconOfferHelpReq(
      (b) => b.vars
        ..beaconId = id
        ..expectedOfferKind = 0
        ..message = 'I can help with pickup',
    ),
    email: request.authorEmail,
  );
  expect(offer['beaconOfferHelp'], isTrue);
  final admission = await _write(
    request,
    GAcceptHelpOfferReq(
      (b) => b.vars
        ..beaconId = id
        ..offerUserId = request.authorId,
    ),
    email: request.relayEmail,
  );
  expect(admission['acceptHelpOffer'], isNotNull);
  return (id: id, title: title);
}

final _screen = find.byType(MyWorkScreen);
final _needsYou = find.text('NEEDS YOU');
Finder _card(_Request request) => find.byWidgetPredicate(
  (w) => w is MyWorkCardRouter && w.vm.beaconId == request.id,
);
Finder _review(_Request request) => find.descendant(
  of: _card(request),
  matching: find.widgetWithText(FilledButton, 'Review offer'),
);
Finder _quote(_Request request, String quote) => find.descendant(
  of: _card(request),
  matching: find.textContaining(quote),
);

Future<Element> _openDesk(WidgetTester tester, _Request request) async {
  await showMyWorkList(tester);
  await pumpUntilVisible(tester, _card(request));
  return tester.element(_screen);
}

void _expectSameDesk(WidgetTester tester, Element desk) {
  expect(currentAppUrl(), startsWith(kPathMyWork));
  expect(tester.element(_screen), same(desk));
}

Future<void> _expectReview(
  WidgetTester tester,
  _Request request,
  Element desk,
  String quote,
) async {
  final review = _review(request);
  await pumpUntilVisible(tester, review);
  _expectSameDesk(tester, desk);
  expect(_needsYou, findsOneWidget);
  expect(_card(request), findsOneWidget);
  expect(_quote(request, quote), findsOneWidget);
  expect(
    find.descendant(of: _card(request), matching: find.byType(FilledButton)),
    findsOneWidget,
  );

  // Check the browser tree, not just the painted widget. Keep semantics on
  // while live updates move the card between sections.
  await tester.ensureVisible(review);
  await pumpBounded(tester);
  final node = tester.getSemantics(review);
  final button = web.document.getElementById('flt-semantic-node-${node.id}');
  expect(button, isNotNull, reason: 'Chrome exposes the live Review offer CTA');
  expect(button!.getAttribute('role'), 'button');
  expect(button.closest('[aria-hidden="true"]'), isNull);
  expect(
    button.getAttribute('aria-label') ?? button.textContent,
    'Review offer',
  );
}

Future<void> _setStatus(_Request request, BeaconStatus target) async {
  final data = await _write(
    request,
    GSetBeaconStatusReq(
      (b) => b.vars
        ..beaconId = request.id
        ..status = target.smallintValue,
    ),
    email: request.authorEmail,
  );
  expect((data['setBeaconStatus'] as Map)['status'], target.smallintValue);
}

Finder _peopleTab() => find.byKey(TestIds.key(TestIds.beaconTabPeople));
List<String?> _countLabels(WidgetTester tester, Finder scope) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.descendant(
          of: scope,
          matching: find.byType(TenturaCountBadge),
        ),
        matching: find.byType(Text),
      ),
    )
    .map((w) => w.data)
    .toList();

List<String?> _navCounts(WidgetTester tester) => tester
    .widgetList<Badge>(find.byKey(MyWorkNavbarItem.countKey))
    .map((w) => (w.label! as Text).data)
    .toList();

Finder _needsYouHeader() =>
    find.ancestor(of: _needsYou, matching: find.byType(TenturaSectionHeader));

List<int> _liveDecisionCounts(Element desk, List<String> ids) {
  final attention = desk.read<MyWorkCubit>().state.attentionByBeacon;
  return [for (final id in ids) attention[id]?.liveObligations.length ?? 0];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a first offer appears on the open desk; a chat ask leaves '
      'decision badges and desk membership unchanged', (tester) async {
    final request = await _setUpRequest(tester);
    final batonRequest = await _setUpBatonRequest(request);
    final desk = await _openDesk(tester, request);
    await pumpUntilVisible(tester, find.text(batonRequest.title));
    expect(_needsYou, findsNothing);
    expect(_review(request), findsNothing);

    const quote = 'I can bring the spade';
    await _offer(request, email: request.helperEmail, kind: 0, quote: quote);
    await _expectReview(tester, request, desk, quote);
    await pumpUntil(
      tester,
      () => _navCounts(tester).contains('1'),
      label: 'Requests badge counts the live offer',
    );
    final sectionsBefore = _countLabels(tester, _needsYouHeader());
    final navBefore = _navCounts(tester);
    final membersBefore = desk
        .read<MyWorkCubit>()
        .state
        .nonArchivedCards
        .map((c) => c.beaconId)
        .toSet();
    final decisionsBefore = _liveDecisionCounts(desk, [
      request.id,
      batonRequest.id,
    ]);
    expect(decisionsBefore, [1, 0]);
    expect(sectionsBefore, ['1']);

    await tapAndSettle(tester, find.text(request.title));
    final people = _peopleTab();
    await pumpUntilVisible(tester, people);
    await pumpUntil(
      tester,
      () => _countLabels(tester, people).contains('1'),
      label: 'People badge counts the same offer',
    );
    final peopleBefore = _countLabels(tester, people);
    await _openDesk(tester, request);
    await tapAndSettle(tester, find.text(batonRequest.title));
    await pumpUntilVisible(tester, people);
    final batonPeopleBefore = _countLabels(tester, people);
    // In the desktop split the People tab can render before the composer,
    // and there is no separate Chat tab. Wait for either layout's entry point.
    final composer = find.byKey(TestIds.key(TestIds.roomMessageInput));
    final chatTab = find.byKey(TestIds.key(TestIds.beaconTabRoom));
    await pumpUntil(
      tester,
      () => finderHasMatch(composer) || finderHasMatch(chatTab),
      label: 'Chat composer or tab on the baton Request',
    );
    await enterChatIfNeeded(tester);

    const ask = 'Who can pick up the soil?';
    final data = await _write(
      request,
      GRoomBatonCreateReq(
        (b) => b.vars
          ..beaconId = batonRequest.id
          ..text = ask
          ..candidates.replace([
            Gv2_RoomBatonCandidateInput(
              (i) => i
                ..userId = request.authorId
                ..tier = 1,
            ),
          ]),
      ),
      email: request.relayEmail,
    );
    expect(data['roomBatonCreate'], isA<String>());
    final baton = find.ancestor(
      of: find.text(ask),
      matching: find.byType(RoomBatonCard),
    );
    await pumpUntilVisible(tester, baton);
    final l10n = L10n.of(tester.element(baton))!;
    expect(
      find.descendant(
        of: baton,
        matching: find.text(l10n.batonCandidateCanHelp),
      ),
      findsOneWidget,
      reason: 'the author has an outstanding ask, not just a system line',
    );
    expect(_countLabels(tester, people), batonPeopleBefore);

    final reopened = await _openDesk(tester, request);
    // Returning to the desk can refresh the live projection. The card stays
    // visible, but its decision action is intentionally withheld until ready.
    final reopenedDesk = reopened.read<MyWorkCubit>();
    await pumpUntil(
      tester,
      () => !reopenedDesk.state.refreshingDecisions,
      label: 'desk decision refresh after returning from Chat',
    );
    expect(
      reopened
          .read<MyWorkCubit>()
          .state
          .nonArchivedCards
          .map((c) => c.beaconId)
          .toSet(),
      membersBefore,
    );
    expect(
      _liveDecisionCounts(reopened, [request.id, batonRequest.id]),
      decisionsBefore,
    );
    expect(_countLabels(tester, _needsYouHeader()), sectionsBefore);
    expect(_navCounts(tester), navBefore);
    expect(_review(request), findsOneWidget);
    await tapAndSettle(tester, find.text(request.title));
    await pumpUntilVisible(tester, people);
    await pumpUntil(
      tester,
      () => _countLabels(tester, people).isNotEmpty,
      label: 'People badge after returning to the Request',
    );
    expect(_countLabels(tester, people), peopleBefore);
  });

  testWidgets('a resolved standby and withdrawal stay parked until a fresh '
      'offer arrives on the open desk', (tester) async {
    final request = await _setUpRequest(tester);
    await _setStatus(request, BeaconStatus.enoughHelp);
    final desk = await _openDesk(tester, request);
    final card = _card(request);
    await pumpUntil(
      tester,
      () =>
          tester.widget<MyWorkCardRouter>(card).vm.beacon.status ==
          BeaconStatus.enoughHelp,
    );
    final countBefore = tester
        .widget<MyWorkCardRouter>(card)
        .vm
        .beacon
        .helpOfferCount;

    const standby = 'I can be a backup';
    await _offer(request, email: request.helperEmail, kind: 1, quote: standby);
    await pumpUntil(
      tester,
      () =>
          tester.widget<MyWorkCardRouter>(card).vm.beacon.helpOfferCount ==
          countBefore + 1,
      label: 'the desk has received the parked backup',
    );
    expect(_needsYou, findsNothing);
    expect(_review(request), findsNothing);

    final kept = await _write(
      request,
      GBeaconHelpOfferKeepStandbyReq(
        (b) => b.vars
          ..beaconId = request.id
          ..offerUserId = request.helperId,
      ),
      email: request.authorEmail,
    );
    expect(kept['beaconHelpOfferKeepStandby'], isTrue);
    await _setStatus(request, BeaconStatus.needsMoreHelp);
    await pumpUntil(
      tester,
      () =>
          tester.widget<MyWorkCardRouter>(card).vm.beacon.status ==
          BeaconStatus.needsMoreHelp,
    );
    expect(_needsYou, findsNothing);
    expect(_review(request), findsNothing);
    expect(_quote(request, standby), findsNothing);

    final withdrawn = await _write(
      request,
      GBeaconWithdrawReq(
        (b) => b.vars
          ..beaconId = request.id
          ..withdrawReason = WithdrawReason.timing.wireKey,
      ),
      email: request.helperEmail,
    );
    expect(withdrawn['beaconWithdraw'], isTrue);
    await pumpUntil(
      tester,
      () =>
          tester.widget<MyWorkCardRouter>(card).vm.beacon.helpOfferCount ==
          countBefore,
    );
    expect(_review(request), findsNothing);
    _expectSameDesk(tester, desk);

    const fresh = 'I am free Sunday with a trailer';
    await _offer(request, email: request.helperEmail, kind: 0, quote: fresh);
    await _expectReview(tester, request, desk, fresh);
    await tapAndSettle(tester, _review(request));
    await pumpUntilVisible(
      tester,
      find.byKey(TestIds.key(TestIds.helpOfferDecline(request.helperId))),
    );
    expect(
      find.descendant(
        of: find.byType(HelpOfferTile),
        matching: find.textContaining(fresh),
      ),
      findsOneWidget,
    );
    expect(_quote(request, standby), findsNothing);
  });
}
