import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ferry/ferry.dart' show OperationRequest;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/attention/data/gql/_g/my_work_attention.req.gql.dart';
import 'package:tentura/features/beacon_threads/data/gql/_g/beacon_steward_promote.req.gql.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/set_beacon_status.req.gql.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'support/e2e_test_helpers.dart';

typedef _Roster = ({
  String id,
  String title,
  IntegrationFixture managers,
  List<String> backupIds,
  List<_Call> calls,
});

const _keepOperation = 'BeaconHelpOfferKeepStandby';
const _offersOperation = 'HelpOffersWithCoordination';
typedef _Call = ({String name, Map<String, dynamic> variables});

// Observe the browser’s actual GraphQL calls without changing their responses.
List<_Call> _observeOfferCalls() {
  final calls = <_Call>[];
  final fetch = globalContext['fetch']! as JSFunction;
  globalContext['fetch'] = ((JSAny? input, [JSObject? init]) {
    if (input.isA<JSString>() &&
        (input! as JSString).toDart.endsWith('/graphql')) {
      final body = init?['body'];
      final payload = switch (body) {
        final bytes? when bytes.isA<JSUint8Array>() => utf8.decode(
          (bytes as JSUint8Array).toDart,
        ),
        final text? when text.isA<JSString>() => (text as JSString).toDart,
        _ => null,
      };
      if (payload != null) {
        final json = jsonDecode(payload) as Map<String, dynamic>;
        final name = json['operationName'];
        if (name == _keepOperation || name == _offersOperation) {
          calls.add((
            name: name as String,
            variables: json['variables'] as Map<String, dynamic>,
          ));
        }
      }
    }
    return fetch.callAsFunction(globalContext, input, init);
  }).toJS;
  addTearDown(() => globalContext['fetch'] = fetch);
  return calls;
}

Future<Map<String, dynamic>> _asUser(
  OperationRequest<Object?, Object?> operation, {
  required String email,
  required String restoreEmail,
}) async {
  final response = await postGraphQlAsUser(
    email: email,
    restoreEmail: restoreEmail,
    request: operation,
  );
  return response['data'] as Map<String, dynamic>;
}

Future<_Roster> _publishWithBackups(WidgetTester tester, int count) async {
  final calls = _observeOfferCalls();
  await launchApp(app.main);
  final managers = await bootstrapFixture(
    runId: uniqueRunId('standby-managers'),
  );
  await logout(tester);
  await loginAs(tester, managers.authorEmail);
  final title = uniqueRequestTitle('Tool delivery');
  final id = await createPublishedBeacon(title: title);

  Future<Map<String, dynamic>> asAuthor(
    OperationRequest<Object?, Object?> op,
  ) => _asUser(
    op,
    email: managers.authorEmail,
    restoreEmail: managers.authorEmail,
  );

  Future<void> offer(String email, int kind) async {
    final result = await _asUser(
      GBeaconOfferHelpReq(
        (b) => b.vars
          ..beaconId = id
          ..expectedOfferKind = kind
          ..message = 'I can bring tools',
      ),
      email: email,
      restoreEmail: managers.authorEmail,
    );
    expect(result['beaconOfferHelp'], isTrue);
  }

  await forwardBeaconTo(beaconId: id, recipientId: managers.helperUserId);
  await offer(managers.helperEmail, 0);
  final admitted = await asAuthor(
    GAcceptHelpOfferReq(
      (b) => b.vars
        ..beaconId = id
        ..offerUserId = managers.helperUserId,
    ),
  );
  expect((admitted['acceptHelpOffer'] as Map)['beaconId'], id);
  final promoted = await asAuthor(
    GBeaconStewardPromoteReq(
      (b) => b.vars
        ..beaconId = id
        ..stewardUserId = managers.helperUserId,
    ),
  );
  expect(promoted['BeaconStewardPromote'], isTrue);

  final status = await asAuthor(
    GSetBeaconStatusReq(
      (b) => b.vars
        ..beaconId = id
        ..status = BeaconStatus.enoughHelp.smallintValue,
    ),
  );
  expect(
    (status['setBeaconStatus'] as Map)['status'],
    BeaconStatus.enoughHelp.smallintValue,
  );

  final backupIds = <String>[];
  for (var i = 0; i < count; i++) {
    final backup = await bootstrapFixture(
      runId: uniqueRunId('standby-backup-$i'),
      authorEmail: managers.authorEmail,
    );
    await forwardBeaconTo(beaconId: id, recipientId: backup.helperUserId);
    await offer(backup.helperEmail, 1);
    backupIds.add(backup.helperUserId);
  }
  await logout(tester);
  await loginAs(tester, managers.helperEmail);
  await pumpUntil(
    tester,
    () => GetIt.I<ProfileCubit>().state.profile.id == managers.helperUserId,
    label: 'steward profile ready after account switch',
  );
  await GetIt.I<SettingsCubit>().setLocalePreference('en');
  await pumpSettleBounded(tester);
  return (
    id: id,
    title: title,
    managers: managers,
    backupIds: backupIds,
    calls: calls,
  );
}

