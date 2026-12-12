@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/account_limit_override_fixture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('overview', (fixture) {
  group('Overview rights and capacity', () {
    test('shows the consented rights through the first day of a grant', () async {
      final harness = fixture();
      final data = PeopleReadPgFixture(harness);
      final owner = await data.createUser('Garden owner');
      const scopes = ['tentura.read', 'people.write', 'discussions.read'];
      final token = await data.token(owner, scopes: scopes);
      final fresh = await callPeopleReadTool(harness, token, overviewTool);
      final updated = await harness.oauth.query(
        "UPDATE public.agent_grant SET created_at = now() - interval '25 hours' "
        'WHERE user_id = @owner RETURNING id',
        {'owner': owner},
      );
      expect(updated, hasLength(1));
      final aged = await callPeopleReadTool(harness, token, overviewTool);

      final rights = readToolOutput(fresh)['rights_notice'];
      expect(
        rights,
        allOf(
          containsPair('scopes', unorderedEquals(scopes)),
          containsPair('policy', authorizePolicy),
          containsPair(
            'settingsLink',
            matches(RegExp(r'(?:^|/|#)settings/sign-in-methods(?:[?#].*)?$')),
          ),
        ),
      );
      expect(readToolOutput(aged), isNot(contains('rights_notice')));
    });

    test(
      'shows the owner, map counts, effective limits and remaining quota',
      () async {
        final harness = fixture();
        final data = PeopleReadPgFixture(harness);
        const ownerName = 'Garden owner';
        final owner = await data.createUser(ownerName);
        final peer = await data.createUser('Map neighbour');
        await data.voteFor(owner, peer);
        for (final name in ['Anna', 'Boris', 'Clara']) {
          await data.createPhantom(owner, name);
        }
        await data.createTag(owner, 'Neighbours');
        await data.createTag(owner, 'Gardeners', order: 1);
        await insertAccountLimitOverride(
          harness.oauth.writer,
          owner,
          phantomActiveCap: 10,
          contactCheckDaily: 20,
        );
        final request = await data.createRequest(owner, 'Plant new trees');
        final receipt = generateId('N');
        await harness.oauth.query(
          '''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url, dedup_key,
  beacon_id, source_event_key, destination_kind, presentation_key,
  presentation_payload, suppression_class, access_policy,
  requires_action, attention_thread_key
) VALUES (
  @id, @owner, 'coordination', 'coordinationChanged', 'normal',
  'Check the planting plan', '', '/attention', @id,
  @request, @id, 'beacon', 'request_status_changed',
  '{"eventType":"fixture"}'::jsonb, 'standard', 'beacon_content',
  true, @thread
)
''',
          {
            'id': receipt,
            'owner': owner,
            'request': request,
            'thread': 'v1|needsMe|$receipt|$owner',
          },
        );
        expect(
          await getIt<AttentionQueryPort>().liveObligationBeacons(
            accountId: owner,
          ),
          {request},
        );

        final token = await data.token(owner);
        final result = readToolOutput(
          await callPeopleReadTool(harness, token, overviewTool),
        );
        expect(
          result['profile'],
          allOf(
            containsPair('id', owner),
            containsPair('displayName', readText(ownerName)),
          ),
        );
        expect(
          result['counts'],
          allOf(
            containsPair('phantoms', 3),
            containsPair('people', 4),
          ),
        );
        expect(
          result['effectiveCaps'],
          allOf(
            containsPair('activePhantomCap', 10),
            containsPair('contactCheckDaily', 20),
          ),
        );
        expect(
          result['remainingCapacity'],
          allOf(
            containsPair('phantoms', 7),
            containsPair('contactChecks', 20),
          ),
        );
        expect(result['tagCount'], 2);
        expect(result['openObligationsCount'], 1);
      },
    );
  });
});
