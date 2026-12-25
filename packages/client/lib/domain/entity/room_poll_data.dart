import 'dart:convert';

enum PollType { single, multiple, range }

const pollRatingMax = 5;

class RoomPollVariant {
  const RoomPollVariant({
    required this.id,
    required this.description,
    required this.votesCount,
    this.avgScore,
    this.myScore,
    this.voterIds,
  });

  final String id;
  final String description;
  final int votesCount;

  /// Average score (range polls only).
  final double? avgScore;

  /// The viewer’s own range rating; null when they did not rate this option.
  final int? myScore;

  /// Voter user IDs (open polls, visible only after the viewer has voted).
  final List<String>? voterIds;

  factory RoomPollVariant.fromJson(Map<String, dynamic> j) => RoomPollVariant(
    id: j['id'] as String,
    description: j['description'] as String,
    votesCount: (j['votesCount'] as num).toInt(),
    avgScore: (j['avgScore'] as num?)?.toDouble(),
    myScore: switch (j['myScore']) {
      final int score when score >= 1 && score <= pollRatingMax => score,
      _ => null,
    },
    voterIds: (j['voterIds'] as List?)?.cast<String>(),
  );
}

class RoomPollData {
  const RoomPollData({
    required this.id,
    required this.question,
    required this.variants,
    required this.totalVotes,
    required this.myVariantIds,
    this.pollType = PollType.single,
    this.isAnonymous = true,
    this.allowRevote = true,
  });

  final String id;
  final String question;
  final PollType pollType;
  final bool isAnonymous;
  final bool allowRevote;
  final List<String> myVariantIds;
  final int totalVotes;
  final List<RoomPollVariant> variants;

  bool get hasVoted => myVariantIds.isNotEmpty;

  bool isMyVote(String variantId) => myVariantIds.contains(variantId);

  double percentageFor(String variantId) {
    if (totalVotes == 0) return 0;
    final v = variants.where((e) => e.id == variantId).firstOrNull;
    if (v == null) return 0;
    return v.votesCount / totalVotes;
  }

  RoomPollData withOptimisticVote({
    required List<String> variantIds,
    int? score,
  }) {
    final wasVoted = hasVoted;
    final previousIds = myVariantIds.toSet();

    List<RoomPollVariant> updatedVariants;
    var updatedTotal = totalVotes;

    switch (pollType) {
      case PollType.single:
        final prevId = previousIds.firstOrNull;
        updatedTotal = wasVoted ? totalVotes : totalVotes + 1;
        updatedVariants = [
          for (final v in variants)
            if (v.id == variantIds.first)
              RoomPollVariant(
                id: v.id,
                description: v.description,
                votesCount: v.votesCount + (prevId == v.id ? 0 : 1),
                avgScore: v.avgScore,
                voterIds: v.voterIds,
              )
            else if (v.id == prevId)
              RoomPollVariant(
                id: v.id,
                description: v.description,
                votesCount: (v.votesCount - 1).clamp(0, v.votesCount),
                avgScore: v.avgScore,
                voterIds: v.voterIds,
              )
            else
              v,
        ];

      case PollType.multiple:
        // variantIds contains the toggled variant
        final toggledId = variantIds.first;
        final removing = previousIds.contains(toggledId);
        final newMyIds = removing
            ? (previousIds..remove(toggledId)).toList()
            : [...previousIds, toggledId];
        if (!wasVoted && !removing) updatedTotal = totalVotes + 1;
        if (wasVoted && removing && newMyIds.isEmpty) {
          updatedTotal = (totalVotes - 1).clamp(0, totalVotes);
        }
        updatedVariants = [
          for (final v in variants)
            if (v.id == toggledId)
              RoomPollVariant(
                id: v.id,
                description: v.description,
                votesCount: removing
                    ? (v.votesCount - 1).clamp(0, v.votesCount)
                    : v.votesCount + 1,
                avgScore: v.avgScore,
                voterIds: v.voterIds,
              )
            else
              v,
        ];
        return RoomPollData(
          id: id,
          question: question,
          pollType: pollType,
          isAnonymous: isAnonymous,
          allowRevote: allowRevote,
          myVariantIds: newMyIds,
          totalVotes: updatedTotal,
          variants: updatedVariants,
        );

      case PollType.range:
        return _withOptimisticRatings(variantIds.toSet(), score);
    }

    return RoomPollData(
      id: id,
      question: question,
      pollType: pollType,
      isAnonymous: isAnonymous,
      allowRevote: allowRevote,
      myVariantIds: variantIds,
      totalVotes: updatedTotal,
      variants: updatedVariants,
    );
  }