Finder get _overview => find.byType(BeaconNowSurface);
Finder get _panel =>
    find.descendant(of: _overview, matching: find.byType(HelpOfferTile));

Finder _enabled(String label) => find.descendant(
  of: _panel,
  matching: find.byWidgetPredicate(
    (widget) => switch (widget) {
      ButtonStyleButton(
        onPressed: final VoidCallback _,
        child: Text(:final data),
      ) =>
        data == label,
      _ => false,
    },
  ),
);

Future<BeaconViewCubit> _open(WidgetTester tester, _Roster roster) async {
  await openRequestFromMyWork(tester, requestTitle: roster.title);
  final screen = find.byType(BeaconViewScreen);
  await pumpUntilVisible(tester, screen);
  final cubit = tester.element(screen).read<BeaconViewCubit>();
  await pumpUntil(
    tester,
    () => cubit.state.beacon.id == roster.id && cubit.state.beaconContextLoaded,
    label: 'steward’s Request and roster loaded',
  );
  expect(cubit.state.isSteward, isTrue);
  expect(cubit.state.isBeaconMine, isFalse);
  await tapAndSettle(tester, find.byKey(TestIds.key(TestIds.beaconTabNow)));
  return cubit;
}

Future<Set<String>> _authorPendingBackups(_Roster roster) async {
  final result = await _asUser(
    GMyWorkAttentionReq((b) => b.vars.beaconIds.add(roster.id)),
    email: roster.managers.authorEmail,
    restoreEmail: roster.managers.helperEmail,
  );
  final rows = (result['myWorkAttention'] as List).cast<Map<String, dynamic>>();
  return {
    for (final row in rows)
      for (final receipt
          in (row['liveObligations'] as List).cast<Map<String, dynamic>>())
        if (receipt['presentationKey'] == 'help_offer_submitted')
          (receipt['targetEntityId'] ?? receipt['actorUserId']) as String,
  };
}

Future<void> _keep(
  WidgetTester tester,
  BeaconViewCubit cubit,
  _Roster roster,
  String userId,
) async {
  final keep = _enabled(lookupL10n(const Locale('en')).helpOfferKeepStandby);
  expect(tester.widget<HelpOfferTile>(_panel).helpOffer.user.id, userId);
  expect(keep, findsOneWidget);
  await tester.ensureVisible(keep);
  await tester.pump();
  expect(keep.hitTestable(), findsOneWidget);
  final before = roster.calls.length;
  await tester.tap(keep);
  expect(cubit.state.offerDecisionInFlight, userId);
  await pumpUntil(
    tester,
    () => cubit.state.offerDecisionInFlight == null,
    label: 'keep-standby and the follow-up read finish',
  );
  await tester.pump();
  final calls = roster.calls.skip(before).toList();
  expect(
    calls
        .where((call) => call.name == _keepOperation)
        .map((call) => call.variables),
    [
      {'beaconId': roster.id, 'offerUserId': userId},
    ],
  );
  final mutation = calls.indexWhere((call) => call.name == _keepOperation);
  expect(
    calls.skip(mutation + 1).map((call) => call.name),
    contains(_offersOperation),
  );
  expect(cubit.state.offersLoad, BeaconContextPhase.loaded);
}

