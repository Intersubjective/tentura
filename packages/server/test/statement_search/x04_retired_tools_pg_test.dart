@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import '../agent/evals/eval_test_support.dart';
import '../agent/evals/request_eval_grader_test_support.dart';
import '../agent/evals/todos_to_requests_test_support.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/token/oauth_token_pg_fixture.dart';
import '../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../agent/mcp/mcp_coverage_fixture.dart'
    show beforeCloseConfirmation, beforeHideAndTrustOptions, beforeToolHelp;
import '../agent/mcp/mcp_knowledge_pg_fixture.dart';
import '../agent/mcp/mcp_parity_ci_pg_test.dart' as parity;
import '../agent/mcp/mcp_parity_fixture.dart' as audit;
import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';
import '../agent/mcp/mcp_tool_error_fixture.dart';
import '../agent/posts/mcp_post_create_request_fixture.dart' show PostCircle;
import '../agent/requests/mcp_child_fixture.dart' show appChild;
import '../agent/requests/mcp_request_draft_pg_fixture.dart'
    show windowTiming, storedRequest, expectStoredTiming;
import '../agent/requests/mcp_forward_reads_fixture.dart';
import '../agent/requests/mcp_request_lifecycle_fixture.dart' as life;
import '../agent/requests/mcp_request_review_fixture.dart' show Review;
import '../support/field_search_api.dart' show hits, peopleGroup;
import 'search_mcp_fixture.dart';
import 'statement_mcp_fixture.dart';

part 'retired_tool_contract.dart';
part 'retired_tool_journeys.dart';

const _revisions = [legacyRevision, currentRevision];
const _taxonomy = [
  'person_capability_event',
  'phantom_capability_label',
  'capability_routing_mute',
  'invite_seed_prompt_state',
  'capability_evidence_edge',
];

// Last supported call shapes, independent of the regenerated snapshot.
Map<String, JsonObject> _formerCalls(String peer) => {
  'tentura_person_private_labels': {'person_id': peer},
  'tentura_person_private_labels_set': {
    'person_id': peer,
    'slugs': ['pets'],
    'operation_id': 'private-labels',
  },
  'tentura_capability_set_viewer_visible': {
    'person_id': peer,
    'slugs': ['pets'],
    'operation_id': 'visibility',
  },
  'tentura_seed_routing_attestation': {
    'person_id': peer,
    'slugs': ['pets'],
    'operation_id': 'attest',
  },
  'tentura_person_tag_evidence': {'person_id': peer, 'tag': 'pets'},
  'tentura_invite_prompt_states': {
    'subject_ids': [peer],
  },
  'tentura_invite_seed_prompt_answer': {
    'subject_id': peer,
    'slugs': ['pets'],
    'operation_id': 'answer',
  },
  'tentura_invite_seed_prompt_skip': {
    'subject_id': peer,
    'operation_id': 'skip',
  },
  'tentura_routing_mutes': {},
  'tentura_routing_mute_set': {
    'slug': 'pets',
    'muted': true,
    'operation_id': 'mute',
  },
  'tentura_request_review_revoke': {
    'request_id': audit.legacyCallRequest,
    'user_id': peer,
    'tag': 'pets',
    'operation_id': 'revoke',
  },
};
final _removed = _formerCalls(audit.legacyCallPerson).keys.toSet();

Future<JsonObject> _rows(KnowledgeViewer actor, List<String> tables) async => {
  for (final table in tables) table: await actor.rows(table),
};

Future<List<JsonObject>> _list(
  McpPgFixture api,
  String token,
  String version,
) async => jsonRows(
  requireResult(
    await api.probe.post('tools/list', token: token, revision: version),
  )['tools'],
);

