@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';

import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_kinds', (fixture) {
  test('a private Field link merge appears once as phantomMerged', () async {
    final f = await AttentionFixture.create(fixture());
    final receipt = await f.recordPrivateFieldMerge();
    await expectPrivateFieldMerge(f, receipt);
  });

  test(
    'an invitation acceptance appears once despite requiring no action',
    () async {
      final f = await AttentionFixture.create(fixture());
      await f.acceptInvite();
      final row = await f.api.oauth.query(
        '''
SELECT id FROM public.notification_outbox
WHERE account_id = @owner AND kind = 'inviteAccepted' AND NOT requires_action
''',
        {'owner': f.owner},
      );
      final receipt = row.single.single;
      await clearLag();
      expect(singleChange(await f.page(), 'inviteAccepted')['id'], receipt);
    },
  );

  test('a Request author sees the new member join once', () async {
    final f = await AttentionFixture.create(fixture());
    await f.offer();
    await f.admit();
    await clearLag();
    final change = singleChange(await f.page(), 'participantJoined');
    expect(change.values, containsAll([f.request, f.peer]));
  });

  test('the accepted helper sees their admission once', () async {
    final f = await AttentionFixture.create(fixture(), asHelper: true);
    await f.offer();
    await f.admit();
    final row = await f.api.oauth.query(
      '''
SELECT id FROM public.notification_outbox
WHERE account_id = @peer AND beacon_id = @request
  AND presentation_payload->>'eventType' = 'offerAccepted'
''',
      {'peer': f.peer, 'request': f.request},
    );
    final receipt = row.single.single;
    await clearLag();
    expect(singleChange(await f.page(), 'offerAccepted')['id'], receipt);
  });

  test('a completed Request leaves one closure change', () async {
    final f = await AttentionFixture.create(fixture(), asHelper: true);
    await f.offer();
    await f.admit();
    await getIt<ClosureCase>().close(authorId: f.owner, beaconId: f.request);
    final rows = await f.api.oauth.query(
      '''
SELECT id FROM public.notification_outbox
WHERE account_id = @peer AND beacon_id = @request
  AND presentation_payload->>'eventType' = 'closureFinalized'
''',
      {'peer': f.peer, 'request': f.request},
    );
    final receipt = rows.single.single;
    await clearLag();
    expect(singleChange(await f.page(), 'closureFinalized')['id'], receipt);
  });

  for (final discussions in [false, true]) {
    test(
      'a mention appears once with ${discussions ? 'untrusted text with discussions.read' : 'no excerpt leakage without discussions.read'}',
      () async {
        final f = await AttentionFixture.create(
          fixture(),
          discussions: discussions,
        );
        await f.offer();
        await f.admit();
        final receipt = await f.mention();
        await clearLag();
        final page = await f.page();
        final change = singleChange(page, 'roomMention');
        expect(change['id'], receipt);
        if (discussions) {
          expect(change['excerpt'], readText(mentionText, by: 'other'));
        } else {
          expect(change['excerpt'], {'redacted': 'discussions.read'});
          expect(jsonEncode(page), isNot(contains(mentionText)));
        }
      },
    );
  }
});