TimelineHelpOffer _offer(BeaconViewCubit cubit, String userId) =>
    cubit.state.helpOffers.singleWhere((offer) => offer.user.id == userId);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final l10n = lookupL10n(const Locale('en'));

  testWidgets(
    'a steward’s kept backup stays active but is not offered again on reopen',
    (tester) async {
      final roster = await _publishWithBackups(tester, 1);
      final id = roster.backupIds.single;
      final first = await _open(tester, roster);
      expect(_enabled(l10n.helpOfferKeepStandby), findsOneWidget);
      expect(_enabled(l10n.helpOfferAdmissionDecline), findsOneWidget);
      expect(_enabled(l10n.helpOfferAdmissionAccept), findsNothing);
      expect(await _authorPendingBackups(roster), {id});
      await _keep(tester, first, roster, id);
      final kept = _offer(first, id);
      expect(kept.isBackup, isTrue);
      expect(kept.isWithdrawn, isFalse);
      expect(kept.coordinationResponse, isNull);
      final afterKeep = (
        primary: first.state.primaryHelpOfferDecision(kept),
        enabled: _enabled(l10n.helpOfferKeepStandby).evaluate().isNotEmpty,
      );
      if (afterKeep.enabled) await _keep(tester, first, roster, id);
      final keepCount = roster.calls
          .where((call) => call.name == _keepOperation)
          .length;
      expect(await _authorPendingBackups(roster), isEmpty);

      await GetIt.I<AppNavigator>().leaveRequestDetail();
      await pumpUntil(
        tester,
        () => first.isClosed,
        label: 'original Request screen closed',
      );
      final callsBeforeReopen = roster.calls.length;
      final reopened = await _open(tester, roster);
      expect(
        roster.calls.skip(callsBeforeReopen).map((call) => call.name),
        contains(_offersOperation),
      );
      expect(reopened, isNot(same(first)));
      expect(
        (
          afterKeep: afterKeep,
          keepCount: keepCount,
          afterReopen: (
            primary: reopened.state.primaryHelpOfferDecision(
              _offer(reopened, id),
            ),
            shown: find
                .descendant(
                  of: _panel,
                  matching: find.text(l10n.helpOfferKeepStandby),
                )
                .evaluate()
                .isNotEmpty,
          ),
        ),
        (
          afterKeep: (primary: null, enabled: false),
          keepCount: 1,
          afterReopen: (primary: null, shown: false),
        ),
      );
    },
  );

  testWidgets(
    'keeping the oldest backup advances the steward’s panel to the next unanswered offer',
    (tester) async {
      final roster = await _publishWithBackups(tester, 2);
      final cubit = await _open(tester, roster);
      final [older, newer] = roster.backupIds;
      expect(
        _offer(cubit, older).createdAt.isBefore(_offer(cubit, newer).createdAt),
        isTrue,
      );
      expect(await _authorPendingBackups(roster), {older, newer});
      await _keep(tester, cubit, roster, older);
      expect(await _authorPendingBackups(roster), {newer});
      expect(
        (
          cubit.state.primaryHelpOfferDecision(_offer(cubit, older)),
          tester.widget<HelpOfferTile>(_panel).helpOffer.user.id,
        ),
        (null, newer),
      );
      await _keep(tester, cubit, roster, newer);
      expect(await _authorPendingBackups(roster), isEmpty);
      expect(
        cubit.state.primaryHelpOfferDecision(_offer(cubit, newer)),
        isNull,
      );
      expect(
        roster.calls
            .where((call) => call.name == _keepOperation)
            .map((call) => call.variables['offerUserId']),
        [older, newer],
      );
      expect(_enabled(l10n.helpOfferKeepStandby), findsNothing);
      expect(_enabled(l10n.helpOfferAdmissionDecline), findsNothing);
      expect(_enabled(l10n.helpOfferAdmissionAccept), findsNothing);
    },
  );
}
