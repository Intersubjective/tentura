import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../beacon_view/beacon_view_screen_harness.dart';
import '../beacon_view/request_tabs_scroll_scenario.dart';
import 'support/compact_composer.dart';
import 'support/room_body_harness.dart';
import 'support/room_send_harness.dart';

void main() {
  setUpAll(loadBundledBodyFont);
  tearDown(unregisterBeaconViewHarnessGetIt);
  for (final locale in const [Locale('ru'), Locale('en')]) {
    final ru = locale.languageCode == 'ru';
    testWidgets(
      '${locale.languageCode} Request has one line of full-size hint text in a 48 px input',
      (tester) async {
        await openPhotoDiscussion(tester, locale: locale);
        expectRequestHint(tester, locale);
        expectCompactBar(tester);
      },
    );

    testWidgets(
      '${locale.languageCode} only ordinary writable discussions use the short message hint',
      (tester) async {
        await usePhoneSurface(tester);
        Future<void> showRoom(
          BeaconStatus status, {
          required bool post,
        }) async {
          await pumpBeaconRoomBody(
            tester,
            width: kPhoneSurface.width,
            height: kPhoneSurface.height,
            locale: locale,
            roomState: roomBodyState(
              beaconStatus: status,
            ).copyWith(firstLoadDone: true),
            capabilities: post
                ? const RoomCapabilities.post()
                : const RoomCapabilities.request(),
            postRoot: post
                ? const RoomPostRootPin(messageId: 'root', excerpt: 'Hello')
                : null,
          );
          await pumpSendFrames(tester);
        }

        void expectHint(String copy, {required bool enabled}) {
          expect(
            find.descendant(of: roomInput, matching: find.text(copy)),
            findsOneWidget,
          );
          expect(inputField(tester).enabled, enabled);
        }

        await showRoom(BeaconStatus.open, post: true);
        expectHint(ru ? 'Ответить…' : 'Reply…', enabled: true);
        // Cancelled disables writes without replacing the input with the
        // archive notice used by closed or expired Posts.
        await showRoom(BeaconStatus.cancelled, post: true);
        expectHint(
          ru
              ? 'Этот пост доступен только для чтения'
              : 'This post is read-only',
          enabled: false,
        );
        await showRoom(BeaconStatus.closed, post: false);
        expectHint(
          ru
              ? 'Это обсуждение доступно только для чтения'
              : 'This discussion is read-only',
          enabled: false,
        );
        await showRoom(BeaconStatus.enoughHelp, post: false);
        expectRequestHint(tester, locale);
        expectCompactBar(tester);
      },
    );
  }

  for (final locale in const [Locale('ru'), Locale('en')]) {
    testWidgets(
      '${locale.languageCode} photo Request grows the input for double-size text without clipping the hint',
      (tester) async {
        await openPhotoDiscussion(
          tester,
          locale: locale,
          textScaler: const TextScaler.linear(2),
        );
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.byType(Scaffold).first), kPhoneSurface);
        expect(tester.getSize(roomViewport).height, greaterThan(0));
        expect(tester.getSize(roomInput).height, greaterThan(48));
        expectRequestHint(tester, locale, scale: 2);
      },
    );
  }

  testWidgets(
    'the composer clears the home indicator or the simulated keyboard, never both',
    (tester) async {
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      tester.view
        ..padding = const FakeViewPadding(bottom: 34)
        ..viewPadding = const FakeViewPadding(bottom: 34);
      await openPhotoDiscussion(tester);
      // Measure the surface around the input row, inside its safe-area inset.
      final surface = find
          .ancestor(
            of: find.byType(BeaconRoomComposer),
            matching: find.byType(Material),
          )
          .first;
      final bottoms = <double>[];
      for (final inset in [0.0, 300.0, 0.0]) {
        await simulateKeyboard(tester, inset);
        bottoms.add(tester.getBottomLeft(surface).dy);
      }
      expect(bottoms, [633, 367, 633]);
      expect(tester.getSize(surface).height, lessThanOrEqualTo(64));
    },
  );

  testWidgets(
    'a thirty-line draft leaves messages visible even with little space above the keyboard',
    (tester) async {
      await openPhotoDiscussion(tester);
      await tester.tap(roomInput);
      await tester.enterText(roomInput, 'а\nб');
      await pumpSendFrames(tester);
      expect(tester.getSize(roomInput).height, greaterThan(48));
      final lines = List.generate(30, (i) => '$i');
      await tester.enterText(roomInput, lines.take(6).join('\n'));
      await pumpSendFrames(tester);
      final sixLines = tester.getSize(roomInput).height;
      await tester.enterText(roomInput, lines.join('\n'));
      await pumpSendFrames(tester);
      expect(tester.getSize(roomInput).height, lessThanOrEqualTo(sixLines));
      expectScrollingDraft(tester);
      await simulateKeyboard(tester, 400);
      expect(tester.takeException(), isNull);
      expect(tester.getBottomLeft(roomInput).dy, lessThanOrEqualTo(267));
      expect(tester.getSize(roomInput).height, lessThanOrEqualTo(sixLines));
      expectScrollingDraft(tester);
    },
  );

  testWidgets(
    'labeled 48 px actions open attachments, insert emoji and send back to compact',
    (tester) async {
      await useComposerPhone(tester);
      final repo = RecordingRoomSendRepository();
      final session = RoomSendHarness(repo);
      await session.register();
      final room = session.newRoom();
      addTearDown(room.close);
      await session.mount(tester, room);
      await tester.enterText(roomInput, 'Привет');
      await pumpSendFrames(tester);
      final attach = find.byWidgetPredicate(
        (w) =>
            w is PopupMenuButton &&
            w.tooltip == sendTestCopy.beaconRoomAttachMenuTooltip,
      );

      for (final (button, label) in [
        (attach, sendTestCopy.beaconRoomAttachMenuTooltip),
        (roomEmoji, sendTestCopy.composerEmojiButtonTooltip),
        (roomSend, sendTestCopy.tooltipSendMessage),
      ]) {
        expect(button.hitTestable(), findsOneWidget);
        final named = find.semantics.byPredicate((node) {
          final data = node.getSemanticsData();
          return data.hasAction(SemanticsAction.tap) &&
              (data.label == label || data.tooltip == label);
        });
        expect(named.evaluate(), hasLength(1), reason: label);
        final hit = tester.getRect(button);
        expect(hit.width, greaterThanOrEqualTo(48), reason: '$label width');
        expect(hit.height, greaterThanOrEqualTo(48), reason: '$label height');
      }
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await openAttachmentMenu(tester);
      await pickSmileAndSend(tester, 'Привет');
      expect(repo.committed.single.body, 'Привет😀');
      expectCompactBar(tester);
    },
  );

  testWidgets(
    'cancelling a reply and removing its pending photo restores the compact input',
    (tester) async {
      await useComposerPhone(tester);
      final repo = RecordingRoomSendRepository();
      final session = RoomSendHarness(repo);
      await session.register();
      final room = session.newRoom();
      addTearDown(room.close);
      final target = RoomMessage(
        id: 'original',
        beaconId: room.state.beaconId,
        authorId: 'peer',
        author: const Profile(id: 'peer', displayName: 'Ира'),
        body: 'Где мы встречаемся?',
        createdAt: DateTime.utc(2026),
      );
      repo.committed.add(target);
      await session.mount(tester, room);
      room.startReplyTo(target);
      await pumpSendFrames(tester);
      await attachSendTestPhoto(tester);
      await pumpSendFrames(tester);
      final reply = inSendComposer(find.text(target.body));
      final preview = inSendComposer(find.byType(PendingAttachmentPreview));
      for (final item in [reply, preview]) {
        expect(item, findsOneWidget);
        expect(
          tester.getBottomLeft(item).dy,
          lessThanOrEqualTo(tester.getTopLeft(roomInput).dy),
        );
      }
      final labels = MaterialLocalizations.of(tester.element(roomInput));
      await tester.tap(
        inSendComposer(find.byTooltip(labels.cancelButtonLabel)),
      );
      await pumpSendFrames(tester);
      expect(reply, findsNothing);
      expect(preview, findsOneWidget);
      await tester.tap(
        inSendComposer(find.byTooltip(labels.deleteButtonTooltip)),
      );
      await pumpSendFrames(tester);
      expect(preview, findsNothing);
      expectCompactBar(tester);
    },
  );
}