  RoomPollData _withOptimisticRatings(Set<String> ids, int? score) {
    if (score == null || score < 0 || score > pollRatingMax) return this;
    final ownIds = myVariantIds.toSet();
    final updated = variants.map((variant) {
      if (!ids.contains(variant.id)) return variant;
      final hadRating = ownIds.contains(variant.id);
      if (score == 0 ? !hadRating : variant.myScore == score) return variant;

      final oldCount = variant.votesCount;
      final otherCount = hadRating && oldCount > 0 ? oldCount - 1 : oldCount;
      final newCount = otherCount + (score == 0 ? 0 : 1);
      // Older snapshots only had the average. Use it as the previous rating
      // for the optimistic estimate, never as the viewer's displayed score.
      final oldAverage = variant.avgScore ?? score.toDouble();
      final previous = hadRating && oldCount > 0
          ? (variant.myScore ?? oldAverage)
          : 0;
      final sum = oldAverage * oldCount - previous + score;
      if (score == 0) {
        ownIds.remove(variant.id);
      } else {
        ownIds.add(variant.id);
      }
      return RoomPollVariant(
        id: variant.id,
        description: variant.description,
        votesCount: newCount,
        avgScore: newCount == 0
            ? null
            : (sum / newCount).clamp(1.0, pollRatingMax.toDouble()),
        myScore: score == 0 ? null : score,
        voterIds: variant.voterIds,
      );
    }).toList();
    final voterDelta = (ownIds.isNotEmpty ? 1 : 0) - (hasVoted ? 1 : 0);
    return RoomPollData(
      id: id,
      question: question,
      pollType: pollType,
      isAnonymous: isAnonymous,
      allowRevote: allowRevote,
      myVariantIds: ownIds.toList(),
      totalVotes: totalVotes + voterDelta,
      variants: updated,
    );
  }

  String encode() => jsonEncode({
    'id': id,
    'question': question,
    'pollType': pollType.name,
    'isAnonymous': isAnonymous,
    'allowRevote': allowRevote,
    'myVariantIds': myVariantIds,
    'totalVotes': totalVotes,
    'variants': [
      for (final v in variants)
        {
          'id': v.id,
          'description': v.description,
          'votesCount': v.votesCount,
          if (v.avgScore != null) 'avgScore': v.avgScore,
          if (v.myScore != null) 'myScore': v.myScore,
          if (v.voterIds != null) 'voterIds': v.voterIds,
        },
    ],
  });

  static PollType _parsePollType(dynamic raw) => switch (raw) {
    'multiple' => PollType.multiple,
    'range' => PollType.range,
    _ => PollType.single,
  };

  static RoomPollData? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      final variantList = map['variants'];
      if (variantList is! List) return null;
      return RoomPollData(
        id: map['id'] as String,
        question: map['question'] as String,
        pollType: _parsePollType(map['pollType']),
        isAnonymous: map['isAnonymous'] as bool? ?? true,
        allowRevote: map['allowRevote'] as bool? ?? true,
        totalVotes: (map['totalVotes'] as num).toInt(),
        myVariantIds: (map['myVariantIds'] as List?)?.cast<String>() ?? [],
        variants: variantList
            .cast<Map<String, dynamic>>()
            .map(RoomPollVariant.fromJson)
            .toList(),
      );
    } on Object catch (_) {
      return null;
    }
  }
}
