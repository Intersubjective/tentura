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

    Future<void> expectNoEvidence() async {
      for (final table in [
        'person_capability_event',
        'capability_evidence_edge',
      ]) {
        final result = await db.execute(
          Sql.named('SELECT 1 FROM public.$table WHERE subject_user_id = @id'),
          parameters: {'id': phantom},
        );
        expect(result, isEmpty, reason: '$table must not contain $phantom');
      }
    }

    final insertLabel = Sql.named('''
INSERT INTO public.phantom_capability_label (owner_id, phantom_id, tag_slug)
VALUES (@owner, @id, @slug)
''');
    Future<void> seed(String owner, String id, List<String> labels) async {
      for (final slug in labels) {
        await db.executeWithOwnerScopes(
          [owner],
          insertLabel,
          parameters: {'owner': owner, 'id': id, 'slug': slug},
        );
      }
    }

    test('owner writes succeed without saving or returning labels', () async {
      expect(await owner.read(phantom), isEmpty);
      await owner.save(phantom, _initial);
      expect(await owner.read(phantom), isEmpty);
      expect(await rows(), isEmpty);
    });

    test(
      'replacement and clearing both preserve historical rows and timestamps',
      () async {
        await seed(_owner, phantom, _initial);
        final before = await rows();
        expect(before, hasLength(2));
        for (final labels in [
          [_initial.last, _third],
          <String>[],
        ]) {
          await owner.save(phantom, labels);
          expect(await rows(), before);
          expect(await owner.read(phantom), isEmpty);
        }
      },
    );

    test('repeated slugs are not stored or returned', () async {
      final slug = _initial.first;
      await owner.save(phantom, [slug, slug]);
      expect(await rows(), isEmpty);
      expect(await owner.read(phantom), isEmpty);
    });

    test('unknown slugs are ignored along with known ones', () async {
      await seed(_owner, phantom, [_initial.first]);
      final before = await rows();
      expect(before, hasLength(1));
      await owner.save(phantom, [_initial.first, 'no-such-slug']);
      expect(await owner.read(phantom), isEmpty);
      expect(await rows(), before);
    });

    test(
      'another user cannot read, infer or overwrite the owner’s slugs',
      () async {
        await seed(_owner, phantom, _initial);
        final before = await rows();
        expect(before, hasLength(2));
        for (final (operation, reply) in [
          ('phantomCapabilityLabels', await other.query(phantom)),
          ('phantomCapabilityLabelsSet', await other.write(phantom, [_third])),
        ]) {
          _expectUnavailable(reply, operation);
        }
        expect(await rows(), before);
        expect(await owner.read(phantom), isEmpty);
      },
    );

    test(
      'ignored labels remain hidden without evidence or a generation change',
      () async {
        Future<List<_Json>> generations() async {
          final result = await db.execute('''
SELECT observer_user_id, subject_user_id, tag_slug, generation
FROM public.capability_evidence_generation
ORDER BY observer_user_id, subject_user_id, tag_slug
''');
          return result.map((row) => row.toColumnMap()).toList();
        }

        final before = await generations();
        await owner.save(phantom, [_third]);
        expect(await owner.read(phantom), isEmpty);
        expect(await rows(), isEmpty);
        await expectNoEvidence();
        expect(await generations(), before);
      },
    );

    test('deleting a phantom removes only its own labels', () async {
      final sibling = await owner.create('Alina');
      final unrelated = await other.create('Olivia');
      await seed(_owner, phantom, _initial);
      await seed(_owner, sibling, [_initial.first]);
      await seed(_other, unrelated, [_initial.last, _third]);
      expect(await rows(), hasLength(2));
      await owner.delete(phantom);
      expect(await rows(), isEmpty);
      final remaining = await db.execute(
        'SELECT owner_id,phantom_id,tag_slug FROM public.phantom_capability_label',
      );
      expect(
        remaining,
        unorderedEquals([
          [_owner, sibling, _initial.first],
          [_other, unrelated, _initial.last],
          [_other, unrelated, _third],
        ]),
      );
      expect(await owner.read(sibling), isEmpty);
      expect(await other.read(unrelated), isEmpty);
    });

    _Json labelParameters() => {'owner': _owner, 'id': phantom, 'slug': _third};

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

    test(
      'the real-user mutation rejects a phantom without writing labels or evidence',
      () async {
        // A malformed mutation must not count as a rejected phantom.
        const field = 'capabilityPrivateLabelSet';
        expect(_success(await owner.labelUser(_other), field), isTrue);
        _expectError(await owner.labelUser(phantom), field);
        await expectNoEvidence();
        expect(await rows(), isEmpty);
      },
    );
  }, skip: skip);
}

Object? _field(_Json reply, String name) => (reply['data'] as _Json?)?[name];

Object? _success(_Json reply, String name) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return _field(reply, name);
}

void _expectError(_Json reply, String name) {
  expect(
    reply['errors'],
    contains(contains('message')),
    reason: jsonEncode(reply),
  );
  expect(_field(reply, name), anyOf(isNull, isFalse));
}

void _expectUnavailable(_Json reply, String operation) {
  final body = jsonEncode(reply);
  for (final slug in _initial) {
    expect(body, isNot(contains(slug)));
  }
  // As for private notes, a schema or internal error is not an access denial.
  expect(
    reply['errors'],
    contains(
      containsPair(
        'extensions',
        containsPair('code', allOf(matches(r'^\d+$'), isNot('1000'))),
      ),
    ),
    reason: body,
  );
  expect(_field(reply, operation), anyOf(isNull, isFalse));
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

  Future<_Json> query(String id) => _post(
    r'query Read($id: String!) { phantomCapabilityLabels(phantomId: $id) }',
    {'id': id},
  );

  Future<List<String>> read(String id) async {
    final value = _success(await query(id), 'phantomCapabilityLabels');
    return (value! as List<Object?>).cast<String>();
  }

  Future<_Json> write(String id, List<String> slugs) => _post(
    r'''
mutation Save($id: String!, $slugs: [String!]!) {
  phantomCapabilityLabelsSet(phantomId: $id, slugs: $slugs)
}
''',
    {'id': id, 'slugs': slugs},
  );

  Future<void> save(String id, List<String> slugs) async {
    expect(
      _success(await write(id, slugs), 'phantomCapabilityLabelsSet'),
      isTrue,
    );
  }

  Future<_Json> labelUser(String id) => _post(
    r'''
mutation LabelUser($id: String!, $slugs: [String!]!) {
  capabilityPrivateLabelSet(subjectUserId: $id, slugs: $slugs)
}
''',
    {
      'id': id,
      'slugs': [_third],
    },
  );
}
