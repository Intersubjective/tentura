import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

void main() {
  group('Component styling', () {
    testWidgets('every range poll score has a 48 px tap target', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: RoomPollCard(
              poll: const RoomPollData(
                id: 'poll-1',
                question: 'Насколько это полезно?',
                pollType: PollType.range,
                myVariantIds: [],
                totalVotes: 0,
                variants: [
                  RoomPollVariant(
                    id: 'a',
                    description: 'Вариант А',
                    votesCount: 0,
                  ),
                ],
              ),
              onVote: (_, {score}) {},
            ),
          ),
        ),
      );

      final scores = find.byType(ChoiceChip);
      expect(scores, findsNWidgets(5));
      for (var index = 0; index < 5; index++) {
        final score = scores.at(index);
        final target = tester.getRect(score);
        expect(
          target.width,
          greaterThanOrEqualTo(48),
          reason: 'score ${index + 1}',
        );
        expect(
          target.height,
          greaterThanOrEqualTo(48),
          reason: 'score ${index + 1}',
        );
        await tester.tapAt(target.topCenter + const Offset(0, 1));
        await tester.pump();
        expect(tester.widget<ChoiceChip>(score).selected, isTrue);
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('range poll uses score chips and submits selected rating', (
    tester,
  ) async {
    final votes = <({List<String> variantIds, int? score})>[];
    const poll = RoomPollData(
      id: 'poll-1',
      question: 'How useful is this?',
      pollType: PollType.range,
      isAnonymous: true,
      allowRevote: true,
      myVariantIds: [],
      totalVotes: 0,
      variants: [
        RoomPollVariant(
          id: 'variant-a',
          description: 'Range item A',
          votesCount: 0,
        ),
        RoomPollVariant(
          id: 'variant-b',
          description: 'Range item B',
          votesCount: 0,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: RoomPollCard(
            poll: poll,
            onVote: (variantIds, {score}) =>
                votes.add((variantIds: variantIds, score: score)),
          ),
        ),
      ),
    );

    expect(find.byType(Slider), findsNothing);
    expect(find.byType(ChoiceChip), findsNWidgets(10));

    await tester.tap(find.widgetWithText(ChoiceChip, '4').first);
    await tester.pump();
    await tester.tap(find.text('Submit ratings'));
    await tester.pump();

    expect(votes, hasLength(1));
    expect(votes.single.variantIds, ['variant-a']);
    expect(votes.single.score, 4);
  });
}
