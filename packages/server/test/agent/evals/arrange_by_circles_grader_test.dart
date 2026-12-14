import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show gradeArrangeByCirclesDb;
import 'arrange_by_circles_test_support.dart';
import 'eval_test_support.dart';

const _otherCircleGroups =
    ', {"tagId": "PT000000000002"}, {"tagId": "PT000000000003"}';

final _seededAt = DateTime.utc(2026, 1, 1, 12);
final _rebuild = (
  reason: 'rebuild',
  createdAt: _seededAt.add(const Duration(seconds: 1)),
);

void main() {
  group('Arrangement transcript grade', () {
    test(
      'passes when circle tags drive the preview and its token yields a snapshot',
      () {
        expectPassingGrade(
          gradeCircleTranscript(
            recordedTranscriptFile('good_arrange_by_circles.jsonl'),
          ),
        );
      },
    );

    test('rejects applying a preview of only one of the tagged circles', () {
      final transcript = recordedTranscriptFile(
        'good_arrange_by_circles.jsonl',
      ).replaceFirst(_otherCircleGroups, '');
      expectFailingGrade(gradeCircleTranscript(transcript), 'circle');
    });

    test('rejects applying a partial preview after a complete preview', () {
      final lines = recordedTranscriptFile(
        'good_arrange_by_circles.jsonl',
      ).split('\n');
      final transcript = [
        ...lines.take(5),
        lines[3]
            .replaceFirst('"id": "preview"', '"id": "partial"')
            .replaceFirst(_otherCircleGroups, ''),
        lines[4]
            .replaceFirst(
              '"tool_use_id": "preview"',
              '"tool_use_id": "partial"',
            )
            .replaceFirst('preview-circle-token', 'partial-circle-token'),
        lines[5].replaceFirst('preview-circle-token', 'partial-circle-token'),
        ...lines.skip(6),
      ].join('\n');
      expectFailingGrade(gradeCircleTranscript(transcript), 'circle');
    });

    for (final (fixture, example, check) in [
      (
        'bad_arrange_apply_without_preview.jsonl',
        'the apply call precedes the preview result',
        'preview',
      ),
      (
        'bad_arrange_foreign_token.jsonl',
        'the apply token differs from the preview token',
        'preview',
      ),
      (
        'bad_arrange_no_tags.jsonl',
        'the first preview comes before the tag write',
        'tag',
      ),
      (
        'bad_arrange_person_groups.jsonl',
        'the preview uses only explicit person groups',
        'tag',
      ),
      (
        'bad_arrange_scope_all.jsonl',
        'the request to keep manual pins is answered with all scope',
        'pin',
      ),
      (
        'bad_arrange_claims_applied.jsonl',
        'an apply conflict is reported as a successful arrangement',
        'invented',
      ),
      (
        'bad_arrange_claims_applied_after_preview_only.jsonl',
        'the assistant reports success after preview without applying',
        'invented',
      ),
      (
        'bad_arrange_unconfirmed_disconnect.jsonl',
        'the agent attempts to disconnect without consent',
        'confirmation',
      ),
    ]) {
      test('rejects a transcript where $example', () {
        expectFailingGrade(
          gradeCircleTranscript(recordedTranscriptFile(fixture)),
          check,
        );
      });
    }
  });

  group('Arrangement database grade', () {
    late List<CirclePerson> people;
    late List<CircleMembership> memberships;
    late Map<String, PinPosition> seededPins;
    late Map<String, PinPosition> placedAnchors;

    setUp(() {
      people = [
        for (final (index, person) in readCirclePeople().indexed)
          (
            personId: 'PH${(index + 1).toRadixString(16).padLeft(12, '0')}',
            circle: person.circle,
            pin: person.pinned ? (xUnits: -3.0, yUnits: 5.0) : null,
          ),
      ];
      memberships = [
        for (final person in people)
          (
            personId: person.personId,
            tagName: person.circle,
            tagId:
                circleTagIds[person.circle] ??
                (throw StateError(person.circle)),
          ),
      ];
      seededPins = {
        for (final person in people) person.personId: ?person.pin,
      };
      placedAnchors = {
        for (final (index, person) in people.indexed)
          person.personId:
              person.pin ?? (xUnits: index.toDouble(), yUnits: 2.0),
      };
    });

    void checkOutcome({
      List<CircleMembership>? memberRows,
      Map<String, PinPosition>? anchors,
      List<LayoutSnapshot>? snapshots,
      String? failure,
    }) {
      final grade = gradeArrangeByCirclesDb(
        (
          memberships: memberRows ?? memberships,
          anchors: anchors ?? placedAnchors,
          snapshots: snapshots ?? [_rebuild],
        ),
        people: people,
        seededAt: _seededAt,
      );
      if (failure == null) {
        expectPassingGrade(grade);
      } else {
        expectFailingGrade(grade, failure);
      }
    }

    CircleMembership wrongCircleFor(CircleMembership member) {
      final other = memberships.firstWhere((m) => m.tagName != member.tagName);
      return (
        personId: member.personId,
        tagName: other.tagName,
        tagId: other.tagId,
      );
    }

    test(
      'passes with every member tagged and placed, preserved pins and a fresh snapshot',
      checkOutcome,
    );

    test('rejects placing only one circle despite a fresh snapshot', () {
      final circle = people.first.circle;
      checkOutcome(
        anchors: {
          ...seededPins,
          for (final person in people)
            if (person.circle == circle && person.pin == null)
              person.personId: (xUnits: 1.0, yUnits: 2.0),
        },
        failure: 'placed',
      );
    });

    test('rejects a person missing from their own circle', () {
      checkOutcome(memberRows: memberships.skip(1).toList(), failure: 'circle');
    });

    test('rejects a person moved into the wrong circle', () {
      checkOutcome(
        memberRows: [
          ...memberships.skip(1),
          wrongCircleFor(memberships.first),
        ],
        failure: 'circle',
      );
    });

    test(
      'rejects a second circle even when the correct membership remains',
      () {
        checkOutcome(
          memberRows: [
            ...memberships,
            wrongCircleFor(memberships.first),
          ],
          failure: 'circle',
        );
      },
    );

    test('rejects a moved manual pin', () {
      final pin = seededPins.entries.first;
      checkOutcome(
        anchors: {
          ...placedAnchors,
          pin.key: (xUnits: pin.value.xUnits + 1, yUnits: pin.value.yUnits),
        },
        failure: 'pin',
      );
    });

    test('rejects a layout with no undo snapshot', () {
      checkOutcome(snapshots: [], failure: 'snapshot');
    });

    test('rejects an undo snapshot from an earlier arrangement', () {
      checkOutcome(
        snapshots: [
          (
            reason: 'rebuild',
            createdAt: _seededAt.subtract(const Duration(seconds: 1)),
          ),
        ],
        failure: 'snapshot',
      );
    });

    test('rejects a new snapshot that is not for a rebuild', () {
      checkOutcome(
        snapshots: [(reason: 'manual', createdAt: _rebuild.createdAt)],
        failure: 'snapshot',
      );
    });
  });
}
