import 'dart:convert';

import 'package:tentura/domain/entity/room_poll_data.dart';

const _probe = RoomPollData(
  id: 'wire-probe',
  question: 'Wire probe',
  pollType: PollType.range,
  totalVotes: 0,
  myVariantIds: [],
  variants: [RoomPollVariant(id: 'probe', description: 'Probe', votesCount: 0)],
);

Map<String, dynamic> encodedVariant(RoomPollData poll, String id) =>
    ((jsonDecode(poll.encode()) as Map<String, dynamic>)['variants'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((variant) => variant['id'] == id);

// Derive the field name from the model's public serialization: it is the
// variant field that follows the submitted score, excluding the average.
// On the old model there is no such field, so the fixture still renders a
// valid poll, but the assertions about retained own scores fail.
final String? _ownScoreField = () {
  Map<String, dynamic> encodedScore(int score) => encodedVariant(
    _probe.withOptimisticVote(variantIds: ['probe'], score: score),
    'probe',
  );
  final two = encodedScore(2);
  final five = encodedScore(5);
  return two.keys
      .where((key) => key != 'avgScore' && two[key] == 2 && five[key] == 5)
      .singleOrNull;
}();

Map<String, Object> ownScoreFields(int? score) => {
  if (_ownScoreField case final String key when score != null) key: score,
};

Object? encodedOwnScore(RoomPollData poll, String id) =>
    encodedVariant(poll, id)[_ownScoreField];
