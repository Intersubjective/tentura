@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_knowledge_pg_fixture.dart'
    show KnowledgeViewer, knowledgeHasuraSkipReason, startKnowledgeHasura;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

// The author of a Post reads who answered it first over MCP, the same user
// IDs the app's PostFirstResponsesFetch shows the author, in a stable order.
// Anyone else gets the refusal of an unknown Post, with no IDs or count.
Future<void> main() async {
  // The wrapped server-files landing run requires Docker (and fails rather
  // than skipping without it). Dockerless CI shards still run the seeded
  // projection and denial tests; they are not evidence of Hasura parity.
  final noHasura = await knowledgeHasuraSkipReason();
  await registerPostTests('post_first_responses', (fixture) {
    late RequestPgFixture data;
    late String first;
    late String second;
    late String silent;
    late String id;
    late String other;

    setUp(() async {
      data = fixture();
      // The client document has no order_by. Keep heap and primary-key
      // order aligned in this fixture, then compare the actual GraphQL list.
      final responders = [
        await peer(data, 'Responder A'),
        await peer(data, 'Responder B'),
      ]..sort();
      first = responders.first;
      second = responders.last;
      silent = await peer(data, 'Silent addressee');
      id = await publishedPost(data, [first, second, silent]);
      other = await publishedPost(data, [silent]);
      for (final (post, user, source) in [
        (id, first, 'M-first'),
        (id, second, 'E-second'),
        (other, silent, 'M-other'),
      ]) {
        final claimed = await data.mcp.oauth.query(
          '''
SELECT public.post_claim_first_response(@id, @user, @kind::smallint, @source)
''',
          {
            'id': post,
            'user': user,
            'kind': source.startsWith('M') ? 1 : 2,
            'source': source,
          },
        );
        expect(claimed.single.single, isTrue, reason: user);
      }
    });

    Future<List<Object?>> mcpIds(String viewer, String target) async {
      final output = readToolOutput(
        await readTool(
          data,
          await postReadToken(data, viewer),
          firstResponsesTool,
          {'post_id': target},
        ),
      );
      final items =
          output['items'] ??
          output['user_ids'] ??
          output['userIds'] ??
          output['responders'];
      expect(items, isA<List<Object?>>());
      return [
        for (final item in items! as List<Object?>)
          if (item is JsonObject) item['userId'] ?? item['user_id'] else item,
      ];
    }

    test(
      'the author gets stable responder IDs scoped to the selected Post',
      () async {
        expect(await mcpIds(data.owner, other), [silent]);
        final ids = await mcpIds(data.owner, id);
        expect(ids, [first, second]);
        expect(await mcpIds(data.owner, id), ids, reason: 'A stable order');
        expect(ids, isNot(contains(silent)));
      },
    );

    test(
      'the author’s MCP list equals the app’s PostFirstResponsesFetch for the author',
      () async {
        final graph = await startKnowledgeHasura(data.mcp);
        final author = await KnowledgeViewer.create(data.mcp, data.owner);
        final result = await graph(
          author,
          await File(
            '../client/lib/features/forward/data/gql/post_first_responses_fetch.graphql',
          ).readAsString(),
          variables: {'beaconId': id},
        );
        final appIds = [
          for (final row in jsonRows(result['post_first_response']))
            row['user_id'],
        ];
        expect(appIds, hasLength(2));
        expect(appIds, containsAll([first, second]));
        final ids = await mcpIds(data.owner, id);
        expect(ids, appIds);
        expect(
          await mcpIds(data.owner, id),
          appIds,
          reason: 'Stable GraphQL order on retry',
        );
      },
      skip: noHasura,
    );

    test(
      'a responder, a silent addressee, a stranger and an unknown ID get one refusal',
      () async {
        final stranger = await peer(data, 'Stranger');
        final missing = generateId('B');
        Future<String> refusalBody(String token, String target) async {
          final response = await readTool(data, token, firstResponsesTool, {
            'post_id': target,
          });
          final refused = refusal(response);
          expect(
            refused,
            anyOf(
              containsPair('error', containsPair('code', -32602)),
              containsPair('refusal', containsPair('code', 'post_unavailable')),
            ),
            reason: response.body,
          );
          // Check escaped values too. The probe always uses the same RPC ID,
          // so compare the entire wire response below, without dropping fields.
          final body = jsonEncode(jsonDecode(response.body));
          for (final value in [
            first,
            second,
            silent,
            stranger,
            data.owner,
            id,
            missing,
          ]) {
            expect(body, isNot(contains(value)));
          }
          expect(
            body,
            isNot(contains(RegExp(r'\b(count|total)\b', caseSensitive: false))),
          );
          return response.body;
        }

        final expected = await refusalBody(
          await postReadToken(data, data.owner),
          missing,
        );
        for (final viewer in [first, silent, stranger]) {
          final token = await postReadToken(data, viewer);
          expect(await refusalBody(token, id), expected, reason: viewer);
          expect(await refusalBody(token, missing), expected, reason: viewer);
        }
      },
    );
  });
}
