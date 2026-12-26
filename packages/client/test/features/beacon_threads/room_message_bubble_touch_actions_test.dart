// tentura-c6xuz: on touch a tap on a message bubble opens nothing of its own;
// the action menu needs a long press. Controls inside a poll card keep their
// taps.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import 'support/bubble_tap_harness.dart';

const _touch = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

void main() {
  final l10n = L10nEn();

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    // Past the double-tap window.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a tap on a text bubble opens nothing, a long press opens the actions',
    (tester) async {
      final log = await pumpTapTile(tester, tapTextMessage());

      await tap(tester, tapText);
      expect(log.actions, isEmpty);

      await tester.longPress(tapText);
      await tester.pumpAndSettle();
      expect(log.actions, ['plain']);
    },
    variant: _touch,
  );

  testWidgets(
    'a tap on a poll question opens nothing, a long press opens the actions',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.single));
      final question = find.text('Which day works?').last;

      await tap(tester, question);
      expect(log.actions, isEmpty);

      await tester.longPress(question);
      await tester.pumpAndSettle();
      expect(log.actions, ['poll']);
    },
    variant: _touch,
  );

  testWidgets(
    'a tap on a single-choice poll value votes',
    (tester) async {
      final log = await pumpTapTile(tester, tapPollMessage(PollType.single));

      await tap(tester, find.text('Sunday'));
      expect(log.votes.single.variants, ['Sunday']);
      expect(log.actions, isEmpty);
    },
    variant: _touch,
  );

  testWidgets(
    'taps in a multiple-choice poll select a value and submit it',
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
    },
    variant: _touch,
  );

  testWidgets(
    'taps in a rating poll pick a rating and submit it',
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
    },
    variant: _touch,
  );
}
