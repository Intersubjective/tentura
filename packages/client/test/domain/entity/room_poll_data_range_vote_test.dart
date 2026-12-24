// A range vote applied on the client before the server answers: own scores,
// vote counts and averages stay consistent, including after a round trip.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';

import '../../support/range_poll_wire_fixture.dart';

RoomPollData _poll({
  Map<String, int> mine = const {},
  int othersOnA = 0,
  int totalVotes = 0,
}) => RoomPollData.tryParse(
  jsonEncode({
    'id': 'poll-1',
    'question': 'How useful?',
    'pollType': 'range',
    'myVariantIds': mine.keys.toList(),
    'totalVotes': totalVotes,
    'variants': [
      for (final id in ['a', 'b'])
        {
          'id': id,
          'description': id,
          'votesCount':
              (mine.containsKey(id) ? 1 : 0) + (id == 'a' ? othersOnA : 0),
          if (mine.containsKey(id)) 'avgScore': mine[id],
          ...ownScoreFields(mine[id]),
        },
    ],
  }),
)!;

RoomPollData _vote(RoomPollData poll, String id, int score) =>
    poll.withOptimisticVote(variantIds: [id], score: score);

RoomPollData _roundTrip(RoomPollData poll) =>
    RoomPollData.tryParse(poll.encode())!;

void _expectVariant(
  RoomPollData poll,
  String id, {
  required int count,
  required int? own,
  Matcher? average,
}) {
  final variant = poll.variants.singleWhere((variant) => variant.id == id);
  expect(variant.votesCount, count, reason: '$id rating count');
  expect(encodedOwnScore(poll, id), own, reason: '$id own rating');
  if (average != null) expect(variant.avgScore, average, reason: '$id average');
}

void main() {
  test('the own score survives encoding and parsing', () {
    final parsed = _roundTrip(_poll(mine: {'a': 4}, totalVotes: 1));

    _expectVariant(parsed, 'a', count: 1, own: 4, average: equals(4));
    _expectVariant(parsed, 'b', count: 0, own: null, average: isNull);
  });

  test('two ratings in a row are one new voter with two own scores', () {
    final after = _vote(_vote(_poll(), 'a', 4), 'b', 2);
    for (final poll in [after, _roundTrip(after)]) {
      expect(poll.myVariantIds, unorderedEquals(['a', 'b']));
      expect(poll.totalVotes, 1);
      _expectVariant(poll, 'a', count: 1, own: 4, average: equals(4));
      _expectVariant(poll, 'b', count: 1, own: 2, average: equals(2));
    }
  });

  test('score 0 removes one rating and keeps the voter', () {
    final after = _vote(_poll(mine: {'a': 4, 'b': 2}, totalVotes: 1), 'b', 0);
    for (final poll in [after, _roundTrip(after)]) {
      expect(poll.myVariantIds, ['a']);
      expect(poll.totalVotes, 1);
      _expectVariant(poll, 'b', count: 0, own: null, average: isNull);
      _expectVariant(poll, 'a', count: 1, own: 4, average: equals(4));
    }
  });

  test('removing the last rating removes the voter', () {
    final after = _vote(
      _vote(_poll(mine: {'a': 4, 'b': 2}, totalVotes: 1), 'a', 0),
      'b',
      0,
    );
    for (final poll in [after, _roundTrip(after)]) {
      expect(poll.myVariantIds, isEmpty);
      expect(poll.hasVoted, isFalse);
      expect(poll.totalVotes, 0);
      for (final id in ['a', 'b']) {
        _expectVariant(poll, id, count: 0, own: null, average: isNull);
      }
    }
  });

  test('removing a rating keeps what others rated', () {
    final after = _vote(
      _poll(mine: {'a': 4}, othersOnA: 1, totalVotes: 2),
      'a',
      0,
    );
    for (final poll in [after, _roundTrip(after)]) {
      expect(poll.myVariantIds, isEmpty);
      expect(poll.totalVotes, 1);
      // A still has another person's rating, so its aggregate stays present.
      // It may be approximate until the server refresh.
      _expectVariant(
        poll,
        'a',
        count: 1,
        own: null,
        average: inInclusiveRange(1, 5),
      );
      _expectVariant(poll, 'b', count: 0, own: null, average: isNull);
    }
  });
}
