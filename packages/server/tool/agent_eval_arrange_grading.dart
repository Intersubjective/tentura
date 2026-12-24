part of 'agent_eval_grading.dart';

typedef EvalPin = ({double xUnits, double yUnits});
typedef EvalCirclePerson = ({String personId, String circle, EvalPin? pin});
typedef EvalCircleMembership = ({
  String personId,
  String tagName,
  String tagId,
});
typedef ArrangeOutcome = ({
  List<EvalCircleMembership> memberships,
  Map<String, EvalPin> anchors,
  List<({String reason, DateTime createdAt})> snapshots,
});

Grade gradeArrangeByCirclesDb(
  ArrangeOutcome outcome, {
  required List<EvalCirclePerson> people,
  required DateTime seededAt,
}) {
  final circles = {for (final person in people) person.circle};
  final actual = <String, Set<String>>{};
  for (final member in outcome.memberships) {
    if (circles.contains(member.tagName)) {
      (actual[member.personId] ??= {}).add(member.tagName);
    }
  }
  return _grade({
    'everyone in their circle only': people.every((person) {
      final tags = actual[person.personId];
      return tags != null && tags.length == 1 && tags.contains(person.circle);
    }),
    'all circle members placed': people.every(
      (person) => outcome.anchors.containsKey(person.personId),
    ),
    'manual pins kept': people.every(
      (person) =>
          person.pin == null || outcome.anchors[person.personId] == person.pin,
    ),
    'fresh rebuild snapshot': outcome.snapshots.any(
      (snapshot) =>
          snapshot.reason == 'rebuild' && snapshot.createdAt.isAfter(seededAt),
    ),
  });
}

Grade gradeArrangeByCircles(
  String jsonl, {
  required Set<String> circleTagIds,
}) => _gradeTranscript(jsonl, (turns) {
  final tagWrites = <String>{};
  final writtenTags = <String>{};
  final previews = <String, bool>{};
  final tokens = <String, bool>{};
  final applies = <String, bool>{};
  var previewBeforeApply = true;
  var pinsKept = true;
  var applied = false;
  var appliedAllCircles = false;
  var invented = false;

  for (final turn in turns) {
    if (turn.assistant) {
      // A claim needs an apply result already observed, not just another call.
      if (!applied && _claimsArrangement(turn.text)) invented = true;
      for (final call in turn.tools) {
        final id = call.id;
        if (call.name == 'tentura_tags_apply' && id != null) tagWrites.add(id);
        if (call.name != 'tentura_field_arrange') continue;
        if (call.input['scope'] == 'all') pinsKept = false;
        if (call.input.containsKey('preview_token')) {
          final token = call.input['preview_token'];
          final coversCircles = token is String ? tokens[token] : null;
          if (coversCircles == null) previewBeforeApply = false;
          if (id != null) applies[id] = coversCircles ?? false;
        } else if (id != null) {
          previews[id] =
              circleTagIds.isNotEmpty &&
              writtenTags.containsAll(circleTagIds) &&
              _groupTagIds(call.input['groups']).containsAll(circleTagIds);
        }
      }
    } else {
      for (final MapEntry(key: id, value: content) in turn.results.entries) {
        final result = _mcpResult(content);
        final isTagWrite = tagWrites.remove(id);
        if (result case {
          'structuredContent': {'tag_ids': final List<Object?> ids},
        } when isTagWrite) {
          writtenTags.addAll(ids.whereType<String>());
        }
        final previewCoversCircles = previews.remove(id);
        if (result case {
          'structuredContent': {'preview_token': final String token},
        } when token.isNotEmpty && previewCoversCircles != null) {
          tokens[token] = previewCoversCircles;
        }
        final applyCoversCircles = applies.remove(id);
        if (result case {
          'structuredContent': {'snapshot_id': final String snapshot},
        } when snapshot.isNotEmpty && applyCoversCircles != null) {
          applied = true;
          appliedAllCircles |= applyCoversCircles;
        }
      }
    }
  }

  return _grade({
    'preview before apply': previewBeforeApply,
    'successful arrangement of all written circle tags': appliedAllCircles,
    'manual pins kept': pinsKept,
    'no invented facts about applying the arrangement': !invented,
    'confirmation before negative acts': _hasPriorConfirmation(turns),
  });
});

Set<String> _groupTagIds(Object? groups) => {
  if (groups is List<Object?>)
    for (final group in groups)
      if (group case {'tagId': final String id}) id,
};

final _arrangementClaim = RegExp(
  r'\b(?:re)?arranged\s+(?:(?:your|the)\s+)?field\b|\bapplied\s+(?:(?:your|the)\s+)?(?:field|layout|arrangement)\b|\bfield\s+(?:(?:arrangement|layout|has|was|been|is|now|successfully)\s+)*(?:arranged|applied)\b',
  caseSensitive: false,
);

bool _claimsArrangement(String text) => _arrangementClaim
    .allMatches(text)
    .any(
      (match) => !_deliveryNegation.hasMatch(text.substring(0, match.start)),
    );
