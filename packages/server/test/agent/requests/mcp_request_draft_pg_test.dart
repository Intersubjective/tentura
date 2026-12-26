@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_request_draft_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

const _tool = 'tentura_request_draft';
const _fields = {
  'title': 'Move the donated books',
  'description': 'Help take the boxes to the library and unload them.',
  'needs': ['transport', 'physical_help'],
  'primary_need': 'physical_help',
};

Future<void> main() => RequestPgFixture.register('request_draft', (fixture) {
  group('Preparing a private Request', () {
    setUp(() async {
      final data = fixture();
      await data.mcp.oauth.query(
        'DELETE FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
    });

    Future<List<String>> ownIds() async {
      final data = fixture();
      final rows = await data.mcp.oauth.query(
        'SELECT id FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
      return [for (final row in rows) row.single! as String];
    }

    Future<String> create(ConfirmationGrant grant) async {
      final result = expectApplied(
        await fixture().call(_tool, 'prepare-books', _fields, asGrant: grant),
      );
      final output = requireJsonMap(result['structuredContent']);
      expect(output['request_id'], isNotEmpty);
      return output['request_id']! as String;
    }

    test(
      'returns the saved draft with the author, text and chosen primary need',
      () async {
        final data = fixture();
        final id = await create(data.grant);
        expect(await ownIds(), [id]);
        final row = await data.row(id);
        expect(row['user_id'], data.owner);
        expect(row['kind'], 0);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
        expect(row['title'], _fields['title']);
        expect(row['description'], _fields['description']);
        expect(
          (row['needs']! as String).split(','),
          unorderedEquals(_fields['needs']! as List<String>),
        );
        expect(row['primary_need_slug'], _fields['primary_need']);
      },
    );

    test('retries reuse one draft per grant, not one per author', () async {
      final data = fixture();
      final second = await data.privacy.issue(
        scopes: requestScopes,
        state: 'another-consent',
      );
      expect(second.id, isNot(data.grant.id));
      expect(await grantOwner(data.privacy, second), data.owner);

      final firstId = await create(data.grant);
      expect(await create(data.grant), firstId);
      expect(await ownIds(), [firstId]);
      final secondId = await create(second);
      expect(secondId, isNot(firstId));
      expect(await ownIds(), unorderedEquals([firstId, secondId]));
      for (final id in [firstId, secondId]) {
        final row = await data.row(id);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expect(row['published_at'], isNull);
      }
    });

    test('editing by request ID replaces the draft text in place', () async {
      final data = fixture();
      final id = await data.seed(published: false);
      final before = await ownIds();
      expectApplied(
        await data.call(_tool, 'edit-draft', {
          'request_id': id,
          'title': _fields['title'],
          'description': _fields['description'],
        }),
      );
      expect(await ownIds(), before);
      final row = await data.row(id);
      expect(row['title'], _fields['title']);
      expect(row['description'], _fields['description']);
      expect(row['status'], BeaconStatus.draft.smallintValue);
      expect(row['published_at'], isNull);
    });
  });

  group('Preparing a complete Request draft with timing and requirements', () {
    setUp(() async {
      final data = fixture();
      await data.mcp.oauth.query(
        'DELETE FROM public.beacon WHERE user_id = @owner',
        {'owner': data.owner},
      );
    });

    for (final (label, instant) in [
      ('short timestamp', '2'),
      ('month outside the calendar', '2027-13-06T12:00:00Z'),
    ]) {
      test(
        'draft timing rejects a $label as invalid params without saving',
        () async {
          final data = fixture();
          final response = await data.call(
            requestDraftTool,
            'invalid-end',
            fullDraft(timing: {...windowTiming, 'end_at': instant}),
          );
          expect(
            refusalCodeOf(response),
            containsPair('error', -32602),
            reason: response.body,
          );
          expect(await ownRequestIds(data), isEmpty);
        },
      );
    }

    for (final (shape, timing) in [
      ('a start and end window', windowTiming),
      ('a deadline day', deadlineTiming),
    ]) {
      test(
        'a new draft with $shape stores that timing beside its requirements',
        () async {
          final data = fixture();
          final id = await saveDraft(
            data,
            'prepare-timed',
            fullDraft(timing: timing),
          );
          expect(await ownRequestIds(data), [id]);
          final row = await storedRequest(data, id);
          expect(row['user_id'], data.owner);
          expect(row['status'], BeaconStatus.draft.smallintValue);
          expect(row['published_at'], isNull);
          expect(row['title'], fullDraft()['title']);
          expect(row['description'], fullDraft()['description']);
          expectStoredRequirements(row, draftRequirements);
          expectStoredTiming(row, timing);
          // The author's read shows the same timing it stored.
          await expectPreviewTiming(data, id, timing);
        },
      );
    }

    test(
      'a deadline day sent with a start time is refused without a draft; without the start every field is stored',
      () async {
        // A deadline day means "due by the end of that day": BeaconCase
        // stores it only with an end and no start (beacon_deadline_date_shape_ck),
        // so a start, end and deadline day cannot all be kept. The tool
        // must refuse rather than drop a field and hand back an ID.
        final data = fixture();
        final timing = {...windowTiming, 'deadline_date': '2027-03-06'};
        expectRefusedWithoutRequestId(
          await data.call(
            requestDraftTool,
            'prepare-all-timing',
            fullDraft(timing: timing),
          ),
        );
        expect(await ownRequestIds(data), isEmpty);

        // Without the start the same deadline is kept, with its end time.
        final kept = {
          'end_at': windowTiming['end_at']!,
          'deadline_date': '2027-03-06',
        };
        final id = await saveDraft(
          data,
          'prepare-deadline-timing',
          fullDraft(timing: kept),
        );
        expect(await ownRequestIds(data), [id]);
        final row = await storedRequest(data, id);
        expectStoredRequirements(row, draftRequirements);
        expectStoredTiming(row, kept);
        await expectPreviewTiming(data, id, kept);
      },
    );

    test(
      'tools/list offers optional timing beside the unchanged draft fields',
      () async {
        final data = fixture();
        final tools = listedMcpTools(
          await listMcpTools(data.mcp.probe, data.grant.token),
        ).where((tool) => tool['name'] == requestDraftTool);
        expect(tools, hasLength(1));
        final input = tools.single['inputSchema']! as JsonObject;
        expect(
          (input['properties']! as JsonObject).keys,
          containsAll([
            'operation_id',
            'request_id',
            'title',
            'description',
            'needs',
            'primary_need',
            'start_at',
            'end_at',
            'deadline_date',
          ]),
        );
        // Timing stays optional: legacy calls keep working unchanged.
        expect(input['required'], ['operation_id', 'title']);
      },
    );

    test(
      'the author privately previews the draft with its text, requirements and timing',
      () async {
        final data = fixture();
        final id = await saveDraft(data, 'prepare-preview', fullDraft());
        final reader = await readToken(data, data.owner);
        final preview = readToolOutput(
          await readTool(data, reader, 'tentura_request_get', {
            'request_id': id,
          }),
        );
        expect(preview['id'], id);
        expect(readTextOf(preview['title']), fullDraft()['title']);
        expect(readTextOf(preview['description']), fullDraft()['description']);
        // tentura_request_get keeps its frozen B01 input and output, so the
        // status, requirements and timing come from the state read.
        final state = readToolOutput(
          await readTool(data, reader, 'tentura_request_state', {
            'request_id': id,
            'expand': ['requirements', 'timing'],
          }),
        );
        expect(state['status'], BeaconStatus.draft.name);
        final requirements = state['requirements']! as JsonObject;
        expect(
          requirements['items'],
          unorderedEquals([
            for (final need in draftRequirements['needs']! as List<Object?>)
              {
                'need': need,
                'primary': need == draftRequirements['primary_need'],
              },
          ]),
        );
        expect(requirements['nextCursor'], isNull);
        final timing = state['timing']! as JsonObject;
        expect(timing['startAt'], isNull);
        expect(
          DateTime.parse(timing['endAt']! as String),
          DateTime.parse(deadlineTiming['end_at']!),
        );
        expect(timing['deadlineDate'], deadlineTiming['deadline_date']);
      },
    );

    test(
      'another person is refused the draft as if it did not exist and never finds it',
      () async {
        final data = fixture();
        final id = await saveDraft(data, 'prepare-private', fullDraft());
        final stranger = await readToken(
          data,
          await createPerson(data, 'Curious neighbour'),
        );
        await expectReadLikeMissing(data, stranger, id);
        for (final filters in <JsonObject>[
          {'status': 'draft'},
          {'query': 'donated books'},
          {'query': 'donated books', 'status': 'draft'},
        ]) {
          expect(
            await searchIds(data, stranger, filters),
            isNot(contains(id)),
            reason: '$filters',
          );
        }
        // Not even a cursor hints that a hidden draft exists.
        expect(
          readToolOutput(
            await readTool(data, stranger, 'tentura_request_search', {
              'status': 'draft',
              'limit': 1,
            }),
          ),
          {'items': <Object?>[], 'nextCursor': null},
        );
        // The author still sees it.
        expect(
          await searchIds(data, await readToken(data, data.owner), {
            'status': 'draft',
          }),
          [id],
        );
      },
    );

    for (final (shape, timing) in [
      ('start and end window', windowTiming),
      ('deadline day', deadlineTiming),
    ]) {
      test(
        'a title-only edit keeps the request ID, description, requirements and $shape',
        () async {
          final data = fixture();
          final id = await saveDraft(
            data,
            'prepare-retitle',
            fullDraft(timing: timing),
          );
          final before = await ownRequestIds(data);
          const title = 'Move the donated books on Saturday';
          expectApplied(
            await data.call(requestDraftTool, 'retitle-draft', {
              'request_id': id,
              'title': title,
            }),
          );
          expect(await ownRequestIds(data), before);
          final row = await storedRequest(data, id);
          expect(row['title'], title);
          expect(row['description'], fullDraft()['description']);
          expect(row['status'], BeaconStatus.draft.smallintValue);
          expectStoredRequirements(row, draftRequirements);
          expectStoredTiming(row, timing);
          await expectPreviewTiming(data, id, timing);
        },
      );
    }

    test(
      'an edit with new requirements and timing replaces only those fields in place',
      () async {
        final data = fixture();
        final id = await saveDraft(data, 'prepare-replan', fullDraft());
        final before = await ownRequestIds(data);
        const requirements = {
          'needs': ['calls', 'writing'],
          'primary_need': 'writing',
        };
        const timing = {
          'end_at': '2027-04-02T17:00:00Z',
          'deadline_date': '2027-04-02',
        };
        expectApplied(
          await data.call(requestDraftTool, 'replan-draft', {
            'request_id': id,
            'title': fullDraft()['title'],
            ...requirements,
            ...timing,
          }),
        );
        expect(await ownRequestIds(data), before);
        final row = await storedRequest(data, id);
        expect(row['title'], fullDraft()['title']);
        expect(row['description'], fullDraft()['description']);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expectStoredRequirements(row, requirements);
        expectStoredTiming(row, timing);
      },
    );

    group('Invalid draft input saves nothing and returns no request ID', () {
      for (final (reason, invalid, valid) in <(String, JsonObject, JsonObject)>[
        (
          'a need outside the capability list',
          {
            ...fullDraft(),
            'needs': ['transport', 'teleportation'],
            'primary_need': 'transport',
          },
          fullDraft(),
        ),
        (
          'a primary need that is not among the needs',
          {...fullDraft(), 'primary_need': 'writing'},
          fullDraft(),
        ),
        (
          'an unparseable start time',
          {
            ...fullDraft(timing: windowTiming),
            'start_at': 'next Tuesday morning',
          },
          fullDraft(timing: windowTiming),
        ),
        (
          'an unparseable deadline day',
          {...fullDraft(), 'deadline_date': '20/03/2027'},
          fullDraft(),
        ),
        (
          'an impossible start day',
          {
            ...fullDraft(timing: windowTiming),
            'start_at': '2027-02-30T10:00:00Z',
          },
          fullDraft(timing: windowTiming),
        ),
        (
          'an impossible end day',
          {
            ...fullDraft(timing: windowTiming),
            'end_at': '2027-02-30T10:00:00Z',
          },
          fullDraft(timing: windowTiming),
        ),
        ('a blank title', {...fullDraft(), 'title': '   '}, fullDraft()),
      ]) {
        test(
          '$reason is refused while the corrected draft is saved',
          () async {
            final data = fixture();
            expectRefusedWithoutRequestId(
              await data.call(requestDraftTool, 'invalid-draft', invalid),
            );
            expect(await ownRequestIds(data), isEmpty);

            // The same draft without that one fault is accepted.
            final id = await saveDraft(data, 'corrected-draft', valid);
            expect(await ownRequestIds(data), [id]);
          },
        );
      }
    });

    group(
      'An impossible calendar day in an edit of a windowed draft is refused',
      () {
        for (final (reason, invalid) in <(String, JsonObject)>[
          ('an impossible start day', {'start_at': '2027-02-30T10:00:00Z'}),
          ('an impossible end day', {'end_at': '2027-02-30T10:00:00Z'}),
        ]) {
          test(
            '$reason leaves the stored draft text and window unchanged',
            () async {
              final data = fixture();
              final id = await saveDraft(
                data,
                'prepare-before-impossible-day',
                fullDraft(timing: windowTiming),
              );
              final before = await storedRequest(data, id);
              expectStoredTiming(before, windowTiming);

              expectRefusedWithoutRequestId(
                await data.call(requestDraftTool, 'impossible-day-edit', {
                  'request_id': id,
                  'title': 'Changed by a refused edit',
                  ...invalid,
                }),
              );
              final after = await storedRequest(data, id);
              expect(after, before);
              expect(after['title'], fullDraft()['title']);
              expectStoredTiming(after, windowTiming);
              expect(await ownRequestIds(data), [id]);
            },
          );
        }
      },
    );

    group('An invalid draft edit changes nothing and returns no request ID', () {
      for (final (reason, invalid) in <(String, JsonObject)>[
        (
          'a need outside the capability list',
          {
            'needs': ['transport', 'teleportation'],
            'primary_need': 'transport',
          },
        ),
        (
          'a primary need that is not among the needs',
          {'primary_need': 'writing'},
        ),
        ('an unparseable start time', {'start_at': 'next Tuesday morning'}),
        ('an unparseable deadline day', {'deadline_date': '20/03/2027'}),
        ('a blank title', {'title': '   '}),
      ]) {
        test(
          '$reason is refused and the stored draft keeps its text, requirements and timing',
          () async {
            final data = fixture();
            final id = await saveDraft(
              data,
              'prepare-before-invalid-edit',
              fullDraft(),
            );
            final before = await storedRequest(data, id);
            expectStoredTiming(before, deadlineTiming);

            expectRefusedWithoutRequestId(
              await data.call(requestDraftTool, 'invalid-edit', {
                'request_id': id,
                'title': 'Changed by a refused edit',
                ...invalid,
              }),
            );
            final after = await storedRequest(data, id);
            expect(after, before);
            expect(after['title'], fullDraft()['title']);
            expectStoredRequirements(after, draftRequirements);
            expectStoredTiming(after, deadlineTiming);
            expect(await ownRequestIds(data), [id]);
          },
        );
      }
    });

    test(
      'a retry with the same operation ID and timing returns the original draft; a changed title is refused',
      () async {
        final data = fixture();
        final arguments = fullDraft(timing: windowTiming);
        final id = await saveDraft(data, 'prepare-replay', arguments);
        expect(await saveDraft(data, 'prepare-replay', arguments), id);
        expect(await ownRequestIds(data), [id]);
        final stored = await storedRequest(data, id);

        final result = requireResult(
          await data.call(requestDraftTool, 'prepare-replay', {
            ...arguments,
            'title': 'Move the donated chairs',
          }),
        );
        expect(result['isError'], isTrue);
        expect(
          toolErrorDetails(result),
          containsPair('code', 'operation_id_reused'),
        );
        expect(await storedRequest(data, id), stored);
        expect(await ownRequestIds(data), [id]);
      },
    );

    test(
      'a draft saved under one grant is found and edited in place under another grant',
      () async {
        final data = fixture();
        final other = await data.privacy.issue(
          scopes: [...requestScopes, 'tentura.read'],
          state: 'resume-consent',
        );
        expect(other.id, isNot(data.grant.id));
        expect(await grantOwner(data.privacy, other), data.owner);

        final id = await saveDraft(data, 'prepare-resume', fullDraft());
        final found = readToolOutput(
          await data.privacy.call(
            other,
            via: data.mcp.probe,
            tool: 'tentura_request_search',
            id: null,
            arguments: {'status': 'draft'},
          ),
        );
        expect(jsonRows(found['items']).map((row) => row['id']), [id]);

        // The edit names the draft by request_id. `title` is the one field
        // the frozen schema requires on every call (required:
        // [operation_id, title]), so it is sent unchanged; only the
        // description changes.
        const description = 'Bring the boxes to the side entrance on Sunday.';
        expectApplied(
          await data.call(
            requestDraftTool,
            'resume-draft',
            {
              'request_id': id,
              'title': fullDraft()['title'],
              'description': description,
            },
            asGrant: other,
          ),
        );
        expect(await ownRequestIds(data), [id]);
        final row = await storedRequest(data, id);
        expect(row['title'], fullDraft()['title']);
        expect(row['description'], description);
        expect(row['status'], BeaconStatus.draft.smallintValue);
        expectStoredRequirements(row, draftRequirements);
        expectStoredTiming(row, deadlineTiming);
      },
    );

    const changes = {
      'title': 'Changed by the draft tool',
      'end_at': '2027-03-27T18:00:00Z',
      'deadline_date': '2027-03-27',
    };

    test(
      'a draft edit is refused for the author’s published Request, which stays open and unchanged',
      () async {
        final data = fixture();
        final published = await data.seed(published: true);
        final before = await storedRequest(data, published);
        refusalOf(
          await data.call(requestDraftTool, 'edit-published', {
            'request_id': published,
            ...changes,
          }),
        );
        final after = await storedRequest(data, published);
        expect(after, before);
        expect(after['status'], BeaconStatus.open.smallintValue);
        expect(await ownRequestIds(data), [published]);
      },
    );

    test(
      'a draft edit with a new title and deadline day updates the author’s own draft and keeps its description and requirements',
      () async {
        final data = fixture();
        final draft = await saveDraft(data, 'prepare-editable', fullDraft());
        expectApplied(
          await data.call(requestDraftTool, 'edit-draft-timing', {
            'request_id': draft,
            ...changes,
          }),
        );
        expect(await ownRequestIds(data), [draft]);
        final edited = await storedRequest(data, draft);
        expect(edited['title'], changes['title']);
        expectStoredTiming(edited, {
          'end_at': changes['end_at'],
          'deadline_date': changes['deadline_date'],
        });
        // A timing edit leaves the requirements and description alone.
        expect(edited['description'], fullDraft()['description']);
        expectStoredRequirements(edited, draftRequirements);
      },
    );

    test(
      'a draft edit of another author’s draft is refused as unavailable and leaves it unchanged',
      () async {
        final data = fixture();
        final foreign = await data.seed(published: false, foreign: true);
        final before = await storedRequest(data, foreign);
        final result = requireResult(
          await data.call(requestDraftTool, 'edit-foreign', {
            'request_id': foreign,
            ...changes,
          }),
        );
        expect(result['isError'], isTrue);
        expect(
          toolErrorDetails(result),
          containsPair('code', 'request_unavailable'),
        );
        expect(await storedRequest(data, foreign), before);
        expect(await ownRequestIds(data), isEmpty);
      },
    );

    test('saving and editing a draft delivers it to no one', () async {
      final data = fixture();
      final people = PeopleReadPgFixture(data.mcp);
      final neighbour = await createPerson(data, 'Close neighbour');
      await people.voteFor(data.owner, neighbour);
      await people.voteFor(neighbour, data.owner);
      Future<int> attentionFor(String account) async =>
          (await data.mcp.oauth.query(
                'SELECT count(*)::int FROM public.attention_occurrence_recipient '
                'WHERE account_id = @account',
                {'account': account},
              )).single.single!
              as int;
      final attentionBefore = await attentionFor(neighbour);
      // Every other account, not just the neighbour: attention occurrences
      // and notifications that mention this draft.
      Future<int> othersTouchedBy(String id) async =>
          (await data.mcp.oauth.query(
                '''
SELECT
  (SELECT count(*) FROM public.attention_occurrence_recipient r
     JOIN public.attention_occurrence o ON o.id = r.occurrence_id
    WHERE r.account_id <> @owner
      AND (o.immutable_payload::text LIKE '%' || @id || '%'
           OR o.source_event_key LIKE '%' || @id || '%'))
+ (SELECT count(*) FROM public.notification_outbox n
    WHERE n.account_id <> @owner
      AND (n.beacon_id = @id OR n.action_url LIKE '%' || @id || '%'))
''',
                {'id': id, 'owner': data.owner},
              )).single.single!
              as int;

      final id = await saveDraft(data, 'prepare-quiet', fullDraft());
      expectApplied(
        await data.call(requestDraftTool, 'edit-quiet', {
          'request_id': id,
          'title': 'Move the donated books today',
          'end_at': '2027-03-21T18:00:00Z',
          'deadline_date': '2027-03-21',
        }),
      );

      // The driver refuses a bound variable the SQL does not use.
      Future<int> count(String sql) async =>
          (await data.mcp.oauth.query(sql, {
                'id': id,
                if (sql.contains('@owner')) 'owner': data.owner,
              })).single.single!
              as int;
      expect(
        await count(
          'SELECT count(*)::int FROM public.beacon_forward_edge '
          'WHERE beacon_id = @id',
        ),
        0,
      );
      expect(
        await count(
          'SELECT count(*)::int FROM public.notification_outbox '
          'WHERE beacon_id = @id AND account_id <> @owner',
        ),
        0,
      );
      expect(await attentionFor(neighbour), attentionBefore);
      expect(await othersTouchedBy(id), 0);

      final reader = await readToken(data, neighbour);
      expect(
        await listedIds(data, reader, 'tentura_requests_list', {}),
        isNot(contains(id)),
      );
      for (final filters in <JsonObject>[
        {'query': 'donated books'},
        {'status': 'draft'},
      ]) {
        expect(await searchIds(data, reader, filters), isNot(contains(id)));
      }
    });
  });
}, grouped: true);
