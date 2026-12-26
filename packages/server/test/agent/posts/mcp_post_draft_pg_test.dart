@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/isolated_hasura_session.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

const _edited = 'Bring a short story for the next meeting.';
const _manual = 'The meeting moved to Friday.';

Future<void> main() => registerPostTests('post_drafts', (fixture) {
  late RequestPgFixture data;
  setUp(() async {
    data = fixture();
    await data.mcp.oauth.query(
      'DELETE FROM public.beacon WHERE user_id = @owner',
      {'owner': data.owner},
    );
  });

  Future<http.Response> edit(String id, {int hours = 12}) =>
      data.call(draftTool, 'edit-story', {
        'post_id': id,
        'body': _edited,
        'forward_policy': BeaconForwardPolicyValue.closed.value,
        'lifetime_hours': hours,
      });

  test(
    'saving and retrying a new Post creates just one private draft',
    () async {
      Future<String> create() async {
        final output = applied(
          await data.call(draftTool, 'save-story', {
            'body': postBody,
          }),
        );
        expect(output['post_id'], isNotEmpty);
        return output['post_id']! as String;
      }

      final id = await create();
      expect(await create(), id);
      expect(await ownRequestIds(data), [id]);
      await expectPrivateDraft(data, id);
      expect((await postRow(data, id))['description'], postBody);
      expect(
        (await expectSummaryParity(data, data.owner, id)).gql,
        containsPair('rootExcerpt', postBody),
      );
      expect(await summary(data, await peer(data, 'Reader'), id), isNull);
    },
  );

  test(
    'the author sees the edited text, policy and lifetime in the app composer',
    () async {
      final id = await seedPost(data);
      expect(applied(await edit(id))['post_id'], id);
      expect(await ownRequestIds(data), [id]);
      await expectPrivateDraft(data, id);
      expect(
        (await expectSummaryParity(data, data.owner, id)).gql,
        containsPair('rootExcerpt', _edited),
      );
      // The composer reads these fields from Hasura, not the V2 inbox summary.
      // Skips where Docker is not available, like the other isolated-Hasura
      // suites (the CI pg shards require it and fail instead).
      if (!await IsolatedHasuraSession.isDockerAvailable()) {
        markTestSkipped('Docker not available');
        return;
      }
      final hasura = await IsolatedHasuraSession.start(
        databaseEnv: data.mcp.oauth.target.databaseEnv,
        jwtPublicPem: Env.kJwtPublicKey.replaceAll(r'\n', '\n'),
      );
      addTearDown(hasura.stop);
      await hasura.applyRepoMetadata();
      final token = getIt<AuthCase>().issueAccessToken(data.owner).rawToken;
      final response = await http.post(
        Uri.parse('${hasura.baseUrl}/v1/graphql'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'query':
              'query { beacon_by_pk(id: "$id") { description forward_policy post_lifetime_hours } }',
        }),
      );
      final body = requireJsonMap(jsonDecode(response.body));
      expect(body['errors'], isNull, reason: response.body);
      expect(requireJsonMap(body['data'])['beacon_by_pk'], {
        'description': _edited,
        'forward_policy': 0,
        'post_lifetime_hours': 12,
      });
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'retrying a saved edit preserves a later app edit and the agent reads it back',
    () async {
      final id = await seedPost(data);
      final result = applied(await edit(id));
      expect(result['post_id'], id);
      expect(
        await app(data, data.owner, '''
mutation { postUpdateDraft(id: "$id", body: "$_manual", forwardPolicy: 1,
  lifetimeHours: 24) { id } }
''', 'postUpdateDraft'),
        {'id': id},
      );
      expect(applied(await edit(id)), result);
      final (:gql, :post) = await expectSummaryParity(data, data.owner, id);
      expect(readTextOf(post['body'] ?? post['rootExcerpt']), _manual);
      expect(gql, containsPair('rootExcerpt', _manual));
      await expectPrivateDraft(data, id);
    },
  );

  for (final hours in [
    BeaconPostLifetime.minHours - 1,
    BeaconPostLifetime.maxHours + 1,
  ]) {
    test(
      'a lifetime of $hours hours cannot overwrite any draft fields',
      () async {
        final id = await seedPost(data);
        final before = await postRow(data, id);
        refusalOf(await edit(id, hours: hours));
        expect(await postRow(data, id), before);
        await expectPrivateDraft(data, id);
      },
    );
  }

  test('editing a Post cannot change a Request with the supplied ID', () async {
    final id = await data.seed(published: false);
    final before = await postRow(data, id);
    refusalOf(await edit(id));
    expect(await postRow(data, id), before);
    expect(await ownRequestIds(data), [id]);
  });

  for (final foreign in [true, false]) {
    final target = foreign
        ? 'a different author’s draft'
        : 'an already published Post';
    test(
      'editing $target is indistinguishable from editing a missing Post',
      () async {
        final id = await seedPost(
          data,
          author: foreign ? await createPerson(data, 'Other writer') : null,
        );
        if (!foreign) await appPublish(data, id);
        final before = await postRow(data, id);
        final missing = denied(
          await data.call(draftTool, 'unknown', {
            'post_id': generateId('B'),
            'body': _edited,
            'forward_policy': 0,
            'lifetime_hours': 12,
          }),
        );
        expect(denied(await edit(id))['code'], missing['code']);
        expect(await postRow(data, id), before);
        expect(await ownRequestIds(data), foreign ? isEmpty : [id]);
      },
    );
  }

  for (final tool in [draftTool, publishTool]) {
    test(
      '$tool refuses attachment input rather than silently saving or sending text alone',
      () async {
        final id = await seedPost(data);
        final before = await postRow(data, id);
        final response = await data.call(tool, 'unsupported-media', {
          'post_id': id,
          'body': _edited,
          if (tool == publishTool)
            'recipient_ids': [await peer(data, 'Reader')],
          if (tool == publishTool) 'notes': <String, String>{},
          'attachments': [
            {'image_id': '00000000-0000-0000-0000-000000000031'},
          ],
        });
        refusalOf(response);
        expect(await postRow(data, id), before);
        await expectPrivateDraft(data, id);
      },
    );
  }

  test('read-only access cannot save a Post', () async {
    final token = await postReadToken(data, data.owner);
    expectMcpScopeDenial(
      await readTool(data, token, draftTool, {
        'body': postBody,
        'operation_id': 'read-only-save',
      }),
      'requests.write',
    );
    expect(await ownRequestIds(data), isEmpty);
  });
});
