import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_message.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/phone_surface.dart';
import 'support/bubble_tap_harness.dart';
import 'support/bubble_touch.dart';
import 'support/chat_surface_finders.dart';
import 'support/folded_message_finders.dart';
import 'support/room_body_harness.dart';

const _touch = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

class _RecordingPlatform extends Fake implements PlatformRepositoryPort {
  final openedLinks = <Uri>[];

  @override
  Future<void> launchUserLink(Uri uri) async => openedLinks.add(uri);
}

void main() {
  final l10n = L10nEn();

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    // Past the double-tap window.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  for (final (isOwn, onText) in [
    (true, true),
    (true, false),
    (false, true),
    (false, false),
  ]) {
    testWidgets(
      'touch opens one Message actions sheet for '
      '${isOwn ? 'my message' : "another member’s message"} '
      'when tapping ${onText ? 'plain text' : 'bubble padding'}',
      (tester) async {
        const viewer = Profile(id: 'me', displayName: 'Я');
        final author = isOwn
            ? viewer
            : const Profile(id: 'peer', displayName: 'Анна');
        const messageId = 'm1';
        const plain = 'Читайте';
        const url = 'https://example.com';
        await pumpBeaconRoomBody(
          tester,
          viewer: viewer,
          width: kPhoneSurface.width,
          height: kPhoneSurface.height,
          locale: const Locale('ru'),
          enableComposer: false,
          roomState: roomBodyState(
            messages: [
              RoomMessage(
                id: messageId,
                beaconId: 'b1',
                authorId: author.id,
                author: author,
                body: '$plain $url',
                createdAt: DateTime.utc(2026, 6, 30),
              ),
            ],
          ),
        );
        final platform = _RecordingPlatform();
        GetIt.I.registerSingleton<PlatformRepositoryPort>(platform);
        addTearDown(() => GetIt.I.unregister<PlatformRepositoryPort>());
        await pumpUntilViewportDone(tester);
        await tester.pumpAndSettle();

        final tile = messageTile(messageId);
        final sheetTitle = find.text('Действия с сообщением');
        Offset textPoint(String text) {
          final rect = visibleTextRect(tester, tile, text);
          expect(rect, isNotNull, reason: '$text is visible in the bubble');
          return rect!.center;
        }

        Future<void> touchAt(Offset point) async {
          await tester.tapAt(point);
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
        }

        expect(sheetTitle, findsNothing);
        await touchAt(textPoint(url));
        expect(platform.openedLinks, [Uri.parse(url)]);
        expect(sheetTitle, findsNothing, reason: 'the link owns its tap');

        final point = onText
            ? textPoint(plain)
            : tester.getRect(bubbleOf(messageId)).centerRight -
                  const Offset(4, 0);
        await touchAt(point);
        expect(platform.openedLinks, [Uri.parse(url)]);
        expect(sheetTitle, findsOneWidget);
        expect(
          find.text('Изменить сообщение'),
          isOwn ? findsOneWidget : findsNothing,
          reason: 'the sheet belongs to the message that was tapped',
        );
        expect(tester.takeException(), isNull);
      },
      variant: _touch,
    );
  }

  testWidgets(
    'the poll question opens message actions by tap and by long press',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.single));
      final question = find.text('Which day works?').last;

      await tap(tester, question);
      expect(log.actions, ['poll']);

      await tester.longPress(question);
      await tester.pumpAndSettle();
      expect(log.actions, ['poll', 'poll']);
    },
    variant: _touch,
  );

  testWidgets(
    'single-choice values vote without taking the poll question’s actions tap',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.single));

      await tap(tester, find.text('Sunday'));
      expect(log.votes.single.variants, ['Sunday']);
      expect(log.actions, isEmpty);

      await tap(tester, find.text('Which day works?').last);
      expect(log.actions, ['poll']);
    },
    variant: _touch,
  );

  testWidgets(
    'multiple-choice controls submit without taking the poll question’s actions tap',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.multiple));
      final submit = find.text(l10n.beaconRoomPollSubmit);

      // Nothing is chosen yet, so Submit is off; its tap must not fall through
      // to the bubble.
      await tap(tester, submit);
      expect(log.votes, isEmpty);
      expect(log.actions, isEmpty);

      expect(find.byIcon(Icons.check_box), findsNothing);
      await tap(tester, find.text('Saturday'));
      expect(find.byIcon(Icons.check_box), findsOneWidget);
      expect(log.votes, isEmpty);

      await tap(tester, submit);
      expect(log.votes.single.variants, ['Saturday']);
      expect(log.actions, isEmpty);

      await tap(tester, find.text('Which day works?').last);
      expect(log.actions, ['poll']);
    },
    variant: _touch,
  );

  testWidgets(
    'rating controls submit without taking the poll question’s actions tap',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.range));

      await tap(
        tester,
        find.bySemanticsLabel(l10n.beaconRoomPollRatingSegment('Sunday', 4)),
      );
      await tap(tester, find.text(l10n.beaconRoomPollSubmitRatings));
      expect(log.votes.single.variants, ['Sunday']);
      expect(log.votes.single.score, 4);
      expect(log.actions, isEmpty);

      await tap(tester, find.text('Which day works?').last);
      expect(log.actions, ['poll']);
    },
    variant: _touch,
  );
}
