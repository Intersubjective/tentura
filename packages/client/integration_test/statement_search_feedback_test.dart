// Feedback after a really finalized Request in a real browser: the picker by
// touch and where the browser's focus goes when it closes, Undo by touch, and
// a page reload after Later.

import 'package:ferry/ferry.dart' show OperationRequest;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/closure/data/gql/_g/beacon_close.req.gql.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;

import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';
import 'support/statement_browser_support.dart' show resizeViewport;
import 'support/statement_subject_journey.dart' show touch;

const _phone = Size(375, 667);
const _inspectionTab = 'feedback-inspection';
const _pausedCopy = 'Feedback paused for 3 days';

final _give = find.text('Give feedback');
// The invitation to connect an assistant, on top of Activity, has its own.
final _later = find.text('Later').last;
final _write = find.text('Write');
final _paused = find.textContaining(_pausedCopy, findRichText: true);
final _close = find.byWidgetPredicate(
  (widget) =>
      widget is Text && widget.data == 'Close' ||
      widget is IconButton && widget.tooltip == 'Close',
);

/// Activity has read its feed: it counts its items or says there are none.
final _activityIsRead = RegExp(
  r'\d+ updates?|caught up|No new updates|Nothing here yet',
);

/// What a screen reader finds in [document].
String _spoken(web.Document document) {
  final host = document.querySelector('flt-semantics-host');
  final labelled = host?.querySelectorAll('[aria-label]');
  return [
    host?.textContent ?? '',
    for (var index = 0; index < (labelled?.length ?? 0); index++)
      (labelled!.item(index)! as web.Element).getAttribute('aria-label')!,
  ].join('\n');
}

/// What the element with the browser's focus is called.
String _focusedName() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  if (element == null || element.localName == 'body') return '';
  return '${element.getAttribute('aria-label') ?? ''}\n'
      '${element.textContent ?? ''}';
}

Future<void> _untilPaused(WidgetTester tester) async {
  await pumpUntilVisible(tester, _paused.first);
  await pumpUntil(
    tester,
    () => _give.evaluate().isEmpty,
    label: 'the card is put away',
  );
}

/// Loads Activity in another tab, reloads it and returns what it shows then.
Future<String> _activityAfterReload() async {
  final address = Uri.parse(web.window.location.href).replace(
    queryParameters: {_inspectionTab: ''},
    fragment: kPathInbox,
  );
  final tab = web.window.open(address.toString(), '_blank');
  expect(tab, isNotNull, reason: 'Chrome opens the inspection tab');

  // Chrome suspends frames in this, now hidden, tab: do not pump it.
  Future<String> untilRead(String moment) async {
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(deadline)) {
      final spoken = _spoken(tab!.document);
      if (_activityIsRead.hasMatch(spoken)) return spoken;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail('Activity was not read $moment: ${_spoken(tab!.document)}');
  }

  try {
    await untilRead('after loading its address');
    const marker = 'data-before-reload';
    tab!.document.documentElement!.setAttribute(marker, '');
    tab.location.reload();
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return tab.document.documentElement?.hasAttribute(marker) ?? true;
    }).timeout(const Duration(seconds: 20));
    return await untilRead('after a reload');
  } finally {
    tab!.close(); // The driver draws again once it is in front.
  }
}

Future<void> main() async {
  // Keep the driver alive in the original tab while another one loads and
  // reloads the production app.
  if (Uri.base.queryParameters.containsKey(_inspectionTab)) {
    await app.main();
    WidgetsBinding.instance.ensureSemantics();
    return;
  }
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'touch opens and closes the picker with the browser focus back on its '
    'action, Undo returns the card, and a reload after Later does not',
    (tester) async {
      await launchApp(app.main);
      await resizeViewport(tester, _phone);
      final semantics = tester.ensureSemantics();
      try {
        final fixture = await bootstrapClosureFixture(
          runId: uniqueRunId('statement-feedback'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
        // The fixture's helpers have offered to help, but nobody has let them
        // in yet; only people of the same Request give each other feedback.
        for (final request in <OperationRequest<Object?, Object?>>[
          for (final helperId in fixture.helperUserIds)
            GAcceptHelpOfferReq(
              (b) => b.vars
                ..beaconId = fixture.beaconId
                ..offerUserId = helperId,
            ),
          GBeaconCloseReq((b) => b.vars.beaconId = fixture.beaconId),
        ]) {
          await postGraphQlAsUser(
            email: fixture.authorEmail,
            restoreEmail: fixture.authorEmail,
            request: request,
          );
        }
        await expireClosure(beaconId: fixture.beaconId);

        await goToPath(tester, kPathInbox);
        await pumpUntil(
          tester,
          () => _give.evaluate().isNotEmpty,
          timeout: const Duration(seconds: 60),
          label: 'the feedback card of the finalized Request',
        );
        expect(find.textContaining(fixture.beaconTitle), findsWidgets);

        Focus.of(tester.element(_give)).requestFocus();
        await pumpSettleBounded(tester);
        expect(_focusedName(), contains('Give feedback'));
        await touch(tester, _give);
        await pumpUntil(
          tester,
          () => _write.evaluate().isNotEmpty,
          label: 'the picker',
        );
        expect(_write, findsNWidgets(fixture.helperUserIds.length));

        await touch(tester, _close.last);
        await pumpUntil(
          tester,
          () => _write.evaluate().isEmpty,
          label: 'the picker closes',
        );
        await pumpSettleBounded(tester);
        expect(browserRoute().path, kPathInbox);
        expect(
          labelHasPrimaryFocus(_give) || ownsPrimaryFocus(_give),
          isTrue,
        );
        expect(_focusedName(), contains('Give feedback'));

        await touch(tester, _later);
        await _untilPaused(tester);
        await touch(tester, find.text('Undo'));
        await pumpUntil(
          tester,
          () => _give.evaluate().isNotEmpty,
          label: 'Undo returns the card',
        );
        expect(_paused, findsNothing);

        await touch(tester, _later);
        await _untilPaused(tester);
        final reloaded = await _activityAfterReload();
        for (final gone in ['Give feedback', _pausedCopy]) {
          expect(reloaded, isNot(contains(gone)));
        }
        await pumpSettleBounded(tester);
        expect(_give, findsNothing);
      } finally {
        await logout(tester);
        semantics.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
