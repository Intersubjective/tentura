@Tags(['pg', 'multi-connection'])
library;

import 'package:test/test.dart';

import '../activity/agent_activity_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart' show expectApplied;
import 'mcp_trust_pg_fixture.dart';

Matcher refused(String code) => containsPair('errors', [
  containsPair('extensions', containsPair('code', code)),
]);

Future<void> main() => registerGrantTests('last_connection', (fixture) {
  late TrustPgFixture data;
  late TrustPeoplePgFixture people;
  late String owner;
  late String target;
  late String jwt;
  Future<void> vote(String a, String b) =>
      PeopleReadPgFixture(people.mcp).voteFor(a, b);
  setUp(() async {
    final api = fixture();
    await api.oauth.query('DELETE FROM public.vote_user');
    final tokens = await api.issueGrant(
      scopes: ['tentura.read', 'trust.write'],
    );
    final lookup = await api.oauth.lookupAccess(tokens.access);
    people = TrustPeoplePgFixture(api, grantOwner);
    data = TrustPgFixture(ConfirmationPgFixture(api.oauth), (
      id: lookup!.grant.consent.id,
      token: tokens.access,
    ), people);
    owner = people.owner;
    target = await people.createPerson();
    jwt = await people.mcp.humanJwt(user: owner);
  });

  for (final action in [
    'userUnsubscribe',
    'userVote:0',
    'userVote:-1',
    'userBlock',
    'agentOperationUndo',
  ]) {
    final field = action.split(':').first;
    final blocking = field == 'userBlock';
    test('$action: last tie wins; sole support requires consent', () async {
      var args = 'objectId: "$target"';
      if (field == 'agentOperationUndo') {
        await people.makeVisible([target]);
        expectConfirmationRequired(
          await data.call(connectTool, 'connect', {'person_id': target}),
        );
        expectApplied(
          await data.call(connectTool, 'connect', {
            'person_id': target,
          }, confirm: true),
        );
        final row = await people.mcp.onlyOperation(
          jwt,
          data.grant.id,
          connectTool,
        );
        args = 'id: "${row['id']}"';
      } else {
        await vote(owner, target);
        if (field == 'userVote') args += ', amount: ${action.split(':').last}';
      }
      Future<Map<String, Object?>> write({
        bool confirm = false,
      }) => people.mcp.graphqlBody(
        jwt,
        'mutation { $field($args${confirm ? ', confirmTrustLoss:true' : ''}) }',
      );
      expect(await write(), refused('1202'));
      expect(await people.vote(target), 1);
      await vote(target, owner);
      expect(await write(), refused('1201'));
      if (!blocking) {
        expect(await write(confirm: true), refused('1201'));
        final other = await people.createPerson();
        await vote(owner, other);
        await vote(other, owner);
        expect(await write(), refused('1202'));
      }
      expect(await people.vote(target), 1);
      expect(await people.isBlocked(target), isFalse);
      expect(await write(confirm: true), containsPair('data', contains(field)));
      if (blocking) {
        expect(await people.isBlocked(target), isTrue);
      } else {
        expect(await people.vote(target), action.endsWith('-1') ? -1 : 0);
      }
    });
  }
  for (final tool in [disconnectTool, blockTool]) {
    test(
      '$tool: ordinary confirmation does not consent to trust loss',
      () async {
        await vote(owner, target);
        await people.makeVisible([target]);
        Future<String> call(String op, {bool consent = false}) async {
          final args = {
            'person_id': target,
            if (consent) 'confirm_trust_loss': true,
          };
          expectConfirmationRequired(await data.call(tool, op, args));
          final response = await data.call(tool, op, args, confirm: true);
          if (consent && op == 'approved') expectApplied(response);
          return response.body;
        }

        expect(await call('sole'), contains('sole_trust_source'));
        await vote(target, owner);
        expect(await call('last'), contains('last_connection'));
        if (tool == disconnectTool) {
          expect(
            await call('override', consent: true),
            contains('last_connection'),
          );
          final other = await people.createPerson();
          await vote(owner, other);
          await vote(other, owner);
        }
        expect(await people.vote(target), 1);
        expect(await people.isBlocked(target), isFalse);
        await call('approved', consent: true);
        if (tool == disconnectTool) {
          expect(await people.vote(target), 0);
        } else {
          expect(await people.isBlocked(target), isTrue);
        }
      },
    );
  }
  for (final reverse in [true, false]) {
    test(
      'surviving votes across a block do not count (reverse: $reverse)',
      () async {
        final other = await people.createPerson();
        await vote(owner, target);
        await vote(other, target);
        await vote(owner, other);
        await vote(other, owner);
        for (final id in [target, owner]) {
          final blocker = reverse ? other : id;
          final blocked = reverse ? id : other;
          final token = await people.mcp.humanJwt(user: blocker);
          expect(
            await people.mcp.graphqlBody(
              token,
              'mutation { userBlock(objectId:"$blocked",confirmTrustLoss:true) }',
            ),
            containsPair('data', {'userBlock': true}),
          );
        }
        expect(await people.vote(other), 1);
        Future<Map<String, Object?>> remove() => people.mcp.graphqlBody(
          jwt,
          'mutation { userUnsubscribe(objectId:"$target") }',
        );
        expect(await remove(), refused('1202'));
        await vote(target, owner);
        expect(await remove(), refused('1201'));
      },
    );
  }
  for (final sameOwner in [true, false]) {
    test('concurrent withdrawals serialize (same owner: $sameOwner)', () async {
      final other = await people.createPerson();
      await vote(owner, target);
      if (sameOwner) {
        await vote(target, owner);
        await vote(other, owner);
        await vote(owner, other);
      } else {
        await vote(other, target);
      }
      final otherJwt = sameOwner ? jwt : await people.mcp.humanJwt(user: other);
      Future<Map<String, Object?>> remove(
        String token,
        String id,
      ) => people.mcp.graphqlBody(
        token,
        'mutation { userUnsubscribe(objectId:"$id",confirmTrustLoss:$sameOwner) }',
      );
      final results = await Future.wait([
        remove(jwt, target),
        remove(otherJwt, sameOwner ? other : target),
      ]);
      expect(
        results,
        unorderedEquals([
          containsPair('data', {'userUnsubscribe': 0}),
          refused(sameOwner ? '1201' : '1202'),
        ]),
      );
    });
  }
}, connections: 4);
