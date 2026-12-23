@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';

import '../requests/mcp_activity_fixture.dart'
    show PeopleReadPgFixture, ageEvents;
import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_outstanding', (
  fixture,
) {
  registerAdmissionObligations(fixture);

  test(
    'a ten-day-old pending offer remains outstanding past the checkpoint',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      final id = await f.receipt('requires_action');
      await f.api.oauth.query(
        '''
UPDATE public.beacon_help_offer SET created_at = now() - interval '10 days'
WHERE beacon_id = @request
''',
        {'request': f.request},
      );
      await f.api.oauth.query(
        '''
UPDATE public.notification_outbox SET created_at = now() - interval '10 days'
WHERE id = @id
''',
        {'id': id},
      );
      expect(
        await getIt<AttentionQueryPort>().liveObligationBeacons(
          accountId: f.owner,
        ),
        {f.request},
      );
      final first = await f.page();
      expect(jsonRows(first['outstanding']), contains(containsPair('id', id)));
      await f.ack(first);
      final next = await f.page();
      expect(ids(next), isNot(contains(id)));
      expect(jsonRows(next['outstanding']), contains(containsPair('id', id)));
    },
  );
});

void registerAdmissionObligations(McpPgFixture Function() fixture) {
  test(
    'admission settles only the chosen offer and never makes a join actionable',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.offer();
      final selected = await f.receipt('requires_action');
      final other = await PeopleReadPgFixture(f.api).createUser('Jo');
      await f.offer(helper: other);
      await ageEvents(f.api, f.request);
      final pending = jsonRows((await f.page())['outstanding']);
      expect(
        pending.map((row) => row['userId']),
        unorderedEquals([other, f.peer]),
      );
      for (final row in pending) {
        expect(row['kind'], 'helpOfferSubmitted');
        expect(row['obligation'], true);
      }
      await f.admit();
      await ageEvents(f.api, f.request);
      final page = await f.page();
      final remaining = jsonRows(page['outstanding']).single;
      expect(remaining['kind'], 'helpOfferSubmitted');
      expect(remaining['userId'], other);
      expect(remaining['obligation'], true);
      expect(singleChange(page, 'participantJoined')['obligation'], false);
      for (final row in changes(page).where((row) => row['id'] == selected)) {
        expect(row['obligation'], false);
      }
    },
  );
}
