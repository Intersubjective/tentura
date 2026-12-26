import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/app/app.dart';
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

import '../test/features/beacon_threads/support/bubble_touch.dart';
import '../test/features/beacon_threads/support/folded_message_finders.dart';
import '../test/support/message_actions_semantics.dart';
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

/// Opens a chat with the invited member's reply at its end, after
/// [earlierMessages] three-line messages of the author's own.
Future<Finder> _openChat(
  WidgetTester tester, {
  required bool post,
  int earlierMessages = 0,
  String? longMessage,
}) async {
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
  for (var i = 1; i <= earlierMessages; i++) {
    final messageId = await GetIt.I<BeaconThreadsCase>().createMessage(
      beaconId: id,
      body: 'Plan, step $i\nMeet at the gate\nBring gloves',
    );
    expect(messageId, isNotNull);
  }
  if (longMessage != null) {
    final messageId = await GetIt.I<BeaconThreadsCase>().createMessage(
      beaconId: id,
      body: longMessage,
    );
    expect(messageId, isNotNull);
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

/// The labelled actions entry is in the browser's semantics DOM.
void _expectBrowserLabel(FinderBase<SemanticsNode> actions, String label) {
  expect(actions, findsOne);
  final node = actions.evaluate().single;
  final element = web.document.getElementById('flt-semantic-node-${node.id}');
  expect(element, isNotNull);
  expect(
    element?.getAttribute('aria-label') ?? element?.textContent,
    contains(label),
  );
}

/// Whether keyboard focus is on the message of [tile] itself.
bool _bubbleHasFocus(Finder tile) {
  final focused = FocusManager.instance.primaryFocus?.context;
  if (focused == null) return false;
  final target = find.byElementPredicate(
    (element) => identical(element, focused),
  );
  return find
          .descendant(of: tile, matching: target, matchRoot: true)
          .evaluate()
          .isNotEmpty &&
      find
          .ancestor(
            of: find.descendant(of: tile, matching: anyBubble),
            matching: target,
          )
          .evaluate()
          .isNotEmpty;
}

Future<void> _expectNoSheet(WidgetTester tester, String title) async {
  // Past the bubble's double-tap window.
  await tester.pump(const Duration(milliseconds: 400));
  await pumpSettleBounded(tester);
  expect(find.text(title), findsNothing);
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
      '$surface in Chrome opens reply actions from the hover toolbar, with '
      'Tab and Enter and by right-click',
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
          final label = _label(tester, tile);
          final actions = messageActionsSemantics(label);
          expect(actionIcon, findsNothing);
          _expectBrowserLabel(actions, label);

          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(bubbleText));
          await pumpSettleBounded(tester);
          expect(actionIcon, findsOneWidget);
          await mouse.moveTo(tester.getCenter(actionIcon));
          await pumpSettleBounded(tester);
          await mouse.down(tester.getCenter(actionIcon));
          await mouse.up();
          await _expectOneSheetAndDismiss(tester, title);
          await mouse.moveTo(Offset.zero);
          await pumpSettleBounded(tester);
          expect(actionIcon, findsNothing);

          expect(_bubbleHasFocus(tile), isFalse);
          for (var step = 0; step < 40 && !_bubbleHasFocus(tile); step++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
          await pumpSettleBounded(tester);
          expect(_bubbleHasFocus(tile), isTrue, reason: 'Tab reaches it');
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

  for (final post in [true, false]) {
    final surface = post ? 'Post replies' : 'Request Discussion';
    testWidgets(
      '$surface in Chrome on touch shows no overflow button, a tap opens '
      'nothing, and the semantics entry and a long press each open the reply '
      'actions once',
      (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        try {
          final tile = await _openChat(tester, post: post);
          final label = _label(tester, tile);
          final actions = messageActionsSemantics(label);
          final title = lookupL10n(
            const Locale('en'),
          ).beaconRoomMessageActionsTitle;
          expect(
            find.descendant(of: tile, matching: find.byIcon(Icons.more_vert)),
            findsNothing,
          );
          _expectBrowserLabel(actions, label);
          tester.semantics.tap(actions);
          await _expectOneSheetAndDismiss(tester, title);

          final bubbleText = _replyText(tile);
          await tester.tapAt(tester.getCenter(bubbleText));
          await _expectNoSheet(tester, title);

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

  testWidgets(
    'Chrome on touch opens the reply author profile from the edge of the 48 dp '
    'box around the avatar',
    (tester) async {
      final tile = await _openChat(tester, post: true);
      final authorId = tester.widget<RoomMessageTile>(tile).message.author.id;
      final face = find.descendant(
        of: find.descendant(of: tile, matching: find.byType(TenturaAvatar)),
        matching: find.byType(ClipOval),
      );
      expect(tester.getSize(face), const Size.square(40));

      await tester.tapAt(
        tester.getCenter(face) -
            const Offset(kMinInteractiveDimension / 2 - 1, 0),
      );
      await pumpSettleBounded(tester);

      expect(currentAppUrl(), contains('/profile/view/$authorId'));
      expect(
        find.text(
          lookupL10n(const Locale('en')).beaconRoomMessageActionsTitle,
        ),
        findsNothing,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'Chrome on touch opens and folds a long message without opening its '
    'actions, and neither does a tap on its text',
    (tester) async {
      final body = numberedLines(30);
      await _openChat(tester, post: true, longMessage: body);
      final title = lookupL10n(
        const Locale('en'),
      ).beaconRoomMessageActionsTitle;
      final tile = find.byWidgetPredicate(
        (widget) => widget is RoomMessageTile && widget.message.body == body,
      );
      expect(tile, findsOneWidget);

      Future<void> touch(String label) async {
        final control = find.descendant(
          of: tile,
          matching: foldControl(label),
        );
        expect(control, findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(control),
          alignment: 0.8,
        );
        await pumpSettleBounded(tester);
        await tester.tap(control);
        await _expectNoSheet(tester, title);
      }

      await touch('Show in full');
      expect(
        find.descendant(of: tile, matching: foldControl('Collapse')),
        findsOneWidget,
      );
      await touch('Collapse');
      expect(visibleNumberedLines(tester, tile, 30), firstLines(8));

      await tester.tapAt(
        visibleTextRect(tester, tile, numberedLine(2))!.center,
      );
      await _expectNoSheet(tester, title);
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    timeout: const Timeout(Duration(minutes: 3)),
  );

  testWidgets(
    'Chrome on touch leaves no message lifted and no hover toolbar after a drag, a stopped fling, a tap and a long press',
    (tester) async {
      // The server lets one author send 30 messages a minute.
      final reply = await _openChat(tester, post: true, earlierMessages: 20);
      final list = Scrollable.of(tester.element(reply));
      final title = lookupL10n(
        const Locale('en'),
      ).beaconRoomMessageActionsTitle;

      // launchApp and the app itself ask for reduced motion, which switches the
      // growth off.
      final previousFeatures = tester.platformDispatcher.accessibilityFeatures;
      App.qaReducedMotion = false;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures();
      addTearDown(() {
        App.qaReducedMotion = true;
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            previousFeatures;
      });
      await scrollToMiddle(tester, list);
      await pumpSettleBounded(tester);

      final mouse = await TimedPointer.create(
        tester,
        kind: PointerDeviceKind.mouse,
      );
      final touched = <String>{};
      Finder nextBubble() {
        final id = messageInMiddle(tester, list, except: touched);
        touched.add(id);
        return bubbleOf(id);
      }

      void expectAtRest() {
        expectNoBubbleLifted(tester);
        expectNoHoverToolbar();
      }

      // Drag-scroll after a short rest.
      final before = list.position.pixels;
      var point = tester.getCenter(nextBubble());
      var finger = await TimedPointer.create(tester);
      final resting = Stopwatch()..start();
      await finger.down(point);
      while (resting.elapsedMilliseconds < 150) {
        await tester.pump(const Duration(milliseconds: 8));
        // Growth is only allowed once the press is longer than a tap.
        if (resting.elapsedMilliseconds <= 200) expectAtRest();
      }
      for (var i = 0; i < 4; i++) {
        await finger.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));
        expectAtRest();
      }
      expect((list.position.pixels - before).abs(), greaterThan(40));
      await finger.up();
      await mouse.hover(point + const Offset(0, 160));
      await pumpSettleBounded(tester);
      expectAtRest();
      expect(find.text(title), findsNothing);

      // Fling stopped by a touch that then stays down.
      await scrollToMiddle(tester, list);
      await flingChat(tester, list, tester.getCenter(nextBubble()));
      point = tester.getCenter(nextBubble());
      finger = await TimedPointer.create(tester);
      await finger.down(point);
      await pumpFrames(tester, const Duration(milliseconds: 700), () {
        expectAtRest();
        expect(find.text(title), findsNothing);
      });
      await finger.up();
      await mouse.hover(point);
      await pumpSettleBounded(tester);
      expectAtRest();
      expect(find.text(title), findsNothing);

      // Tap.
      point = tester.getCenter(nextBubble());
      finger = await TimedPointer.create(tester);
      await finger.down(point);
      await tester.pump(const Duration(milliseconds: 50));
      await finger.up();
      await mouse.hover(point);
      await _expectNoSheet(tester, title);
      expectAtRest();

      // Long press.
      final pressed = nextBubble();
      point = tester.getCenter(pressed);
      finger = await TimedPointer.create(tester);
      await finger.down(point);
      var peak = 1.0;
      await pumpFrames(tester, const Duration(milliseconds: 700), () {
        final scale = bubbleScale(tester, pressed);
        if (scale > peak) peak = scale;
      });
      expect(peak, greaterThan(1.0), reason: 'a real long press lifts');
      await finger.up();
      await tester.pump();
      expect(bubbleScale(tester, pressed), 1.0);
      await mouse.hover(point);
      await _expectOneSheetAndDismiss(tester, title);
      expectAtRest();
    },
    variant: const TargetPlatformVariant({TargetPlatform.android}),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
