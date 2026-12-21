import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';

import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/inbox/domain/enum.dart';
import 'package:tentura/features/inbox/ui/message/inbox_messages.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../test/support/a11y_focus.dart';
import 'support/e2e_test_helpers.dart';

Future<void> _activateWithKeyboard(WidgetTester tester, String label) async {
  bool focused() => focusedSemanticsNodes().any((node) {
    final data = node.getSemanticsData();
    return data.tooltip == label || data.label.split('\n').contains(label);
  });

  for (var i = 0; i < 40 && !focused(); i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(focused(), isTrue, reason: 'Tab must reach $label');
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
}

Future<({String id, String title})> _sendRequest(String recipientId) async {
  final title = uniqueRequestTitle('Bring folding chairs');
  final id = await createPublishedBeacon(title: title);
  await forwardBeaconTo(beaconId: id, recipientId: recipientId);
  return (id: id, title: title);
}

final _overflow = find.descendant(
  of: find.byType(BeaconViewScreen),
  matching: find.byKey(TestIds.key(TestIds.beaconOverflowMenu)),
);

Future<void> _activate(
  WidgetTester tester,
  Finder action,
  String label,
  PointerDeviceKind? pointer,
) async {
  await pumpUntilVisible(tester, action.hitTestable(), label: label);
  if (pointer == null) {
    await _activateWithKeyboard(tester, label);
  } else {
    await tester.tap(action, kind: pointer);
  }
}

Future<L10n> _follow(
  WidgetTester tester,
  String title, {
  required String language,
  PointerDeviceKind? pointer,
}) async {
  await GetIt.I<SettingsCubit>().setLocalePreference(language);
  await openRequestFromInbox(tester, requestTitle: title);
  await pumpUntilVisible(tester, _overflow);
  await pumpSettleBounded(tester);
  final l10n = L10n.of(tester.element(_overflow))!;
  expect(l10n.localeName, language);
  await _activate(tester, _overflow, l10n.beaconHudOverflowMore, pointer);
  await _activate(
    tester,
    find.text(l10n.actionWatch),
    l10n.actionWatch,
    pointer,
  );
  return l10n;
}

Finder _disclosure(L10n l10n) {
  final (forwarder, sees) = l10n.localeName == 'ru'
      ? (r'отправ|пересл', 'увид')
      : ('forward', r'\bwill see\b');
  return find.textContaining(
    RegExp(
      '(?=[^\\n]*(?:$forwarder))(?=[^\\n]*$sees)'
      '(?=[^\\n]*${RegExp.escape(l10n.forwardReactionWatching)})[^\\n]+',
      caseSensitive: false,
    ),
    findRichText: true,
  );
}

Finder _confirmation(String id, L10n l10n) => find.descendant(
  of: find.byType(SnackBar),
  matching: find.text(
    InboxBeaconMovedMessage(
      beaconId: id,
      toStatus: InboxItemStatus.watching,
    ).toL10n(l10n.localeName),
  ),
);

Future<void> _expectDisclosure(
  WidgetTester tester,
  L10n l10n, {
  required String reason,
}) async {
  final disclosure = _disclosure(l10n).hitTestable();
  expect(await tryPumpUntilVisible(tester, disclosure), isTrue, reason: reason);
  expect(disclosure, findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final language in ['en', 'ru']) {
    for (final (input, pointer) in const [
      ('mouse', PointerDeviceKind.mouse),
      ('touch', PointerDeviceKind.touch),
      ('keyboard', null),
    ]) {
      testWidgets(
        'Follow with $input confirms the move and offers Undo ($language)',
        (tester) async {
          await launchApp(app.main);
          final fixture = await bootstrapFixture(
            runId: uniqueRunId('follow-undo'),
          );
          await logout(tester);
          await loginAs(tester, fixture.authorEmail);
          final request = await _sendRequest(fixture.helperUserId);
          await logout(tester);
          await loginAs(tester, fixture.helperEmail);

          final l10n = await _follow(
            tester,
            request.title,
            language: language,
            pointer: pointer,
          );
          final snack = find.byType(SnackBar);
          final confirmation = _confirmation(request.id, l10n);
          expect(
            await tryPumpUntilVisible(tester, confirmation),
            isTrue,
            reason:
                '$input Follow should show the localized move confirmation ($language).',
          );
          expect(confirmation, findsOneWidget);
          final undo = find.descendant(
            of: snack,
            matching: find.text(l10n.peopleTagsUndo),
          );
          await _activate(tester, undo, l10n.peopleTagsUndo, pointer);
          await pumpSettleBounded(tester);

          // Read the Request again, so a change only to the current menu would
          // not count as restoring the recipient's Inbox status.
          await openRequestFromInbox(tester, requestTitle: request.title);
          await pumpSettleBounded(tester);
          await _activate(
            tester,
            _overflow,
            l10n.beaconHudOverflowMore,
            pointer,
          );
          await pumpUntilVisible(
            tester,
            find.text(l10n.actionWatch),
            label: 'Follow available again after Undo',
          );
          expect(find.text(l10n.actionStopWatching), findsNothing);
        },
      );
    }
  }

  for (final (language, input, pointer) in const [
    ('en', 'mouse', PointerDeviceKind.mouse),
    ('ru', 'touch', PointerDeviceKind.touch),
  ]) {
    testWidgets(
      'the disclosure is shown only on the first Follow even without dismissal ($input, $language)',
      (tester) async {
        await launchApp(app.main);
        final fixture = await bootstrapFixture(
          runId: uniqueRunId('follow-once'),
        );
        await logout(tester);
        await loginAs(tester, fixture.authorEmail);
        final first = await _sendRequest(fixture.helperUserId);
        final next = await _sendRequest(fixture.helperUserId);
        await logout(tester);
        await loginAs(tester, fixture.helperEmail);

        final l10n = await _follow(
          tester,
          first.title,
          language: language,
          pointer: pointer,
        );
        await _expectDisclosure(
          tester,
          l10n,
          reason:
              'First $input Follow explains who sees ${l10n.forwardReactionWatching}.',
        );

        // Leave the Request without touching Dismiss, then Follow another.
        final repeat = await _follow(
          tester,
          next.title,
          language: language,
          pointer: pointer,
        );
        await pumpUntilVisible(
          tester,
          _confirmation(next.id, repeat),
          label: 'confirmed second Follow',
        );
        await pumpSettleBounded(tester);
        expect(
          _disclosure(repeat),
          findsNothing,
          reason:
              'Seeing the disclosure once is enough; Dismiss is not required.',
        );
      },
    );
  }

  for (final language in ['en', 'ru']) {
    testWidgets(
      'dismissing the disclosure stays dismissed after signing in again and does not affect another account ($language)',
      (tester) async {
        await launchApp(app.main);
        final first = await bootstrapFixture(
          runId: uniqueRunId('follow-first'),
        );
        final second = await bootstrapFixture(
          runId: uniqueRunId('follow-second'),
          authorEmail: first.authorEmail,
        );
        await logout(tester);
        await loginAs(tester, first.authorEmail);
        final firstRequest = await _sendRequest(first.helperUserId);
        final nextRequest = await _sendRequest(first.helperUserId);
        final otherAccountRequest = await _sendRequest(second.helperUserId);

        await logout(tester);
        await loginAs(tester, first.helperEmail);
        final l10n = await _follow(
          tester,
          firstRequest.title,
          language: language,
        );
        await _expectDisclosure(
          tester,
          l10n,
          reason:
              'First keyboard Follow explains who sees ${l10n.forwardReactionWatching}.',
        );
        final dismissLabel = l10n.beaconViewBannerDismiss;
        final dismissText = find.text(dismissLabel).hitTestable();
        final dismiss = dismissText.evaluate().isNotEmpty
            ? dismissText
            : find.byTooltip(dismissLabel).hitTestable();
        expect(
          dismiss,
          findsOneWidget,
          reason: 'A reachable localized $dismissLabel control',
        );
        await tapAndSettle(tester, dismiss);
        expect(
          _disclosure(l10n),
          findsNothing,
          reason: 'Dismiss closes the disclosure.',
        );

        await logout(tester);
        await loginAs(tester, first.helperEmail);
        final repeat = await _follow(
          tester,
          nextRequest.title,
          language: language,
          pointer: PointerDeviceKind.touch,
        );
        await pumpUntilVisible(
          tester,
          _confirmation(nextRequest.id, repeat),
          label: 'confirmed Follow after signing in again',
        );
        await pumpSettleBounded(tester);
        expect(
          _disclosure(repeat),
          findsNothing,
          reason: 'Dismissal survives sign-in and applies to another Request.',
        );

        await logout(tester);
        await loginAs(tester, second.helperEmail);
        final otherAccount = await _follow(
          tester,
          otherAccountRequest.title,
          language: language,
        );
        await _expectDisclosure(
          tester,
          otherAccount,
          reason:
              'The other account still sees its disclosure after the first account dismissed it.',
        );
      },
    );
  }
}
