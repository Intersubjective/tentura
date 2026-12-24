@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import 'mcp_delegated_coordination_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('team_acquaintances', (fixture) {
    Future<
      ({
        DelegatedRequest request,
        KnowledgeViewer reader,
        List<String> acquaintances,
        String stranger,
        String blocked,
      })
    >
    seedTeam() async {
      final r = await DelegatedRequest.seed(fixture());
      // Do not admit the viewer to this Request: that would make every helper
      // a teammate under shares_episode_with_viewer.
      final reader = r.member;
      await r.forward(reader.id);
      final trusted = await r.people.createUser('Trusted');
      final colleague = await r.people.createUser('Shared work');
      final stranger = await r.people.createUser('New person');
      final blocked = await r.people.createUser('Blocked teammate');
      for (final helper in [trusted, colleague, stranger, blocked]) {
        await r.volunteer(helper, admit: true);
      }
      await r.people.voteFor(reader.id, trusted);
      final previous = await r.people.createRequest(
        reader.id,
        'Previous work',
      );
      for (final user in [colleague, blocked]) {
        await fixture().oauth.query(
          '''
INSERT INTO public.beacon_participant (beacon_id,user_id,role,room_access)
VALUES (@request,@user,2,3)''',
          {'request': previous, 'user': user},
        );
      }
      await r.block(reader.id, blocked);
      return (
        request: r,
        reader: reader,
        acquaintances: [trusted, colleague],
        stranger: stranger,
        blocked: blocked,
      );
    }

    test(
      'a reader sees only IDs of visible helpers trusted or met on a shared Request',
      () async {
        final team = await seedTeam();
        final response = await team.reader.call(
          DelegatedAction.team.tool,
          team.request.request,
        );
        final result = readToolOutput(response);
        final helpers = result.values.whereType<List<Object?>>().single;
        expect(
          helpers,
          unorderedMatches([
            for (final id in team.acquaintances)
              anyOf(id, {'id': id}, {'user_id': id}, {'userId': id}),
          ]),
        );

        // Inspect the entire result, including metadata outside structuredContent.
        // readToolOutput also verifies that the text copy matches the payload.
        for (final hidden in [
          team.blocked,
          team.stranger,
          'Blocked teammate',
          'New person',
        ]) {
          expect(response.body, isNot(contains(hidden)));
        }
        _expectNoRelationshipDetails(requireResult(response));
      },
    );

    test(
      'the app shows the same acquaintances through Hasura',
      () async {
        final team = await seedTeam();
        final graph = await startKnowledgeHasura(fixture());
        final app = await graph(
          team.reader,
          r'''
query BeaconTeamAcquaintances($id: String!) {
  beacon_by_pk(id: $id) {
    id
    admitted_helpers(order_by: {user_id: asc}) {
      user { id my_vote shares_episode_with_viewer }
    }
  }
}''',
          variables: {'id': team.request.id},
        );
        final request = app['beacon_by_pk']! as JsonObject;
        final users = jsonRows(
          request['admitted_helpers'],
        ).map((row) => row['user']).whereType<JsonObject>();
        expect(users.map((row) => row['id']), contains(team.stranger));
        final visible = [
          for (final user in users)
            if ((user['my_vote']! as int) > 0 ||
                user['shares_episode_with_viewer'] == true)
              user['id'],
        ];
        expect(visible, unorderedEquals(team.acquaintances));
      },
      skip: noHasura,
    );

    test(
      'team lookup cannot distinguish an unreadable Request from an unknown one',
      () async {
        final r = await DelegatedRequest.seed(fixture());
        await r.volunteer(r.member.id, admit: true);
        await r.expectHidden(DelegatedAction.team);
      },
    );
  });
}

final _privateField = RegExp(
  r'vote|reason|^trust|istrusted|sharedrequest|sharesepisode|omit|hidden|excluded|filtered|skipped|^count$|^total$',
);
final _privateValue = RegExp(
  r'^(?:[012]|trust(?:ed)?|positive_vote|shared_request|shared_episode|blocked|unrelated)$',
  caseSensitive: false,
);

void _expectNoRelationshipDetails(Object? value) {
  // Check disclosure fields even in nested metadata. The seeded vote is 1,
  // the other visible person has no vote, and two helpers were omitted.
  if (value is JsonObject) {
    for (final entry in value.entries) {
      final key = entry.key.toLowerCase().replaceAll('_', '');
      expect(key, isNot(matches(_privateField)));
      _expectNoRelationshipDetails(entry.value);
    }
  } else if (value is List<Object?>) {
    value.forEach(_expectNoRelationshipDetails);
  } else if (value is String) {
    expect(value, isNot(matches(_privateValue)));
  } else if (value is num) {
    expect(value, isNot(isIn([0, 1, 2])));
  }
}
