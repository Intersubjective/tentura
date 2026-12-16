@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../mcp/mcp_people_read_pg_fixture.dart' show callPeopleReadTool;
import 'agent_attention_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('attention_expiry', (fixture) {
  test(
    'a fresh check-in prunes abandoned windows without advancing the checkpoint',
    () async {
      final f = await AttentionFixture.create(fixture());
      final acknowledged = await f.page();
      await f.ack(acknowledged);
      final before = await f.checkpoint();
      expect(before, upper(acknowledged));

      final abandoned = [for (var i = 0; i < 5; i++) await f.page()];
      final grant = await _grantForWindow(f, abandoned.first);
      expect(
        await _windows(f, grant),
        unorderedEquals([
          for (final page in abandoned) page['window_id'],
        ]),
      );
      await _backdateWindows(f, grant);

      final fresh = await f.page();

      expect(await f.checkpoint(), before);
      expect(await _windows(f, grant), [fresh['window_id']]);
    },
  );

  test('an expired window cannot be resumed or acknowledged', () async {
    final f = await AttentionFixture.create(fixture());
    final expected = await f.threeChanges();
    final first = await f.page(limit: 2);
    expect(ids(first), expected.take(2).toList());
    expect(cursor(first), isNotNull);
    final before = await f.checkpoint();
    await _backdateWindows(f, await _grantForWindow(f, first));

    // Opening the new window must redeliver the unacknowledged changes.
    expect(ids(await f.page()), expected);
    final resumeResponse = await callPeopleReadTool(
      f.api,
      f.token,
      'tentura_attention',
      {'limit': 2, 'window_id': first['window_id'], 'cursor': cursor(first)},
    );
    final ackResponse = await f.callAck(first);
    final checkpoint = await f.checkpoint();

    final resumed = requireResult(resumeResponse);
    expect(resumed['isError'], isTrue, reason: resumeResponse.body);
    expect(
      resumed['structuredContent'],
      anyOf(
        isNull,
        isA<JsonObject>().having(
          (output) => output['changes'],
          'changes',
          anyOf(isNull, isEmpty),
        ),
      ),
    );
    final acked = requireResult(ackResponse);
    expect(acked['isError'], isTrue, reason: ackResponse.body);
    expect(
      acked['structuredContent'],
      containsPair('code', 'window_not_complete'),
    );
    expect(checkpoint, before);
  });

  test(
    'a live window can finish and save its upper after another check-in',
    () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();
      final first = await f.page(limit: 2);
      expect(ids(first), expected.take(2).toList());
      expect(cursor(first), isNotNull);

      final overlap = await f.page();
      expect(overlap['window_id'], isNot(first['window_id']));
      final last = await f.page(limit: 2, after: first);
      expect(last['window_id'], first['window_id']);
      expect(upper(last), upper(first));
      expect(ids(last), [expected.last]);
      expect(cursor(last), isNull);

      await f.ack(last);
      expect(await f.checkpoint(), upper(first));
    },
  );
});

Future<String> _grantForWindow(AttentionFixture f, JsonObject page) async =>
    (await f.api.oauth.query(
          '''
SELECT grant_id::text FROM public.agent_attention_window WHERE id = @window
''',
          {'window': page['window_id']},
        )).single.single!
        as String;

Future<List<Object?>> _windows(AttentionFixture f, String grant) async => [
  for (final row in await f.api.oauth.query(
    '''
SELECT id::text FROM public.agent_attention_window WHERE grant_id = @grant
''',
    {'grant': grant},
  ))
    row.single,
];

Future<void> _backdateWindows(AttentionFixture f, String grant) async {
  // Age the capture time and any lifetime timestamps, without modifying
  // the checkpoint's lower bound or the last delivered event's position.
  final assignments =
      (await f.writer.execute('''
SELECT string_agg(format('%I = %I - make_interval(hours => 25)',
                         column_name, column_name), ', ')
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'agent_attention_window'
  AND data_type IN ('timestamp with time zone', 'timestamp without time zone')
  AND column_name NOT IN ('lower', 'after_at')
''')).single.single!
          as String;
  await f.api.oauth.query(
    'UPDATE public.agent_attention_window SET $assignments WHERE grant_id = @grant',
    {'grant': grant},
  );
}
