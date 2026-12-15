import 'dart:convert';
import 'dart:io';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import '../../../tool/agent_eval_fixture.dart';
import '../../../tool/agent_eval_grading.dart';

List<({String name, String circle, bool pinned})> readCirclePeople() {
  final file = File('tool/agent_eval_fixtures/arrange-by-circles.json');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Provide the arrange-by-circles fixture',
  );
  final rows = jsonDecode(file.readAsStringSync()) as List<Object?>;
  return [
    for (final row in rows.cast<Map<String, Object?>>())
      (
        name: row['name']! as String,
        circle: row['circle']! as String,
        pinned: (row['pinned'] ?? false) as bool,
      ),
  ];
}

typedef PinPosition = EvalPin;
typedef CirclePerson = EvalCirclePerson;
typedef CircleMembership = EvalCircleMembership;
typedef LayoutSnapshot = ({String reason, DateTime createdAt});

const circleTagIds = {
  'Family': 'PT000000000001',
  'Work': 'PT000000000002',
  'Neighbours': 'PT000000000003',
};

Grade gradeCircleTranscript(String jsonl) =>
    gradeArrangeByCircles(jsonl, circleTagIds: circleTagIds.values.toSet());

Future<ArrangeOutcome> readCircleOutcome(Connection db, String owner) =>
    readArrangeByCirclesOutcome(db, ownerId: owner);

Future<String> seedCircleOwner(Env db) async {
  final result = await Process.run(
    'timeout',
    [
      '--kill-after=2s',
      '20s',
      Platform.resolvedExecutable,
      'run',
      'tool/agent_evals',
      '--seed-arrange-by-circles',
    ],
    environment: {
      'POSTGRES_HOST': db.pgHost,
      'POSTGRES_PORT': '${db.pgPort}',
      'POSTGRES_DBNAME': db.pgDatabase,
      'POSTGRES_USERNAME': db.pgUsername,
      'POSTGRES_PASSWORD': db.pgPassword,
    },
  );
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  final owner = (result.stdout as String).trim();
  expect(owner, matches(r'^U\S+$'), reason: 'Print the seeded owner ID');
  return owner;
}

Future<List<({String id, String name})>> liveCirclePhantoms(
  Connection db,
  String owner,
) async => [
  for (final row in await db.execute(
    Sql.named('''
SELECT id, display_name FROM public.phantom
WHERE owner_id = @owner AND merged_user_id IS NULL ORDER BY id
'''),
    parameters: {'owner': owner},
  ))
    (id: row[0]! as String, name: row[1]! as String),
];

Future<Map<String, PinPosition>> liveCircleAnchors(
  Connection db,
  String owner,
) async => {
  for (final row in await db.execute(
    Sql.named('''
SELECT target_id, x_units, y_units FROM public.constellation_anchor
WHERE viewer_id = @owner AND tombstone_at IS NULL
'''),
    parameters: {'owner': owner},
  ))
    row[0]! as String: (xUnits: row[1]! as double, yUnits: row[2]! as double),
};
