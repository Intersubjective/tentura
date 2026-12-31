@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/person_note_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';

const _tool = 'tentura_person_update';
const _oldEmail = 'first@example.com';
const _newEmail = 'new@example.com';
const _note = 'Met at the climbing gym';
const _labels = ['pickup_delivery', 'local_knowledge'];

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PERSON_UPDATE_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_person_update',
  );
  final skip = await pgSkipReason(target);

  group('Updating a person through MCP', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;
    late String phantom;

    setUpAll(() async {
      harness = McpPgFixture(
        await startTokenFixture(
          lastInclusiveVersion: '0436',
          target,
          contactMatchHmacKeys: '1:person-update-test-key',
        ),
        requestContext: const {},
      );
      people = PeopleReadPgFixture(harness);
    });

    Future<String> seed(
      String user, {
      bool keepContacts = true,
      String email = _oldEmail,
    }) async {
      final imported = await getIt<PhantomCase>().importRows(
        ownerId: user,
        keepContacts: keepContacts,
        contacts: [
          PhantomImportRow(
            (name: 'Alice', emails: [email], phones: const []),
            note: 'Original note',
          ),
        ],
      );
      return imported.created.single.id;
    }

    setUp(() async {
      await harness.oauth.reset();
      owner = await people.createUser('Owner');
      token = await people.token(owner, scopes: ['people.write']);
      phantom = await seed(owner);
    });

    Future<http.Response> call(
      String tool,
      JsonObject arguments, {
      String? bearer,
    }) => harness.probe.post(
      'tools/call',
      token: bearer ?? token,
      revision: '2025-11-25',
      params: {'name': tool, 'arguments': arguments},
    );

    Future<JsonObject> update(
      JsonObject fields, {
      String? person,
      String operation = 'op-1',
      bool refused = false,
    }) async {
      final response = await call(_tool, {
        'operation_id': operation,
        'person_id': person ?? phantom,
        ...fields,
      });
      final result = requireResult(response);
      expect(
        result['isError'],
        refused ? isTrue : isNot(true),
        reason: response.body,
      );
      if (refused) {
        expect(toolErrorDetails(result), containsPair('code', isNotEmpty));
      }
      return result;
    }

    Future<int> usage() async {
      final rows = await harness.oauth.query(
        'SELECT coalesce(sum(count), 0) FROM public.contact_check_usage WHERE user_id = @owner',
        {'owner': owner},
      );
      return rows.single.single! as int;
    }

    Future<List<JsonObject>> rows(String sql) async => [
      for (final row in await harness.oauth.query(sql, {'id': phantom}))
        row.toColumnMap(),
    ];

    Future<List<JsonObject>> points() => rows('''
SELECT ordinal, kind, value, encode(match_hmac, 'hex') AS hmac
FROM public.phantom_contact_point WHERE phantom_id = @id ORDER BY ordinal
''');

    Future<List<JsonObject>> labels() => rows('''
SELECT owner_id, tag_slug FROM public.phantom_capability_label
WHERE phantom_id = @id ORDER BY tag_slug
''');

    Future<List<String>> notes() async => [
      for (final section in await getIt<PersonNoteCase>().read(
        owner,
        PersonSubject.phantom(phantom),
      ))
        section.body,
    ];

    // Revisions distinguish a replay from a second upsert of identical text.
    Future<JsonObject> snapshot() async => {
      'phantom': await rows('SELECT * FROM public.phantom WHERE id = @id'),
      'points': await points(),
      'notes': await rows('''
SELECT owner_id, body, revision FROM public.person_note
WHERE subject_phantom_id = @id ORDER BY owner_id
'''),
      'labels': await labels(),
    };

    test(
      'a new email identifies the existing person on import without spending a check',
      () async {
        final before = await usage();
        const emails = ['z@example.com'];
        await update({'emails': emails});
        expect(await usage(), before);

        final response = await call('tentura_people_add', {
          'operation_id': 'import-again',
          'rows': [
            {'name': 'Different name', 'emails': emails},
          ],
        });
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        final output = result['structuredContent']! as JsonObject;
        expect(output['existing'], [
          {'rowIndex': 0, 'id': phantom},
        ]);
        expect(output['created'], isEmpty);
        expect(await usage(), before);
      },
    );

    test(
      'a private contact name for a real user leaves their public name intact',
      () async {
        final peer = await people.createUser('Anna K.');
        await people.voteFor(owner, peer);
        await update({'contact_name': 'Anna from the garden'}, person: peer);
        final contact = await harness.oauth.query(
          '''
SELECT c.contact_name, u.display_name
FROM public.user_contact c JOIN public."user" u ON u.id = c.subject_id
WHERE c.viewer_id = @owner AND c.subject_id = @peer
''',
          {'owner': owner, 'peer': peer},
        );
        expect(contact.single.toList(), ['Anna from the garden', 'Anna K.']);
      },
    );

    test(
      'a contact name for a missing ID, a real user outside my Field and a '
      'user who blocked me gets one identical person_unavailable refusal and '
      'writes nothing',
      () async {
        final stranger = await people.createUser('Unrelated organizer');
        final blocker = await people.createUser('Former neighbour');
        // The blocker is otherwise in my Field: mutual votes and a shared
        // active Request, so only the block may hide them.
        await people.voteFor(owner, blocker);
        await people.voteFor(blocker, owner);
        final request = await people.createRequest(owner, 'Shared cleanup');
        await harness.oauth.query(
          'INSERT INTO public.beacon_participant '
          '(beacon_id, user_id, role, status, room_access) '
          'VALUES (@request, @person, 2, 0, 3)',
          {'request': request, 'person': blocker},
        );
        await harness.oauth.query(
          'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
          'VALUES (@blocker, @blocked, @blocker)',
          {'blocker': blocker, 'blocked': owner},
        );
        final targets = {
          'missing': generateId('U'),
          'invisible': stranger,
          'blocked': blocker,
        };

        final bodies = <String, Object?>{};
        var index = 0;
        for (final MapEntry(key: label, value: person) in targets.entries) {
          final response = await call(_tool, {
            'operation_id': 'hidden-${index++}',
            'person_id': person,
            'contact_name': 'Renamed by the agent',
          });
          final details = expectMcpRefusal(response, 'person_unavailable');
          expect(
            details,
            {'code': 'person_unavailable', 'message': 'Person is unavailable'},
            reason: '$label: ${response.body}',
          );
          expect(response.body, isNot(contains(person)), reason: label);
          bodies[label] = _withoutRpcId(response.body);
        }
        expect(
          bodies.values.toSet(),
          hasLength(1),
          reason: 'every hidden target must be refused alike: $bodies',
        );

        final written = await harness.oauth.query(
          'SELECT subject_id FROM public.user_contact WHERE viewer_id = @owner',
          {'owner': owner},
        );
        expect(written, isEmpty);
      },
    );

    test(
      'replaying the same operation writes the email, note and effects once',
      () async {
        const changes = {
          'emails': [_newEmail],
          'note': _note,
        };
        Future<List<JsonObject>> effects() async => [
          for (final row in await harness.oauth.query(
            '''
SELECT e.* FROM public.agent_operation_effect e
JOIN public.agent_grant g ON g.id = e.grant_id
WHERE g.user_id = @owner AND e.tool = @tool AND e.operation_id = 'op-1'
ORDER BY e.chunk_index, e.effect_index
''',
            {'owner': owner, 'tool': _tool},
          ))
            row.toColumnMap(),
        ];

        final first = await update(changes);
        expect((await points()).map((row) => row['value']), [
          _oldEmail,
          _newEmail,
        ]);
        expect(await notes(), [_note]);
        final saved = await snapshot();
        final recorded = await effects();
        expect(recorded, contains(containsPair('entity_id', phantom)));

        final replay = await update(changes);
        expect(replay['structuredContent'], first['structuredContent']);
        expect(await snapshot(), saved);
        expect(await effects(), recorded);
      },
    );

    test('the owner can change a phantom’s name and emoji together', () async {
      await update({'name': 'Alicia', 'emoji': '🌻'});
      expect(
        await rows(
          'SELECT display_name, emoji FROM public.phantom WHERE id = @id',
        ),
        [
          {'display_name': 'Alicia', 'emoji': '🌻'},
        ],
      );
    });

    test(
      'adding an email keeps the earlier point and stores the new value and HMAC',
      () async {
        final original = (await points()).single;
        expect(original['value'], _oldEmail);
        await update({
          'emails': [_newEmail],
        });
        expect(await points(), [
          original,
          allOf(
            containsPair('kind', 'email'),
            containsPair('value', _newEmail),
            containsPair('hmac', hasLength(64)),
          ),
        ]);
      },
    );

    test(
      'an email already present by HMAC alone does not create another point',
      () async {
        phantom = await seed(
          owner,
          keepContacts: false,
          email: 'hidden@example.com',
        );
        final before = await points();
        expect(before, [containsPair('value', isNull)]);
        await update({
          'emails': ['hidden@example.com'],
        });
        expect(await points(), before);
      },
    );

    test(
      'a saved note is readable as the owner’s private phantom note',
      () async {
        await update({'note': _note});
        expect(await notes(), [_note]);
      },
    );

    test(
      'a 4001-character note is refused without replacing the saved note',
      () async {
        expect(await notes(), ['Original note']);
        await update({'note': 'x' * 4001}, refused: true);
        expect(await notes(), ['Original note']);
      },
    );

    test(
      'taxonomy inputs cannot replace private labels or create evidence',
      () async {
        expect(await labels(), isEmpty);
        await people.ownerWrite(
          owner,
          'INSERT INTO public.phantom_capability_label (owner_id, phantom_id, tag_slug) '
          "VALUES (@owner, @id, 'translation')",
          {'owner': owner, 'id': phantom},
        );
        final before = await snapshot();
        await update({'capabilities': _labels}, refused: true);
        expect(await snapshot(), before);
        expect(await labels(), [
          {'owner_id': owner, 'tag_slug': 'translation'},
        ]);
        expect(
          await harness.oauth.query(
            'SELECT 1 FROM public.person_capability_event',
          ),
          isEmpty,
        );
      },
    );

    for (final change in const <String, Object>{
      'name': 'Alicia',
      'emails': [_newEmail],
      'note': _note,
      'capabilities': _labels,
    }.entries) {
      test('another user cannot change a phantom’s ${change.key}', () async {
        final other = await people.createUser('Other owner');
        phantom = await seed(other);
        final before = await snapshot();
        await update({change.key: change.value}, refused: true);
        expect(await snapshot(), before);
      });
    }

    test(
      'reusing an operation ID with changed arguments preserves the first edit',
      () async {
        await update({'name': 'Alicia', 'note': _note});
        expect(await notes(), [_note]);
        expect(
          await rows('SELECT display_name FROM public.phantom WHERE id = @id'),
          [
            {'display_name': 'Alicia'},
          ],
        );
        final saved = await snapshot();
        final refusal = await update({
          'name': 'Ally',
          'note': 'Changed',
        }, refused: true);
        expect(
          toolErrorDetails(refusal),
          containsPair('code', 'operation_id_reused'),
        );
        expect(await snapshot(), saved);
      },
    );

    test(
      'a read-only grant is challenged for people.write before editing',
      () async {
        final readOnly = await people.token(owner);
        final before = await snapshot();
        final response = await call(_tool, {
          'operation_id': 'read-only',
          'person_id': phantom,
          'name': 'Alicia',
        }, bearer: readOnly);
        requireInsufficientScope(response, 'people.write');
        expect(await snapshot(), before);
      },
    );

    test(
      'the tool requires an operation ID before accepting an edit',
      () async {
        final tools = listedMcpTools(await listMcpTools(harness.probe, token));
        expect(
          tools,
          contains(
            allOf(
              containsPair('name', _tool),
              containsPair(
                'inputSchema',
                containsPair('required', contains('operation_id')),
              ),
            ),
          ),
        );
        final before = await snapshot();
        final response = await call(_tool, {
          'person_id': phantom,
          'name': 'Alicia',
        });
        requireRpcError(response, -32602);
        expect(await snapshot(), before);
      },
    );
  }, skip: skip);
}

Object? _withoutRpcId(String body) {
  final decoded = jsonDecode(body);
  return decoded is Map<String, Object?>
      ? jsonEncode({...decoded}..remove('id'))
      : body;
}
