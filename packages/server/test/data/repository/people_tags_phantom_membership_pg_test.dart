@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/people_tags_repository.dart';
import 'package:tentura_server/domain/entity/person_tag.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';

const _owner = 'Uptagplaceown';
const _displayName = 'Lyra Neighbour';

PersonTagMemberOp _op(String tag, String id, {required bool add}) =>
    PersonTagMemberOp(tagId: tag, personId: id, add: add, source: 0);

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PEOPLE_TAGS_PHANTOM_TEST_DB',
    defaultNamePrefix: 'tentura_test_ptag_phantom',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  group('people tags for people not on Tentura yet', () {
    late Connection writer;
    late PeopleTagsRepository repository;
    late String tag;
    var opNumber = 0;

    Future<Result> sql(String statement, Map<String, Object?> parameters) =>
        writer.execute(Sql.named(statement), parameters: parameters);

    Future<Result> scopedSql(
      String statement,
      Map<String, Object?> parameters,
    ) => writer.executeWithOwnerScopes(
      [_owner],
      Sql.named(statement),
      parameters: parameters,
    );

    Future<String> createTag(String name) async => (await repository.create(
      ownerId: _owner,
      clientOpId: 'create-${opNumber++}',
      fingerprint: name,
      name: name,
      glyph: 'T',
    )).id;

    Future<void> apply(List<PersonTagMemberOp> ops) {
      final operation = 'apply-${opNumber++}';
      return repository.applyMembers(
        ownerId: _owner,
        clientOpId: operation,
        fingerprint: operation,
        ops: ops,
      );
    }

    Future<String> createPhantom() async {
      final id = generateId('PH');
      await scopedSql(
        '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, @name)
''',
        {'id': id, 'owner': _owner, 'name': _displayName},
      );
      return id;
    }

    Future<void> seedPhantomMember(String tagId, String id) => scopedSql(
      '''
INSERT INTO public.phantom_tag_member (tag_id, owner_id, phantom_id, source)
VALUES (@tag, @owner, @id, 0)
''',
      {'tag': tagId, 'owner': _owner, 'id': id},
    );

    Future<int> revision() async =>
        (await sql(
              '''
SELECT revision FROM public.person_tag_revision WHERE owner_id = @owner
''',
              {'owner': _owner},
            )).single.single!
            as int;

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      final db = openDisposablePgDatabase(target);
      addTearDown(db.close);
      repository = PeopleTagsRepository(db);
    });

    setUp(() async {
      await writer.execute('TRUNCATE TABLE public."user" CASCADE');
      await sql(
        '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
''',
        {'id': _owner, 'key': 'key-$_owner'},
      );
      tag = await createTag('Neighbours');
    });

    for (final add in [true, false]) {
      test('${add ? 'adding' : 'removing'} a person outside Tentura sends '
          'one private hint for the committed revision', () async {
        final id = await createPhantom();
        if (!add) await seedPhantomMember(tag, id);
        final before = await revision();
        final listener = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(listener.close);

        const marker = 'end-of-tag-notifications';
        final delivered = Completer<void>();
        final payloads = <String>[];
        final subscription = listener.channels['entity_changes'].listen((raw) {
          if (raw == marker) {
            delivered.complete();
          } else {
            payloads.add(raw);
          }
        });
        addTearDown(subscription.cancel);
        await listener.execute('LISTEN entity_changes');

        await apply([_op(tag, id, add: add)]);
        // PostgreSQL delivers notifications in commit order. A marker after
        // the mutation lets the test check cardinality without a sleep.
        await writer.channels.notify('entity_changes', marker);
        await delivered.future.timeout(const Duration(seconds: 5));

        final hints = [
          for (final raw in payloads)
            if ((jsonDecode(raw) as Map<String, dynamic>)['entity'] ==
                'person_tag')
              raw,
        ];
        expect(hints, hasLength(1));
        final raw = hints.single;
        final hint = jsonDecode(raw) as Map<String, dynamic>;
        expect(hint['id'], _owner);
        expect(hint['user_ids'], [_owner]);
        final committed = await revision();
        expect(committed, greaterThan(before));
        expect(hint['revision'], committed.toString());
        expect(raw, isNot(contains(_displayName)));
        expect(raw, isNot(contains(id)));
      });
    }
  });
}
