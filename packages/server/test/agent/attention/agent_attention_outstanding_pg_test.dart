@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/attention_query_port.dart';

import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_outstanding', (
  fixture,
) {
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
