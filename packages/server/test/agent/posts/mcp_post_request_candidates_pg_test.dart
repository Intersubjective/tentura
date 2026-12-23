@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import 'mcp_post_create_request_fixture.dart';

Future<List<JsonObject>> _appCandidates(
  KnowledgeViewer viewer,
  String post,
) async => jsonRows(
  await viewer.graph('postBudInviteCandidates', '''
postBudInviteCandidates(postId: "$post") {
  userId outcome pretick viaUserId hasWritten
}'''),
);

Future<List<Object?>> _appObservers(KnowledgeViewer viewer, String id) async =>
    (await viewer.graph(
          'beaconBudObservers',
          'beaconBudObservers(beaconId: "$id")',
        ))!
        as List<Object?>;

/// Grown in the app, so the read is not judged by the write beside it.
Future<String> _appGrow(KnowledgeViewer viewer, String post) async {
  final result = await viewer.mcp.graphqlSuccess(viewer.jwt, '''
mutation { beaconBudFromPost(postId: "$post", clientCommandId: "app-grow",
  title: "$grownTitle", description: "Saturday") { childBeaconId } }
''', 'beaconBudFromPost');
  return (result! as JsonObject)['childBeaconId']! as String;
}

Future<void> main() => lifecycleTests('post_candidates', (fixture) {
  test(
    'a member sees the same people, order and invitation outcomes as in the app',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final caller = circle.caller;
      final asked = await circle.say(caller.id, 'Who can lift a piano?');
      final writer = await circle.join('Mover');
      await circle.say(writer.id, 'Me', replyTo: asked);
      final paused = await circle.join('Traveller');
      await f.api.oauth.query(
        'INSERT INTO public.user_availability (user_id, resume_on) '
        'VALUES (@user, public.utc_today() + 3)',
        {'user': paused.id},
      );
      final blocked = await circle.join('Former neighbour');
      await circle.block(blocked.id, caller.id);
      final stranger = await circle.join('Quiet reader', speaks: false);
      final invited = await circle.join('Driver');
      await f.api.graphqlSuccess(caller.jwt, '''
mutation { beaconBudFromPost(postId: "${circle.id}", clientCommandId: "earlier",
  title: "Earlier errand", description: "",
  invitees: [{userId: "${invited.id}"}]) { childBeaconId } }
''', 'beaconBudFromPost');
      await f.api.oauth.query(
        '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id, created_at)
VALUES (@post, @sender, @user, now() + interval '1 second')
''',
        {'post': circle.id, 'sender': writer.id, 'user': stranger.id},
      );

      final app = await _appCandidates(caller, circle.id);
      // The comparison must cover every outcome and both flags.
      expect(
        {for (final row in app) row['userId']: row['outcome']},
        {
          circle.host.id: 'invited',
          writer.id: 'invited',
          paused.id: 'recipientPaused',
          blocked.id: 'blocked',
          stranger.id: 'notEligible',
          invited.id: 'alreadyInvited',
        },
      );
      expect(app.map((row) => row['pretick']), containsAll([true, false]));
      expect(app.map((row) => row['hasWritten']), containsAll([true, false]));
      expect(app.last, containsPair('userId', stranger.id));
      expect(app.last, containsPair('viaUserId', writer.id));

      final reader = await _readOnly(f, caller.id);
      final mcp = await reader.read(candidatesTool, {'post_id': circle.id});
      expect(
        [
          for (final row in jsonRows(mcp['items']))
            {for (final key in app.first.keys) key: row[key]},
        ],
        app,
      );
      expect(mcp.toString(), isNot(contains(caller.id)));
    },
  );

  test(
    'non-members, removed members, unknown ids and Request ids get one identical refusal',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final member = await circle.join('Mover');
      final former = await circle.join('Former member');
      await f.api.expectMutationSuccess(
        former.jwt,
        'mutation { postLeave(id: "${circle.id}") }',
        'postLeave',
      );
      final outsider = await _readOnly(
        f,
        await PeopleReadPgFixture(f.api).createUser('Outsider'),
      );
      final request = await f.seed();
      JsonObject? unknown;
      for (final (viewer, target) in [
        (outsider, generateId('B')),
        (outsider, circle.id),
        (former, circle.id),
        (circle.caller, generateId('B')),
        (circle.caller, request),
      ]) {
        final response = await viewer.call(candidatesTool, {'post_id': target});
        expectMcpRefusal(response, 'post_unavailable');
        for (final secret in [target, member.id, circle.host.id]) {
          expect(response.body, isNot(contains(secret)));
        }
        final result = requireResult(response);
        unknown ??= result;
        expect(result, unknown);
      }
    },
  );

  test(
    'only the author of a grown Request sees whom they can still invite',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final member = await circle.join('Mover');
      final child = await _appGrow(circle.caller, circle.id);
      // Joined after the Request was published, so not a later candidate.
      final late = await circle.join('Latecomer');
      final app = await _appObservers(circle.caller, child);
      expect(app, unorderedEquals([circle.host.id, member.id]));
      expect(app, isNot(contains(late.id)));

      Future<List<Object?>> candidates(KnowledgeViewer viewer) async => [
        for (final item in jsonRows(
          (await viewer.read(inviteCandidatesTool, {
            'request_id': child,
          }))['items'],
        ))
          item['userId'],
      ];
      expect(await candidates(await _readOnly(f, circle.caller.id)), app);
      final reader = await f.reader(child);
      expect(await reader.canSee(child), isTrue);
      expect(await _appObservers(reader, child), isEmpty);
      expect(await candidates(reader), isEmpty);
    },
  );
}, admission: true);

Future<KnowledgeViewer> _readOnly(Lifecycle f, String user) =>
    writer(f.api, user, scopes: ['tentura.read']);
