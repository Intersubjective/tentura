@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_request_reuse_fixture.dart';

/// Where [json] tells how many steps a Plan has or lists them: a plan-related
/// field that holds a number or a list, or a sentence that counts steps.
/// Other fields and texts may name the Plan without revealing anything.
List<String> _planDisclosures(Object? json, [String path = 'result']) =>
    switch (json) {
      final Map<String, Object?> object => [
        for (final MapEntry(:key, :value) in object.entries) ...[
          if (RegExp('step|plan', caseSensitive: false).hasMatch(key) &&
              (value is num || value is List))
            '$path.$key',
          ..._planDisclosures(value, '$path.$key'),
        ],
      ],
      final List<Object?> list => [
        for (final (i, value) in list.indexed)
          ..._planDisclosures(value, '$path[$i]'),
      ],
      final String text => _textDisclosures(text, path),
      _ => const [],
    };

/// A tool may repeat its structured answer as JSON text.
List<String> _textDisclosures(String text, String path) {
  try {
    final nested = jsonDecode(text);
    if (nested is Map || nested is List) return _planDisclosures(nested, path);
  } on FormatException {
    // Prose, checked below.
  }
  final count = RegExp(r'\b\d+\s+(?:\w+\s+)?steps?\b', caseSensitive: false);
  return [if (count.hasMatch(text)) '$path: $text'];
}

Future<void> main() => lifecycleTests('request_reuse_plan', (fixture) {
  late Lifecycle f;
  late String source;
  late KnowledgeViewer helper;
  late List<PlanStepSnapshot> steps;

  setUp(() async {
    f = fixture();
    source = await f.seed();
    helper = await admitWriter(f, source);
    steps = [
      PlanStepSnapshot(
        id: newPlanStepId(),
        title: 'Collect the keys',
        description: 'From the caretaker',
        assigneeId: helper.id,
        startAt: DateTime.utc(2027, 1, 10, 9),
        endAt: DateTime.utc(2027, 1, 10, 10),
      ),
      PlanStepSnapshot(
        id: newPlanStepId(),
        title: 'Load the van',
        description: 'Heavy boxes first',
        startAt: DateTime.utc(2027, 1, 11, 9),
        endAt: DateTime.utc(2027, 1, 11, 10),
      ),
      PlanStepSnapshot(id: newPlanStepId(), title: 'Thank everyone'),
    ];
    await saveAppPlan(source, f.author.id, steps);
    await getIt<BeaconPlanCase>().setDone(
      actorId: helper.id,
      stepId: steps.first.id,
      done: true,
    );
    final app = await f.author.appSteps(source);
    expect(app.map((s) => s['id']), steps.map((s) => s.id));
    expect(app.first['doneAt'], isNotNull);
  });

  // The offset proves that the moment is kept, not the written digits.
  List<JsonObject> times() => [
    {
      'step_id': steps.first.id,
      'start_at': '2027-05-01T11:00:00+02:00',
      'end_at': '2027-05-01T10:30:00Z',
    },
    {
      'step_id': steps.last.id,
      'start_at': '2027-05-03T17:00:00Z',
      'end_at': '2027-05-03T18:00:00Z',
    },
  ];

  test(
    'an admitted helper copies the live steps with only the times they gave, unassigned and not done',
    () async {
      final original = await f.author.appSteps(source);
      final reused = await helper.reuse(
        source,
        extra: {'copy_plan': true, 'step_times': times()},
      );
      final copied = {
        for (final step in await helper.appSteps(reused.id))
          step['title']: step,
      };
      expect(copied, hasLength(3));
      DateTime? moment(Object? value) =>
          value == null ? null : DateTime.parse(value as String).toUtc();
      final expected = <String, (DateTime?, DateTime?)>{
        steps[0].title: (
          DateTime.utc(2027, 5, 1, 9),
          DateTime.utc(2027, 5, 1, 10, 30),
        ),
        steps[1].title: (null, null),
        steps[2].title: (
          DateTime.utc(2027, 5, 3, 17),
          DateTime.utc(2027, 5, 3, 18),
        ),
      };
      for (final step in steps) {
        final copy = copied[step.title]!;
        expect(copy['description'], step.description);
        expect(steps.map((s) => s.id), isNot(contains(copy['id'])));
        expect(
          (moment(copy['startAt']), moment(copy['endAt'])),
          expected[step.title],
          reason: step.title,
        );
        for (final key in ['assigneeId', 'doneAt', 'doneById']) {
          expect(copy[key], isNull, reason: '${step.title} $key');
        }
      }
      expect(await f.author.appSteps(source), original);
    },
  );

  for (final extra in [
    const <String, Object?>{},
    const {'copy_plan': false},
  ]) {
    test(
      'a draft has no Plan when copy_plan is ${extra.isEmpty ? 'omitted' : 'false'}',
      () async {
        final reused = await helper.reuse(source, extra: extra);
        expect(await helper.appSteps(reused.id), isEmpty);
      },
    );
  }

  test(
    'a reader who is not admitted gets a draft without the Plan and learns none of its steps',
    () async {
      final reader = await f.reader(source);
      late String body;
      late JsonObject result;
      reader.onToolResponse = (_, response) {
        body = response.body;
        result = requireResult(response);
      };
      final reused = await reader.reuse(
        source,
        extra: {'copy_plan': true, 'step_times': times()},
      );
      expect(await reader.appSteps(reused.id), isEmpty);
      for (final step in steps) {
        expect(body, isNot(contains(step.id)));
        expect(body, isNot(contains(step.title)));
      }
      expect(_planDisclosures(result), isEmpty);
    },
  );
});
