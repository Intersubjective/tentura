@Tags(['pg'])
library;

import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:graphql_server2/graphql_server2.dart';
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_trust_preference.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/trust_preference_repository.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/use_case/trust_preference_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';

/// Upgrading a database that still has the server-wide default of the
/// forward-quieting setting: only a choice the user saved counts afterwards,
/// whatever that default was. Saved rows, the noisy evidence kind, its history
/// and the ban switch survive.
const _unsaved = 'Uretire0none01';
const _savedOff = 'Uretire0off001';
const _savedOn = 'Uretire0on0001';
const _sender = 'Uretire0send01';

const _expected = {_unsaved: false, _savedOff: false, _savedOn: true};

Future<void> main() async {
  // The ban switch takes the opposite value of the global default, so both of
  // its values are carried through an upgrade.
  final cases = [
    for (final globalDefault in [true, false])
      (
        globalDefault: globalDefault,
        banSwitch: !globalDefault,
        target: DisposablePgTarget.fromNamedEnvironment(
          envVarName:
              'TENTURA_NOISY_SWITCH_RETIRE_${globalDefault ? 'ON' : 'OFF'}'
              '_PG_TEST_DB',
          defaultNamePrefix:
              'tentura_test_noisy_retire_${globalDefault ? 'on' : 'off'}',
        ),
      ),
  ];
  final pgSkip = await pgSkipReason(cases.first.target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  for (final (:globalDefault, :banSwitch, :target) in cases) {
    group('upgrade with the server-wide default $globalDefault', () {
      late DisposablePgWriterSession session;
      late TenturaDb database;
      late List<String> preferencesBefore;
      late List<String> evidenceBefore;

      setUpAll(() async {
        session = await setUpDisposablePgWriter(
          target: target,
          lastInclusiveVersion: '0425',
        );
        final w = session.writer;
        for (final id in [..._expected.keys, _sender]) {
          await w.execute(
            'INSERT INTO public."user" (id, display_name, public_key) '
            "VALUES ('$id', '$id', 'pk-$id')",
          );
        }
        for (final (key, value) in [
          ('noisy_wall_enabled', globalDefault),
          ('wall_publish_enabled', banSwitch),
        ]) {
          await w.execute(
            Sql.named(
              'INSERT INTO public.trust_config (key, value) '
              'VALUES (@key, to_jsonb(@value::boolean)) '
              'ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value',
            ),
            parameters: {'key': key, 'value': value},
          );
        }
        await w.execute('''
INSERT INTO public.user_trust_preference
  (user_id, noisy_wall_enabled, updated_at)
VALUES ('$_savedOff', false, '2026-01-02T03:04:05Z'),
       ('$_savedOn', true, '2026-02-03T04:05:06Z')
''');
        for (var i = 0; i < 3; i++) {
          await w.execute('''
INSERT INTO public.trust_evidence (
  id, subject_user_id, object_user_id, kind, count, source_key, occurred_at
) VALUES ('Tretire0$i', '$_unsaved', '$_sender', 7, 1, 'retire:$i', now())
''');
        }
        preferencesBefore = await _rows(w, 'user_trust_preference', 'user_id');
        evidenceBefore = await _rows(w, 'trust_evidence', 'id');

        await migrateDbSchema(w);
        database = openDisposablePgDatabase(target);
      });

      tearDownAll(
        () async => tearDownDisposablePgWriter(
          session: session,
          drift: database,
        ),
      );

      for (final MapEntry(key: userId, value: enabled) in _expected.entries) {
        final saved = switch (userId) {
          _savedOn => 'a saved on',
          _savedOff => 'a saved off',
          _ => 'no saved choice',
        };

        test('$saved reads $enabled from the preference contract', () async {
          expect(
            await TrustPreferenceRepository(database).noisyWallEnabled(userId),
            enabled,
          );
        });

        test('$saved reads $enabled from the V2 query', () async {
          expect(await _query(database, userId), {'noisyWallEnabled': enabled});
        });
      }

      test('saved rows are untouched and none is created', () async {
        expect(preferencesBefore, hasLength(2));
        expect(
          await _rows(session.writer, 'user_trust_preference', 'user_id'),
          preferencesBefore,
        );
      });

      test('the server-wide default is gone and the ban switch keeps '
          '$banSwitch', () async {
        final rows = await session.writer.execute(
          'SELECT key, value::text FROM public.trust_config '
          "WHERE key IN ('noisy_wall_enabled', 'wall_publish_enabled')",
        );
        expect(
          {for (final r in rows) r[0]! as String: r[1]! as String},
          {'wall_publish_enabled': '$banSwitch'},
        );
      });

      test('the noisy evidence kind stays, without wall levels', () async {
        final row = (await session.writer.execute('''
SELECT slug, polarity::int, half_life_s::float8, k_sat::float8,
       mix_weight::float8, counts_for_immunity, to_jsonb(k)->>'wall_levels'
FROM public.trust_kind_config k WHERE kind = 7
''')).single;
        expect(row.toList(), ['noisy', 1, 1209600, 1, 0, false, null]);
      });

      test('noisy evidence is kept and still folds', () async {
        expect(evidenceBefore, hasLength(3));
        expect(
          await _rows(session.writer, 'trust_evidence', 'id'),
          evidenceBefore,
        );
        final fold = await session.writer.execute(
          "SELECT n_noisy FROM public.trust_fold_pair('$_unsaved', '$_sender')",
        );
        expect(fold.single.single, closeTo(3, 0.001));
      });
    });
  }
}

/// `{ noisyWallEnabled }` as the signed-in [userId] gets it from the V2 schema.
Future<Object?> _query(TenturaDb database, String userId) =>
    GraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', 'Query root')
          ..fields.addAll(
            QueryTrustPreference(
              useCase: TrustPreferenceCase(
                TrustPreferenceRepository(database),
                env: Env.test(),
                logger: Logger('noisy_wall_switch_retirement'),
              ),
            ).all,
          ),
      ),
      customTypes: customTypes,
    ).parseAndExecute(
      '{ noisyWallEnabled }',
      globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: userId)},
    );

/// Whole rows of [table], timestamps included.
Future<List<String>> _rows(
  Connection writer,
  String table,
  String orderBy,
) async => [
  for (final row in await writer.execute(
    'SELECT to_jsonb(t)::text FROM public.$table t ORDER BY t.$orderBy',
  ))
    row.single! as String,
];
