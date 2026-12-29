@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';

const _owner = 'U000000000031';
const _other = 'U000000000032';
const _initial = ['pickup_delivery', 'local_knowledge'];
const _third = 'translation';

typedef _Json = Map<String, Object?>;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_CAPABILITY_LABELS_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_labels',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Private phantom capability labels', () {
    late Connection db;
    late _Api owner;
    late _Api other;
    late String phantom;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      db = session.writer;
      await enforceOwnerScope(session);
      await db.execute("SET tentura.owner_scope_enforce = 'on'");
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      final handler = (await getIt.getAsync<RootRouter>()).routeHandler();
      final auth = getIt<AuthCase>();
      owner = _Api(handler, auth.issueAccessToken(_owner).rawToken);
      other = _Api(handler, auth.issueAccessToken(_other).rawToken);
    });

    setUp(() async {
      await db.execute('TRUNCATE TABLE public."user" CASCADE');
      for (final (index, id) in [_owner, _other].indexed) {
        await db.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('phantom-labels', index + 1),
          },
        );
      }
      phantom = await owner.create('Rosa');
    });

    Future<List<_Json>> rows() async {
      final result = await db.execute(
        Sql.named('''
SELECT owner_id, phantom_id, tag_slug, created_at
FROM public.phantom_capability_label
WHERE phantom_id = @id ORDER BY tag_slug
'''),
        parameters: {'id': phantom},
      );
      return result.map((row) => row.toColumnMap()).toList();
    }

    final insertLabel = Sql.named('''
INSERT INTO public.phantom_capability_label (owner_id, phantom_id, tag_slug)
VALUES (@owner, @id, @slug)
''');
    _Json labelParameters() => {'owner': _owner, 'id': phantom, 'slug': _third};
    Future<void> seed(String owner, String id, List<String> tags) async {
      for (final tag in tags) {
        await db.executeWithOwnerScopes(
          [owner],
          insertLabel,
          parameters: {'owner': owner, 'id': id, 'slug': tag},
        );
      }
    }

    Future<List<Object?>> saved(String id) async => [
      for (final row in await db.execute(
        Sql.named(
          'SELECT tag_slug FROM public.phantom_capability_label WHERE phantom_id=@id',
        ),
        parameters: {'id': id},
      ))
        row.single,
    ];

    test('deleting a phantom removes only its own labels', () async {
      final sibling = await owner.create('Alina');
      final unrelated = await other.create('Olivia');
      await seed(_owner, phantom, _initial);
      await seed(_owner, sibling, [_initial.first]);
      await seed(_other, unrelated, [_initial.last, _third]);
      expect(await rows(), hasLength(2));

      await owner.delete(phantom);

      expect(await rows(), isEmpty);
      expect(await saved(sibling), [_initial.first]);
      expect(
        await saved(unrelated),
        unorderedEquals([_initial.last, _third]),
      );
    });

    test(
      'the database enforces one row per phantom and slug and cascades parent deletion',
      () async {
        Future<Result> insert() => db.executeWithOwnerScopes(
          [_owner],
          insertLabel,
          parameters: labelParameters(),
        );
        await insert();
        await expectLater(
          insert(),
          throwsA(
            isA<ServerException>().having(
              (error) => error.code,
              'unique violation',
              '23505',
            ),
          ),
        );
        expect(await rows(), [containsPair('tag_slug', _third)]);

        final deleted = await db.executeWithOwnerScopes(
          [_owner],
          Sql.named('DELETE FROM public.phantom WHERE id = @id RETURNING id'),
          parameters: {'id': phantom},
        );
        expect(deleted.single.single, phantom);
        expect(await rows(), isEmpty);
      },
    );

    test('a direct label insert requires the owner scope', () async {
      await expectLater(
        db.execute(insertLabel, parameters: labelParameters()),
        throwsA(
          isA<ServerException>().having(
            (error) => error.message,
            'message',
            contains(
              'Owner scope required for INSERT on public.phantom_capability_label',
            ),
          ),
        ),
      );
      expect(await rows(), isEmpty);
    });
  }, skip: skip);
}

Object? _field(_Json reply, String name) => (reply['data'] as _Json?)?[name];

Object? _success(_Json reply, String name) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return _field(reply, name);
}

final class _Api {
  const _Api(this.handler, this.token);
  final Handler handler;
  final String token;

  Future<_Json> _post(String document, _Json variables) async {
    final response = await handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as _Json;
  }

  Future<String> create(String name) async {
    final reply = await _post(
      r'mutation Create($name: String!) { phantomCreate(name: $name) }',
      {'name': name},
    );
    return _success(reply, 'phantomCreate')! as String;
  }

  Future<void> delete(String id) async {
    final reply = await _post(
      r'mutation Delete($id: String!) { phantomDelete(id: $id) }',
      {'id': id},
    );
    expect(_success(reply, 'phantomDelete'), isTrue);
  }
}
