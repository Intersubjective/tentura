import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/domain/entity/request_thread.dart';
import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import '../test/support/room_message_actions_copy.dart';
import 'support/e2e_test_helpers.dart';

const _reply = 'I can bring the ladder';

Finder _replyText(Finder tile) => find.descendant(
  of: tile,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is RichText &&
        widget.text.toPlainText(includePlaceholders: false) == _reply,
    description: 'the reply paragraph',
  ),
);

Future<Finder> _openChat(WidgetTester tester, {required bool post}) async {
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('reply-actions'));
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  await settings.setLocalePreference(kLocalePreferenceEn);
  addTearDown(() => settings.setLocalePreference(previous));
  final title = uniqueRequestTitle('Borrowing a ladder');
  final String id;
  if (post) {
    id = await createPublishedPost(
      body: title,
      recipientIds: [fixture.helperUserId],
    );
  } else {
    id = await createPublishedBeacon(title: title);
    await forwardBeaconTo(beaconId: id, recipientId: fixture.helperUserId);
    // Being in Reach isn't enough to write in Discussion. Submit the offer
    // as the recipient and admit them as the Request author.
    final offer = await postGraphQlAsUser(
      email: fixture.helperEmail,
      restoreEmail: fixture.authorEmail,
      request: GBeaconOfferHelpReq(
        (b) => b.vars
          ..beaconId = id
          ..expectedOfferKind = 0
          ..message = 'I can help on Saturday',
      ),
    );
    expect((offer['data'] as Map)['beaconOfferHelp'], isTrue);
    final admission = await postGraphQlAsUser(
      email: fixture.authorEmail,
      restoreEmail: fixture.authorEmail,
      request: GAcceptHelpOfferReq(
        (b) => b.vars
          ..beaconId = id
          ..offerUserId = fixture.helperUserId,
      ),
    );
    expect((admission['data'] as Map)['acceptHelpOffer'], isNotNull);
  }
  await logout(tester);
  await loginAs(tester, fixture.helperEmail);
  final replyId = await GetIt.I<BeaconThreadsCase>().createMessage(
    beaconId: id,
    body: _reply,
  );
  expect(replyId, isNotNull, reason: 'the forwarded-to member can reply');
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
  await goToDeepLink(
    tester,
    post
        ? '/post/view/$id'
        : '$kPathBeaconView/$id/thread/${RequestThread.generalId}',
  );
  final tile = find.byWidgetPredicate(
    (widget) => widget is RoomMessageTile && widget.message.id == replyId,
  );
  await pumpUntilVisible(
    tester,
    _replyText(tile).hitTestable(),
    label: 'the invited member’s reply',
  );
  await pumpSettleBounded(tester);
  return tile;
}

String _label(WidgetTester tester, Finder tile) {
  final author = tester.widget<RoomMessageTile>(tile).message.author.shownName;
  expect(author, isNotEmpty);
  return roomMessageActionsCopy(L10n.of(tester.element(tile))!, author);
}

void _expectBrowserLabel(WidgetTester tester, Finder actions, String label) {
  expect(actions, findsOneWidget);
  final semantics = tester.getSemantics(actions);
  final element = web.document.getElementById(
    'flt-semantic-node-${semantics.id}',
  );
  expect(element, isNotNull);
  expect(element?.getAttribute('aria-label') ?? element?.textContent, label);
}

Future<void> _expectOneSheetAndDismiss(
  WidgetTester tester,
  String title,
) async {
  final header = find.widgetWithText(TenturaSheetHeader, title);
  final heading = find.descendant(of: header, matching: find.text(title));
  await pumpUntilVisible(tester, heading.hitTestable(), label: title);
  expect(header, findsOneWidget);
  final context = tester.element(heading);
  Navigator.of(context).pop();
  await pumpSettleBounded(tester);
  expect(
    find.text(title),
    findsNothing,
    reason: 'one dismissal returns to the reply',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final post in [true, false]) {
    final surface = post ? 'Post replies' : 'Request Discussion';
    testWidgets(
      '$surface in Chrome reveals reply actions on hover and on Tab and opens the sheet with Enter',
      (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        try {
          final tile = await _openChat(tester, post: post);
          final actionIcon = find
              .descendant(
                of: tile,
                matching: find.byIcon(Icons.more_vert),
              )
              .hitTestable();
          final title = lookupL10n(
            const Locale('en'),
          ).beaconRoomMessageActionsTitle;
          final bubbleText = _replyText(tile);
          expect(actionIcon, findsNothing);

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(bubbleText));
          await pumpSettleBounded(tester);
          expect(actionIcon, findsOneWidget);
          final label = _label(tester, tile);
          final actions = find.bySemanticsLabel(label).hitTestable();
          _expectBrowserLabel(tester, actions, label);
          await mouse.moveTo(Offset.zero);
          await pumpSettleBounded(tester);
          expect(actionIcon, findsNothing);

          for (var step = 0; step < 40 && actions.evaluate().isEmpty; step++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          await pumpSettleBounded(tester);
          _expectBrowserLabel(tester, actions, label);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _expectOneSheetAndDismiss(tester, title);

          await tester.tapAt(
            tester.getCenter(bubbleText),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await _expectOneSheetAndDismiss(tester, title);
        } finally {
          handle.dispose();
        }
      },
      variant: const TargetPlatformVariant({TargetPlatform.macOS}),
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }

  testWidgets(
    'Chrome on touch exposes the reply action without hover and long-press opens it once',
    (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        final tile = await _openChat(tester, post: true);
        final label = _label(tester, tile);
        final actions = find.bySemanticsLabel(label).hitTestable();
        final title = lookupL10n(
          const Locale('en'),
        ).beaconRoomMessageActionsTitle;
        _expectBrowserLabel(tester, actions, label);
        await tester.tap(actions);
        await _expectOneSheetAndDismiss(tester, title);

        final bubbleText = _replyText(tile);
        await tester.longPress(bubbleText);
        await _expectOneSheetAndDismiss(tester, title);
      } finally {
        handle.dispose();
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
