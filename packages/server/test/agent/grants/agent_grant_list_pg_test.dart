@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'agent_grants_pg_fixture.dart';

Future<void> main() => registerGrantTests('grant_list', (fixture) {
  test(
    'lists only the owner’s connected assistants with their identity, consent and activity',
    () async {
      final harness = fixture();
      const verifiedClient = 'https://claude.ai/test-client-metadata.json';
      await harness.oauth.query(
        'INSERT INTO public.agent_client (id, kind, verified, client_name) '
        "VALUES (@id, 'cimd', true, 'Verified assistant')",
        {'id': verifiedClient},
      );
      final used = await harness.seedGrant(
        clientId: verifiedClient,
        scopes: [readScope, trustScope],
        policy: const {
          'confirm_mode': 'all_outward',
          'admission_mode': 'known_only',
          'daily_outward_budget': 37,
        },
        lastUsedAt: DateTime.utc(2026, 2, 3, 4, 5, 6),
      );
      final unused = await harness.seedGrant();
      final otherOwner = await harness.createUser();
      final otherGrant = await harness.seedGrant(user: otherOwner);
      final jwt = await harness.humanJwt();

      final stored = await harness.oauth.query(
        '''
SELECT g.id::text, c.client_name, c.verified, g.scopes,
       g.policy->>'confirm_mode', g.policy->>'admission_mode',
       (g.policy->>'daily_outward_budget')::int, g.created_at, g.last_used_at
FROM public.agent_grant AS g JOIN public.agent_client AS c ON c.id = g.client_id
WHERE g.user_id = @user
''',
        {'user': grantOwner},
      );
      final grants = await harness.grants(jwt);
      final ids = grants.map((grant) => grant['id']);
      expect(ids, isNot(contains(otherGrant)));
      expect(ids, unorderedEquals([used, unused]));

      for (final row in stored) {
        final grant = grants.singleWhere((value) => value['id'] == row[0]);
        expect(grant['clientName'], row[1]);
        expect(grant['verified'], row[2]);
        expect(grant['scopes'], unorderedEquals(row[3]! as List<Object?>));
        expect(grant['policy'], {
          'confirmMode': row[4],
          'admissionMode': row[5],
          'dailyOutwardBudget': row[6],
        });
        expect(grantTimestamp(grant['createdAt']), row[7]);
        final lastUsed = grant['lastUsedAt'];
        expect(lastUsed == null ? null : grantTimestamp(lastUsed), row[8]);
      }
    },
  );
});
