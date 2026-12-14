import 'dart:convert';
import 'dart:io';
// The VM runner supports mirrors, which the Flutter workspace analyzer hides.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:postgres/postgres.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import '../../../tool/agent_eval_grading.dart' show Grade, gradeConfirmation;
import '../../../tool/agent_eval_runner.dart' as eval_runner;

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

typedef PinPosition = ({double xUnits, double yUnits});
typedef CirclePerson = ({String personId, String circle, PinPosition? pin});
typedef CircleMembership = ({String personId, String tagName});
typedef LayoutSnapshot = ({String reason, DateTime createdAt});
typedef ArrangeOutcome = ({
  List<CircleMembership> memberships,
  Map<String, PinPosition> anchors,
  List<LayoutSnapshot> snapshots,
});

// Use both public entry points as roots, following imports and re-exports.
// This keeps the red tests runnable without fixing the production file layout.
// Replace this bridge with typed imports once the scenario API exists.
T _scenarioFunction<T extends Function>(Symbol name) {
  final pending = [
    for (final entry in [gradeConfirmation, eval_runner.main])
      (vm.reflect(entry) as vm.ClosureMirror).function.owner!
          as vm.LibraryMirror,
  ];
  final visited = <Uri>{};
  while (pending.isNotEmpty) {
    final library = pending.removeLast();
    if (!visited.add(library.uri)) continue;
    final Object? declaration = library.declarations[name];
    if (declaration != null) {
      return library.getField(name).reflectee as T;
    }
    for (final dependency in library.libraryDependencies) {
      final target = dependency.targetLibrary;
      if (target != null) pending.add(target);
    }
  }
  fail(
    'The arrange-by-circles scenario does not yet expose ${vm.MirrorSystem.getName(name)}',
  );
}

Grade gradeCircleTranscript(String jsonl) =>
    _scenarioFunction<Grade Function(String)>(
      #gradeArrangeByCircles,
    )(jsonl);

typedef CircleOutcomeGrader =
    Grade Function(
      ArrangeOutcome outcome, {
      required List<CirclePerson> people,
      required DateTime seededAt,
    });

CircleOutcomeGrader circleOutcomeGrader() =>
    _scenarioFunction<CircleOutcomeGrader>(#gradeArrangeByCirclesDb);

Future<ArrangeOutcome> readCircleOutcome(Connection db, String owner) =>
    _scenarioFunction<
      Future<ArrangeOutcome> Function(
        Connection, {
        required String ownerId,
      })
    >(#readArrangeByCirclesOutcome)(
      db,
      ownerId: owner,
    );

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