Future<void> main() async {
  _artifacts();
  await McpPgFixture.register('surviving_contract', (fixture) {
    test(
      'only surviving schemas and recorded calls dispatch and pass the live checkout audit',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        final frozen =
            _json(audit.legacySchemaSnapshot)['tools']! as JsonObject;
        final live = await _list(api, token, legacyRevision);
        expect(live.map((e) => e['name']), unorderedEquals(frozen.keys));
        for (final tool in live) {
          final entry = frozen[tool['name']]! as JsonObject;
          for (final key in ['inputSchema', 'outputSchema']) {
            expect(tool[key], entry[key], reason: '${tool['name']} $key');
          }
        }
        parity.expectLegacyPayloadContract();
        await parity.expectLegacyCalls(api);
        final result = await audit.runChecker([]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stdout, contains('problems: 0'));
        expect(frozen.keys.where(_removed.contains), isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 9)),
    );
  }, beforeStart: parity.installLegacyCallStorage);
  await McpPgFixture.register('taxonomy_free_registry', (fixture) {
    for (final version in _revisions) {
      test(
        '$version discovery retains exactly the non-taxonomy tools and scopes for full and every single grant',
        () async {
          final api = fixture();
          final prior = _json(
            'test/statement_search/previous_tool_scopes.json',
          );
          final differences = <String>[];
          for (final grant in ['full', ...authorizeScopes]) {
            final scopes = grant == 'full' ? authorizeScopes : [grant];
            final token = (await api.issue(scopes: scopes)).access;
            final tools = await _list(api, token, version);
            final expected = {
              for (final e in prior.entries)
                if (e.key.isEmpty || e.key.split(',').every(scopes.contains))
                  for (final name in e.value! as List)
                    if (!_removed.contains(name))
                      name: (e.key.split(',')..sort()).join(','),
            };
            final actual = {
              for (final tool in tools)
                tool['name']:
                    ((tool['scopes']! as List).cast<String>().toList()..sort())
                        .join(','),
            };
            expect(actual.length, tools.length);
            for (final name in {...expected.keys, ...actual.keys}) {
              if (expected[name] != actual[name])
                differences.add(
                  '$grant: $name ${expected[name]} -> ${actual[name]}',
                );
            }
            if (grant == 'full') _checkFields(tools, differences);
          }
          expect(differences, isEmpty);
        },
      );
      for (final replay in [false, true]) {
        test(
          '$version refuses ${replay ? 'completed taxonomy writes without replay' : 'all former taxonomy names'} before any effect',
          () async {
            final api = fixture();
            final people = PeopleReadPgFixture(api);
            final actor = await KnowledgeViewer.create(
              api,
              await people.createUser('Owner'),
              scopes: authorizeScopes,
            );
            final peer = await people.createUser('Peer');
            await people.voteFor(actor.id, peer);
            await people.voteFor(peer, actor.id);
            final failures = <String>[];
            for (final MapEntry(key: name, value: args) in _formerCalls(
              peer,
            ).entries) {
              final op = args['operation_id'];
              if (replay) {
                if (op == null) continue;
                // A completed operation stores only its durable IDs or counts.
                final result = switch (op) {
                  'mute' => {'muted_count': 1},
                  'revoke' => {'request_id': audit.legacyCallRequest},
                  'answer' || 'skip' => {'id': peer},
                  _ => {'person_id': peer},
                };
                await api.oauth.query(
                  '''INSERT INTO public.agent_operation
         (grant_id,tool,operation_id,args_hash,state,result,fence,created_at,updated_at)
         VALUES (@grant::uuid,@tool,@op,@digest,'done',@result::jsonb,1,now(),now())''',
                  {
                    'grant': actor.grant,
                    'tool': name,
                    'op': op,
                    'digest': agentOperationArgumentHash(args),
                    'result': jsonEncode(result),
                  },
                );
              }
              const tables = [
                ..._taxonomy,
                'agent_operation',
                'agent_operation_effect',
              ];
              final before = await _rows(actor, tables);
              final response = await api.probe.post(
                'tools/call',
                revision: version,
                token: actor.token,
                params: {
                  'name': name,
                  'arguments': {
                    ...args,
                    if (const [
                      'visibility',
                      'attest',
                      'answer',
                      'revoke',
                    ].contains(op))
                      'confirm': true,
                  },
                },
              );
              expect(response.statusCode, 200, reason: response.body);
              final body = jsonDecode(response.body) as JsonObject;
              if (body['error'] case {
                'code': -32602,
                'message': 'Unknown tool',
              }) {
                expect(body, isNot(contains('result')));
              } else {
                failures.add('$name: ${body['error'] ?? 'returned a result'}');
              }
              final after = await _rows(actor, tables);
              for (final key in tables) {
                if (!equals(before[key]).matches(after[key], {}))
                  failures.add('$name changed $key');
              }
            }
            expect(failures, isEmpty);
          },
        );
      }
    }
    _todoGrades(fixture);
    _guides(fixture);
  }, lastInclusiveVersion: '0436');
  await _journeys();
}
