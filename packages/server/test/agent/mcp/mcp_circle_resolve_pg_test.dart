@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/account_limit_override_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _add = 'tentura_people_add';
const _check = 'tentura_contacts_check';
const _alice = {
  'name': 'Alice',
  'emails': ['alice@example.com'],
  'client_key': 'k-alice',
};

JsonObject _person(String key, String email, {String name = 'Alex'}) => {
  'name': name,
  'emails': [email],
  'client_key': key,
};

String _created(JsonObject result, {int index = 0}) {
  expect(result['created'], [
    {'rowIndex': index, 'id': isA<String>().having((s) => s, 'id', isNotEmpty)},
  ]);
  return jsonRows(result['created']).single['id']! as String;
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_CIRCLE_RESOLVE_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_circle_resolve',
  );
  final skip = await pgSkipReason(target);

  group('Selected circle resolution', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;

    setUpAll(() async {
      harness = McpPgFixture(
        await startTokenFixture(
          target,
          contactMatchHmacKeys: '1:circle-resolution-test-key',
        ),
        requestContext: const {},
      );
      people = PeopleReadPgFixture(harness);
    });

    Future<String> authorize(String user) async {
      // Each consent fixture uses the same OAuth state.
      await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
      return people.token(user, scopes: tokenScopes);
    }

    setUp(() async {
      await harness.oauth.reset();
      owner = await people.createUser('Organizer');
      token = await authorize(owner);
    });

    Future<void> expectPrivate(String user) async {
      final rows = await harness.oauth.query(
        '''
SELECT (SELECT count(*) FROM public.vote_user WHERE subject = @user),
       (SELECT count(*) FROM public.phantom WHERE owner_id = @user
        AND (merged_at IS NOT NULL OR merged_user_id IS NOT NULL))
''',
        {'user': user},
      );
      expect(rows.single.toList(), [
        0,
        0,
      ], reason: 'No votes or merges for $user');
    }

    tearDown(() => expectPrivate(owner));

    Future<JsonObject> add(
      String operation,
      List<JsonObject> rows, {
      bool dryRun = false,
      String? access,
    }) async => readToolOutput(
      await callPeopleReadTool(harness, access ?? token, _add, {
        'operation_id': operation,
        'rows': rows,
        if (dryRun) 'dry_run': true,
      }),
    );

    String appToken() => getIt<AuthCase>().issueAccessToken(owner).rawToken;

    Future<List<List<Object?>>> contacts([String? user]) async => [
      for (final row in await harness.oauth.query(
        '''
SELECT p.id, p.display_name, c.kind, c.value
FROM public.phantom p
LEFT JOIN public.phantom_contact_point c ON c.phantom_id = p.id
WHERE p.owner_id = @owner ORDER BY p.id, c.value
''',
        {'owner': user ?? owner},
      ))
        row.toList(),
    ];

    Future<List<List<Object?>>> effects(String operation) async => [
      for (final row in await harness.oauth.query(
        '''
SELECT e.entity_id, e.outcome FROM public.agent_operation_effect e
JOIN public.agent_grant g ON g.id = e.grant_id
WHERE g.user_id = @owner AND e.tool = @tool AND e.operation_id = @operation
''',
        {'owner': owner, 'tool': _add, 'operation': operation},
      ))
        row.toList(),
    ];

    Future<JsonObject> counts() async {
      final rows = await harness.oauth.query(
        '''
WITH owned AS (SELECT id FROM public.phantom WHERE owner_id = @owner),
     grants AS (SELECT id FROM public.agent_grant WHERE user_id = @owner)
SELECT (SELECT count(*) FROM owned) AS phantoms,
       (SELECT count(*) FROM public.phantom_contact_point
        WHERE phantom_id IN (SELECT id FROM owned)) AS points,
       (SELECT count(*) FROM public.person_note WHERE owner_id = @owner) AS notes,
       (SELECT count(*) FROM public.phantom_tag_member WHERE owner_id = @owner) AS tags,
       (SELECT count(*) FROM public.agent_operation
        WHERE grant_id IN (SELECT id FROM grants)) AS operations,
       (SELECT count(*) FROM public.agent_operation_effect
        WHERE grant_id IN (SELECT id FROM grants)) AS effects
''',
        {'owner': owner},
      );
      return rows.single.toColumnMap();
    }

    Future<JsonObject> personCounts() async {
      final totals = await counts();
      return {'phantoms': totals['phantoms'], 'points': totals['points']};
    }

    Future<void> revoke() async {
      await harness.oauth.query(
        'UPDATE public.agent_grant SET revoked_at = clock_timestamp() '
        'WHERE user_id = @owner AND revoked_at IS NULL',
        {'owner': owner},
      );
    }

    test(
      'a retry and a fresh operation keep the same private person',
      () async {
        final first = await add('op-1', [_alice]);
        final id = _created(first);
        expect(first['existing'], isEmpty);
        expect(await add('op-1', [_alice]), first);
        final next = await add('op-2', [_alice]);
        expect(next['created'], isEmpty);
        expect(next['existing'], [
          {'rowIndex': 0, 'id': id},
        ]);
        expect(await contacts(), [
          [id, 'Alice', 'email', 'alice@example.com'],
        ]);
        expect(await personCounts(), {'phantoms': 1, 'points': 1});
        expect(await effects('op-1'), [
          [id, 'created'],
        ]);
        expect(await effects('op-2'), [
          [id, 'skipped'],
        ]);
      },
    );

    test(
      'another owner can reuse the key without seeing the first person',
      () async {
        final id = _created(await add('op-1', [_alice]));
        final other = await people.createUser('Second organizer');
        final result = await add('op-1', [
          _person('k-alice', 'b-alice@example.com', name: 'Alice'),
        ], access: await authorize(other));
        final second = _created(result);
        expect(second, isNot(id));
        expect(jsonEncode(result), isNot(contains(id)));
        expect(await contacts(other), [
          [second, 'Alice', 'email', 'b-alice@example.com'],
        ]);
        expect(await contacts(), [
          [id, 'Alice', 'email', 'alice@example.com'],
        ]);
        await expectPrivate(other);
      },
    );

    test(
      'a changed email conflicts and preserves edits made in the app',
      () async {
        final id = _created(await add('original', [_alice]));
        await harness.expectMutationSuccess(
          appToken(),
          'mutation { phantomUpdate(id: "$id", name: "Ally") }',
          'phantomUpdate',
        );
        final result = await add('changed', [
          _person('k-alice', 'alice.new@example.com', name: 'Alice'),
        ]);
        expect(result['conflicts'], [
          {'rowIndex': 0, 'id': id, 'reason': 'changed_email'},
        ]);
        expect(result['created'], isEmpty);
        expect(result['existing'], isEmpty);
        expect(await contacts(), [
          [id, 'Ally', 'email', 'alice@example.com'],
        ]);
        expect(await personCounts(), {'phantoms': 1, 'points': 1});
        // Both calls must be logged. A conflict need not produce an entity
        // effect, but the original write must have exactly one creation.
        final audit = await harness.oauth.query(
          '''
SELECT o.operation_id, o.state, count(*) FILTER (WHERE e.outcome = 'created')
FROM public.agent_operation o
JOIN public.agent_grant g ON g.id = o.grant_id
LEFT JOIN public.agent_operation_effect e USING (grant_id, tool, operation_id)
WHERE g.user_id = @owner AND o.tool = @tool
  AND o.operation_id IN ('original', 'changed')
GROUP BY o.grant_id, o.operation_id, o.state
''',
          {'owner': owner, 'tool': _add},
        );
        expect(
          audit.map((row) => row.toList()),
          unorderedEquals([
            ['original', 'done', 1],
            ['changed', 'done', 0],
          ]),
        );
      },
    );

    test(
      'a different key cannot claim a saved address or learn its id',
      () async {
        final id = _created(await add('original', [_alice]));
        final before = await personCounts();
        final result = await add('shared', [
          _person('k-boris', 'alice@example.com', name: 'Boris'),
        ]);
        expect(result['conflicts'], [
          {'rowIndex': 0, 'reason': 'shared_address'},
        ]);
        expect(result['created'], isEmpty);
        expect(result['existing'], isEmpty);
        expect(jsonEncode(result), isNot(contains(id)));
        expect(await personCounts(), before);
        expect(await contacts(), [
          [id, 'Alice', 'email', 'alice@example.com'],
        ]);
      },
    );

    test(
      'both keys sharing a new address conflict before either is saved',
      () async {
        final before = await personCounts();
        final result = await add('shared', [
          _alice,
          _person('k-boris', 'alice@example.com', name: 'Boris'),
        ]);
        expect(
          result['conflicts'],
          unorderedEquals([
            for (final index in [0, 1])
              {'rowIndex': index, 'reason': 'shared_address'},
          ]),
        );
        expect(result['created'], isEmpty);
        expect(result['existing'], isEmpty);
        expect(await personCounts(), before);
        expect(await contacts(), isEmpty);
      },
    );

    test('names never collapse keyed or name-only people', () async {
      final result = await add('two', [
        _person('a1', 'alex1@example.com'),
        _person('a2', 'alex2@example.com'),
      ]);
      final rows = jsonRows(result['created']);
      expect(rows.map((r) => r['rowIndex']), unorderedEquals([0, 1]));
      final ids = rows.map((r) => r['id']).toSet();
      expect(ids, hasLength(2));
      final third = _created(
        await add('third', [
          const {'name': 'Alex'},
        ]),
      );
      expect(ids, isNot(contains(third)));
      expect(
        await contacts(),
        unorderedEquals([
          for (final row in rows)
            [
              row['id'],
              'Alex',
              'email',
              if (row['rowIndex'] == 0)
                'alex1@example.com'
              else
                'alex2@example.com',
            ],
          [third, 'Alex', null, null],
        ]),
      );
    });

    Future<void> expectLimits(JsonObject result, {required int active}) async {
      final limitsRead = await harness.graphqlSuccess(
        appToken(),
        '{ myEffectiveLimits { activePhantomCap contactCheckDaily } }',
        'myEffectiveLimits',
      );
      final ui = limitsRead! as JsonObject;
      final cap = ui['activePhantomCap']! as int;
      expect(result['limits'], isA<JsonObject>());
      final limits = result['limits']! as JsonObject;
      // The contract specifies the value but not the spelling of this field.
      final slots = limits.keys.where(
        (key) => key.contains('phantom') && key.contains('remaining'),
      );
      expect(
        slots,
        hasLength(1),
        reason: 'Remaining active phantom slots: $limits',
      );
      expect(limits, {
        'active_phantom_cap': cap,
        'contact_check_daily': ui['contactCheckDaily'],
        slots.single: cap - active,
      });
    }

    // Only the private classification, the app import's account-free
    // "Already on Tentura" hint (M5) and the owner's numeric limits may
    // accompany a saved row.
    Future<JsonObject> privateCreation(
      JsonObject result,
      int active, {
      bool onTentura = false,
    }) async {
      expect(result, {
        'created': [
          {
            'rowIndex': 0,
            'id': isA<String>(),
            if (onTentura)
              'hint': 'Already on Tentura — send them an invite yourself.',
          },
        ],
        'existing': <JsonObject>[],
        'conflicts': <JsonObject>[],
        'refused': <JsonObject>[],
        'limits': isA<JsonObject>(),
      });
      await expectLimits(result, active: active);
      return jsonRows(result['created']).single;
    }

    Future<String> verified(String email, {required bool discoverable}) async {
      final id = await people.createUser('Private account');
      final hash = getIt<Env>().contactMatchKeyRing.hashNormalizedEmailForWrite(
        email,
      );
      await harness.oauth.query(
        '''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES (@contact, @id, 'email', @email, 'email', decode(@hash, 'hex'), @version)
''',
        {
          'contact': generateId('V'),
          'id': id,
          'email': email,
          'hash': hash.digest.toString(),
          'version': hash.version,
        },
      );
      await harness.oauth.query(
        'INSERT INTO public.user_privacy_setting (user_id, enabled) VALUES (@id, @enabled)',
        {'id': id, 'enabled': discoverable},
      );
      // Owner resets keep accounts: later tests must not match this email.
      addTearDown(
        () => harness.oauth.query(
          'DELETE FROM public.account_verified_contact WHERE account_id = @id',
          {'id': id},
        ),
      );
      return id;
    }

    Future<JsonObject> check(List<String> emails) async => readToolOutput(
      await callPeopleReadTool(harness, token, _check, {'emails': emails}),
    );

    test(
      'private creation hints only a discoverable account and never identifies an account',
      () async {
        const emails = [
          'visible@example.com',
          'hidden@example.com',
          'absent@example.com',
        ];
        final visible = await verified(emails[0], discoverable: true);
        final hidden = await verified(emails[1], discoverable: false);
        expect((await check(emails))['results'], [
          {'email': emails[0], 'result': 'on_tentura'},
          {'email': emails[1], 'result': 'not_found'},
          {'email': emails[2], 'result': 'not_found'},
        ]);
        final entries = <JsonObject>[];
        for (final (index, email) in emails.indexed) {
          final result = await add('save-$index', [
            _person('key-$index', email),
          ]);
          entries.add(
            await privateCreation(result, index + 1, onTentura: index == 0),
          );
        }
        final ids = entries.map((entry) => entry['id']).toSet();
        expect(ids, hasLength(emails.length));
        expect(ids, isNot(contains(visible)));
        expect(ids, isNot(contains(hidden)));
        // A hidden account is indistinguishable from an absent one.
        for (final entry in entries.skip(1)) {
          expect({...entry}..remove('id'), {'rowIndex': 0});
        }
        expect(
          await contacts(),
          unorderedEquals([
            for (final (index, email) in emails.indexed)
              [entries[index]['id'], 'Alex', 'email', email],
          ]),
        );
      },
    );

    test(
      'an unanswered lookup does not prevent saving or imply absence',
      () async {
        await insertAccountLimitOverride(
          harness.oauth.writer,
          owner,
          contactCheckDaily: 1,
        );
        await verified('alice@example.com', discoverable: true);
        expect((await check(['spent@example.com']))['results'], [
          {'email': 'spent@example.com', 'result': 'not_found'},
        ]);
        expect((await check(['alice@example.com']))['results'], [
          {'email': 'alice@example.com', 'result': 'unknown'},
        ]);
        final result = await add('unanswered', [_alice]);
        expect(
          jsonEncode(result),
          isNot(
            matches(
              RegExp(
                'not[ _-]?found|absen(ce|t)|no[ _-]?account|unregistered',
                caseSensitive: false,
              ),
            ),
          ),
          reason: 'Quota exhaustion is not evidence that an account is absent',
        );
        final entry = await privateCreation(result, 1);
        expect(await contacts(), [
          [entry['id'], 'Alice', 'email', 'alice@example.com'],
        ]);
      },
    );

    test(
      'preview classifies mixed rows without consuming the operation or writing private details',
      () async {
        final id = _created(await add('seed', [_alice]));
        final boris = _created(
          await add('second', [
            _person('k-boris', 'boris@example.com', name: 'Boris'),
          ]),
        );
        final tag = await people.createTag(owner, 'Gardening');
        await insertAccountLimitOverride(
          harness.oauth.writer,
          owner,
          phantomActiveCap: 3,
        );
        final rows = [
          _alice,
          _person('k-boris', 'changed@example.com', name: 'Boris'),
          {
            ..._person('a1', 'alex@example.com'),
            'note': 'Planning the garden',
            'tagIds': [tag],
          },
          _person('a2', 'next@example.com'),
        ];
        final before = await counts();
        final preview = await add('mixed', rows, dryRun: true);
        expect(await counts(), before);
        expect(preview['existing'], [
          {'rowIndex': 0, 'id': id},
        ]);
        expect(preview['conflicts'], [
          {'rowIndex': 1, 'id': boris, 'reason': 'changed_email'},
        ]);
        expect(preview['created'], [
          {'rowIndex': 2},
        ]);
        expect(preview['refused'], [
          {'rowIndex': 3, 'reason': 'cap_reached'},
        ]);
        final committed = await add('mixed', rows);
        final created = _created(committed, index: 2);
        expect((await effects('mixed')).where((row) => row.last == 'created'), [
          [created, 'created'],
        ]);
        for (final field in ['existing', 'conflicts', 'refused']) {
          expect(committed[field], preview[field], reason: field);
        }
        // An MCP add applies only the selected tag, never an unrequested
        // Imported tag. Check the actual recipient of the membership.
        final memberships = await harness.oauth.query(
          '''
SELECT t.name FROM public.phantom_tag_member m
JOIN public.person_tag t ON t.id = m.tag_id AND t.owner_id = m.owner_id
WHERE m.owner_id = @owner AND m.phantom_id = @created
''',
          {'owner': owner, 'created': created},
        );
        expect(
          memberships.map((row) => row.single),
          unorderedEquals(['Gardening']),
        );
        expect((await counts())['tags'], 1);
        final note = await harness.graphqlSuccess(appToken(), '''
{ personNote(subjectPhantomId: "$created") { subjectPhantomId phantomName body } }
''', 'personNote');
        expect(note, [
          {
            'subjectPhantomId': created,
            'phantomName': 'Alex',
            'body': 'Planning the garden',
          },
        ]);
        final after = await counts();
        expect(await add('mixed', rows), committed);
        expect(await counts(), after);
      },
    );

    test('revoking access after preview prevents the private write', () async {
      final before = await counts();
      final preview = await add('pending', [_alice], dryRun: true);
      expect(preview['created'], [
        {'rowIndex': 0},
      ]);
      await revoke();
      expectMcpUnauthenticated(
        await callPeopleReadTool(harness, token, _add, {
          'operation_id': 'pending',
          'rows': [_alice],
        }),
      );
      expect(await counts(), before);
    });

    test(
      'default limits follow the app and legacy email imports still match',
      () async {
        const row = {
          'name': 'Alice',
          'emails': ['alice@example.com'],
        };
        final result = await add('legacy', [row]);
        final id = _created(result);
        await expectLimits(result, active: 1);
        final preview = await add('again', [row], dryRun: true);
        await expectLimits(preview, active: 1);
        final existing = await add('again', [row]);
        expect(existing['existing'], [
          {'rowIndex': 0, 'id': id},
        ]);
        expect(existing['created'], isEmpty);
        expect(await effects('legacy'), [
          [id, 'created'],
        ]);
        expect(await effects('again'), [
          [id, 'skipped'],
        ]);
        await expectLimits(existing, active: 1);
      },
    );

    test(
      'one remaining slot admits one row and reports both refusals at the owner limits',
      () async {
        final known = await people.createPhantom(owner, 'Already here');
        await insertAccountLimitOverride(
          harness.oauth.writer,
          owner,
          phantomActiveCap: 2,
          contactCheckDaily: 7,
        );
        final rows = [
          for (var i = 0; i < 3; i++) _person('a$i', 'alex$i@example.com'),
        ];
        final preview = await add('last-slot', rows, dryRun: true);
        expect(preview['created'], [
          {'rowIndex': 0},
        ]);
        expect((await counts())['phantoms'], 1);
        await expectLimits(preview, active: 1);
        final result = await add('last-slot', rows);
        final id = _created(result);
        for (final output in [preview, result]) {
          expect(output['existing'], isEmpty);
          expect(output['conflicts'], isEmpty);
          expect(output['refused'], [
            {'rowIndex': 1, 'reason': 'cap_reached'},
            {'rowIndex': 2, 'reason': 'cap_reached'},
          ]);
        }
        expect(
          await contacts(),
          unorderedEquals([
            [known, 'Already here', null, null],
            [id, 'Alex', 'email', 'alex0@example.com'],
          ]),
        );
        expect((await counts())['phantoms'], 2);
        expect(await effects('last-slot'), [
          [id, 'created'],
        ]);
        await expectLimits(result, active: 2);
      },
    );

    group('Selected circle tool schemas', () {
      Future<JsonObject> schema(String name) async {
        final tools = listedMcpTools(await listMcpTools(harness.probe, token));
        return tools.singleWhere((tool) => tool['name'] == name);
      }

      JsonObject properties(Object? schema) =>
          (schema! as JsonObject)['properties']! as JsonObject;

      JsonObject items(Object? field) {
        expect(field, containsPair('type', 'array'));
        return (field! as JsonObject)['items']! as JsonObject;
      }

      test(
        'contact keys can accompany email checks without replacing legacy input',
        () async {
          final tool = await schema(_check);
          final input = tool['inputSchema']! as JsonObject;
          final fields = properties(input);
          expect(items(fields['emails']), containsPair('type', 'string'));
          expect(fields, contains('contacts'));
          final contact = items(fields['contacts']);
          for (final field in ['client_key', 'email']) {
            expect(properties(contact)[field], containsPair('type', 'string'));
          }
          expect(input['required'] ?? const [], isNot(contains('emails')));
          expect(input['required'] ?? const [], isNot(contains('contacts')));
          final result = items(properties(tool['outputSchema'])['results']);
          expect(
            properties(result)['client_key'],
            containsPair('type', 'string'),
          );
          expect(result['required'] ?? const [], isNot(contains('client_key')));
        },
      );

      test(
        'people imports advertise optional keys, preview and incremental outcomes',
        () async {
          final tool = await schema(_add);
          final input = tool['inputSchema']! as JsonObject;
          final fields = properties(input);
          expect(fields, contains('dry_run'));
          expect(fields['dry_run'], containsPair('type', 'boolean'));
          expect(input['required'], isNot(contains('dry_run')));
          final row = items(fields['rows']);
          expect(properties(row)['client_key'], containsPair('type', 'string'));
          expect(row['required'], isNot(contains('client_key')));
          final output = properties(tool['outputSchema']);
          expect(
            items(output['created'])['required'] ?? const [],
            isNot(contains('id')),
          );
          for (final field in ['conflicts', 'refused']) {
            expect(
              properties(items(output[field])).keys,
              containsAll(['rowIndex', 'reason']),
            );
          }
          expect(
            properties(output['limits']).keys,
            containsAll(['active_phantom_cap', 'contact_check_daily']),
          );
        },
      );
    });
  }, skip: skip);
}
