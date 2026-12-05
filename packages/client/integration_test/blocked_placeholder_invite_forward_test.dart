import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

@JS('eval')
external JSAny? _evaluate(JSString source);

/// Observe the real preview response without changing what the app receives.
void _observeInvitePreview(String code, String requestId) {
  _evaluate(
    '''
(() => {
  const original = window.fetch;
  window.restoreInvitePreviewFetch = () => {
    window.fetch = original;
    delete window.invitePreviewResult;
    delete window.restoreInvitePreviewFetch;
  };
  window.fetch = async function(input, init) {
    const response = await original.call(this, input, init);
    const request = new Request(input, init);
    const url = new URL(request.url);
    if (request.method === 'GET' &&
        url.pathname === ${jsonEncode('/api/v2/invite/$code/preview')} &&
        url.searchParams.get('r') === ${jsonEncode(requestId)}) {
      window.invitePreviewResult = {
        status: response.status,
        body: await response.clone().json(),
      };
    }
    return response;
  };
})();
'''
        .toJS,
  );
}

String? _invitePreviewResult() =>
    (_evaluate(
              'JSON.stringify(window.invitePreviewResult) ?? null'.toJS,
            )
            as JSString?)
        ?.toDart;

Future<void> _openForwards(WidgetTester tester, String title) async {
  await openRequestFromMyWork(tester, requestTitle: title);
  await tapAndSettle(tester, find.byKey(TestIds.key(TestIds.beaconTabPeople)));
  final label = lookupL10n(const Locale('en')).labelForwards;
  await tapAndSettle(
    tester,
    find.textContaining(RegExp('^${RegExp.escape(label)}(?: \\(\\d+\\))?\$')),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'opening a blocked placeholder link withdraws the author’s saved forward',
    (tester) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('blocked-placeholder-invite'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('en');

      final title = uniqueRequestTitle('Garden tools');
      final request = await createPublishedBeacon(title: title);
      final phantoms = GetIt.I<PhantomRepositoryPort>();
      const name = 'Private Recipient';
      final person = await phantoms.create(name: name);
      final code = await phantoms.inviteEnsure(id: person);
      final link = await phantoms.forwardRequest(
        phantomId: person,
        beaconId: request,
      );
      expect(link.pathSegments, ['invite', code]);
      expect(link.queryParameters['r'], request);

      await GetIt.I<BlockCase>().block(
        objectId: fixture.helperUserId,
        cascadeMode: 0,
      );

      await logout(tester);
      await loginAs(tester, fixture.helperEmail);
      expect(GetIt.I<AuthCubit>().state.currentAccountId, fixture.helperUserId);
      _observeInvitePreview(code, request);
      addTearDown(() => _evaluate('window.restoreInvitePreviewFetch()'.toJS));
      await goToDeepLink(
        tester,
        Uri(path: link.path, query: link.query).toString(),
      );

      final blockedInvite = find.text(
        'This invite is unavailable to you.',
        findRichText: true,
      );
      await pumpUntil(
        tester,
        () => _invitePreviewResult() != null,
        label: 'the app receives the preview for this placeholder and Request',
      );
      final preview =
          jsonDecode(_invitePreviewResult()!) as Map<String, Object?>;
      expect(preview['status'], 200);
      expect(preview['body'], {
        'inviter': null,
        'codeStatus': 'blocked',
        'callerStatus': 'existing-user',
        'suggestedAction': 'blocked',
      });

      final sawBlockedInvite =
          blockedInvite.evaluate().isNotEmpty ||
          await tryPumpUntilVisible(tester, blockedInvite);
      expect(find.text(title), findsNothing);

      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await _openForwards(tester, title);
      final l10n = lookupL10n(const Locale('en'));
      final placeholder = find.text(l10n.placeholderForwardName(name));
      await pumpUntilVisible(tester, placeholder);
      final row = tester
          .element(placeholder)
          .findAncestorWidgetOfExactType<Column>();
      final rowContents = find.byWidgetPredicate(
        (widget) => identical(widget, row),
      );

      expect(
        {
          'blocked account saw unavailable-invite message': sawBlockedInvite,
          'lapsed status': find
              .descendant(
                of: rowContents,
                matching: find.text(l10n.placeholderForwardLapsed),
              )
              .evaluate()
              .length,
          'pending status': find
              .descendant(
                of: rowContents,
                matching: find.text(l10n.placeholderForwardPending),
              )
              .evaluate()
              .length,
        },
        {
          'blocked account saw unavailable-invite message': true,
          'lapsed status': 1,
          'pending status': 0,
        },
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'the author sees a lapsed linked forward without a forward action after the recipient blocks them',
    (tester) async {
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('linked-forward-block'),
      );
      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      await GetIt.I<SettingsCubit>().setLocalePreference('en');

      final title = uniqueRequestTitle('Repair a garden fence');
      final request = await createPublishedBeacon(title: title);
      final phantoms = GetIt.I<PhantomRepositoryPort>();
      const name = 'Fence Volunteer';
      final person = await phantoms.create(name: name);
      await phantoms.forwardRequest(phantomId: person, beaconId: request);
      await phantoms.link(phantomId: person, userId: fixture.helperUserId);

      await logout(tester);
      await loginAs(tester, fixture.helperEmail);
      expect(GetIt.I<AuthCubit>().state.currentAccountId, fixture.helperUserId);
      final account = await GetIt.I<ProfileRepositoryPort>().fetchById(
        fixture.helperUserId,
      );
      await GetIt.I<BlockCase>().block(
        objectId: fixture.authorUserId,
        cascadeMode: 0,
      );

      await logout(tester);
      await loginAs(tester, fixture.authorEmail);
      expect(GetIt.I<AuthCubit>().state.currentAccountId, fixture.authorUserId);
      final network = BrowserGraphqlTransportProbe()..install();
      addTearDown(network.dispose);
      await _openForwards(tester, title);

      Iterable<Map<String, dynamic>> forwardResponses() =>
          network.entries.where(
            (entry) =>
                entry['completed'] == true &&
                entry['operation'] == 'ForwardReasonsFetch' &&
                (entry['variables'] as Map)['beaconId'] == request &&
                (entry['variables'] as Map)['includePlaceholders'] == true,
          );
      await pumpUntil(
        tester,
        () => forwardResponses().isNotEmpty,
        label: 'the author receives the live forward list for this Request',
      );
      final response = forwardResponses().last;
      expect(response['status'], 200);
      final body = response['response'] as Map<String, dynamic>;
      expect(body['errors'], isNull);
      final data = body['data'] as Map<String, dynamic>;
      final rows = (data['beaconPendingForwards'] as List)
          .cast<Map<String, dynamic>>();
      final wireRow = rows.singleWhere((row) => row['phantomId'] == person);

      final l10n = lookupL10n(const Locale('en'));
      final rowContents = find.byWidgetPredicate(
        (widget) =>
            widget is Column &&
            widget.children.any(
              (child) => child is Text && child.data == account.displayName,
            ) &&
            widget.children.any(
              (child) =>
                  child is TenturaStatusText &&
                  child.text == l10n.placeholderForwardLapsed,
            ),
      );
      await pumpUntilVisible(tester, rowContents);
      expect(rowContents, findsOneWidget);
      expect(find.text(l10n.placeholderForwardName(name)), findsNothing);
      Finder status(String text) =>
          find.descendant(of: rowContents, matching: find.text(text));

      expect(
        {
          'server forward state': wireRow['state'],
          'server merge id': wireRow['mergeId'],
          'lapsed status': status(
            l10n.placeholderForwardLapsed,
          ).evaluate().length,
          'offered status': status(
            l10n.placeholderForwardOffered,
          ).evaluate().length,
          'forward action': find
              .text(l10n.linkedPersonForwardNow)
              .evaluate()
              .length,
        },
        {
          'server forward state': 'lapsed',
          'server merge id': null,
          'lapsed status': 1,
          'offered status': 0,
          'forward action': 0,
        },
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
