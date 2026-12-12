@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ARCHIVE_ACTIVITY_TEST_DB',
    defaultNamePrefix: 'tentura_test_archive_activity',
  );
  final reachable = await canReachPostgresAdmin(target);
  group('personal archive of a pending helper', () {
    late DisposablePgWriterSession session;
    late Connection writer;

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
    });
    tearDownAll(() => tearDownDisposablePgWriter(session: session));

    setUp(() async {
      await writer.execute('''
TRUNCATE public.attention_occurrence, public.beacon, public."user" CASCADE;
INSERT INTO public."user" (id, display_name, public_key) VALUES
 ('Uarchauthor01', 'Author', 'archive-author-key'),
 ('Uarchhelper01', 'Helper', 'archive-helper-key'),
 ('Uarchhelper02', 'Other helper', 'archive-other-key');
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('Barchive00001', 'Uarchauthor01', 'Garden project', '', 0);
INSERT INTO public.beacon_help_offer (beacon_id, user_id) VALUES
 ('Barchive00001', 'Uarchhelper01'), ('Barchive00001', 'Uarchhelper02');
INSERT INTO public.beacon_archived (beacon_id, user_id, archived_at) VALUES
 ('Barchive00001', 'Uarchhelper01', '2026-11-12T12:00:00Z');
''', queryMode: QueryMode.simple);
    });

    Future<bool> isArchived() async => (await writer.execute('''
SELECT user_id FROM public.beacon_archived
WHERE beacon_id = 'Barchive00001' AND user_id = 'Uarchhelper01'
''')).isNotEmpty;

    test(
      'only a newer reply to this helper’s offer clears their archive',
      () async {
        await writer.execute('''
INSERT INTO public.beacon_help_offer_coordination (
 offer_beacon_id, offer_user_id, author_user_id, response_type, updated_at
) VALUES
 ('Barchive00001', 'Uarchhelper01', 'Uarchauthor01', 0, '2026-11-11T12:00:00Z'),
 ('Barchive00001', 'Uarchhelper02', 'Uarchauthor01', 0, '2026-11-13T12:00:00Z');
UPDATE public.beacon SET title = 'Updated garden project' WHERE id = 'Barchive00001';
''', queryMode: QueryMode.simple);
        expect(await isArchived(), isTrue);
        await writer.execute('''
UPDATE public.beacon_help_offer_coordination
SET response_type = 3, updated_at = '2026-11-14T12:00:00Z'
WHERE offer_beacon_id = 'Barchive00001' AND offer_user_id = 'Uarchhelper01'
''');
        expect(await isArchived(), isFalse);
        await writer.execute('''
INSERT INTO public.beacon_archived (beacon_id, user_id, archived_at)
VALUES ('Barchive00001', 'Uarchhelper01', '2026-11-15T12:00:00Z');
UPDATE public.beacon_help_offer_coordination SET updated_at = '2026-11-16T12:00:00Z'
WHERE offer_beacon_id = 'Barchive00001' AND offer_user_id = 'Uarchhelper01';
''', queryMode: QueryMode.simple);
        expect(
          await isArchived(),
          isTrue,
          reason: 'Retrying the old response preserves a new archive',
        );
        expect(
          (await writer.execute('''
SELECT b.status, h.status FROM public.beacon b
JOIN public.beacon_help_offer h ON h.beacon_id = b.id
WHERE b.id = 'Barchive00001' AND h.user_id = 'Uarchhelper01'
''')).single.toList(),
          [0, 0],
        );
      },
    );

    test(
      'a directed Discussion message clears only the recipient’s archive',
      () async {
        Future<void> addressMessage(String recipientId) => writer.execute(
          Sql.named('''
WITH occurrence AS (
  INSERT INTO public.attention_occurrence (
    source_event_key, event_type, actor_user_id, immutable_payload, occurred_at
  ) VALUES (
    @recipient, 'roomMessagePosted', 'Uarchauthor01',
    '{"beaconId":"Barchive00001"}', '2026-11-13T12:00:00Z'
  ) RETURNING id
)
INSERT INTO public.attention_occurrence_recipient (
  occurrence_id, account_id, reasons, role_facts, collapse_key, channel_eligible
)
SELECT id, @recipient, '["directedChatTarget"]',
  '{"canReadBeaconContent":true}', @recipient, true FROM occurrence
'''),
          parameters: {'recipient': recipientId},
        );
        await addressMessage('Uarchhelper02');
        expect(await isArchived(), isTrue);
        await addressMessage('Uarchhelper01');
        expect(await isArchived(), isFalse);
      },
    );
  }, skip: reachable ? false : 'Postgres admin database is not reachable');
}
