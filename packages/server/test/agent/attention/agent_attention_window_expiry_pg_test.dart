@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart' show requireResult;
import '../mcp/mcp_people_read_pg_fixture.dart' show callPeopleReadTool;
import '../mcp/mcp_tool_error_fixture.dart';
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
      toolErrorDetails(resumed),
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
      toolErrorDetails(acked),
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

  group('attention window idle expiry', () {
    test(
      'refuses a stale cursor before any fresh check-in and redelivers all changes',
      () async {
        final f = await AttentionFixture.create(fixture());
        final expected = await f.threeChanges();
        final before = await f.checkpoint();
        final first = await f.page(limit: 2);
        expect(ids(first), expected.take(2).toList());
        expect(cursor(first), isNotNull);
        await _backdateWindows(f, await _grantForWindow(f, first));

        final response = await callPeopleReadTool(
          f.api,
          f.token,
          'tentura_attention',
          {
            'limit': 2,
            'window_id': first['window_id'],
            'cursor': cursor(first),
          },
        );
        final resumed = requireResult(response);
        expect(resumed['isError'], isTrue, reason: response.body);
        expect(
          toolErrorDetails(resumed),
          isA<JsonObject>()
              .having(
                (output) => output['code'],
                'code',
                'invalid_window_cursor',
              )
              .having(
                (output) => output['changes'],
                'changes',
                anyOf(isNull, isEmpty),
              ),
        );

        final fresh = await f.page();
        expect(fresh['window_id'], isNot(first['window_id']));
        expect(ids(fresh), expected);
        expect(await f.checkpoint(), before);
      },
    );

    test(
      'refuses to acknowledge a fully fetched stale window without changing the checkpoint',
      () async {
        final f = await AttentionFixture.create(fixture());
        final expected = await f.threeChanges();
        final page = await f.page();
        expect(ids(page), expected);
        expect(cursor(page), isNull);
        await _backdateWindows(f, await _grantForWindow(f, page));
        final before = await f.checkpoint();

        final response = await f.callAck(page);
        final acked = requireResult(response);
        expect(acked['isError'], isTrue, reason: response.body);
        expect(
          toolErrorDetails(acked),
          containsPair('code', 'window_not_complete'),
        );
        expect(await f.checkpoint(), before);
      },
    );

    test('a window idle for 23 hours can finish and save its upper', () async {
      final f = await AttentionFixture.create(fixture());
      final expected = await f.threeChanges();
      final first = await f.page(limit: 2);
      expect(ids(first), expected.take(2).toList());
      expect(cursor(first), isNotNull);
      await _backdateWindows(
        f,
        await _grantForWindow(f, first),
        hours: 23,
        preserveUpper: true,
      );

      final last = await f.page(limit: 2, after: first);
      expect(last['window_id'], first['window_id']);
      expect(ids(last), [expected.last]);
      expect(cursor(last), isNull);

      await f.ack(last);
      expect(await f.checkpoint(), upper(first));
    });

    for (final hasCheckpoint in [false, true]) {
      test(
        'another grant prunes an abandoned window '
        '${hasCheckpoint ? 'without changing its checkpoint' : 'without creating a checkpoint'}',
        () async {
          final api = fixture();
          final abandoned = await AttentionFixture.create(api);
          final live = await AttentionFixture.create(api);
          final acknowledged = hasCheckpoint ? await abandoned.page() : null;
          if (acknowledged != null) await abandoned.ack(acknowledged);
          final stale = await abandoned.page();
          final staleGrant = await _grantForWindow(abandoned, stale);
          final before = await _grantCheckpoint(abandoned, staleGrant);
          if (acknowledged == null) {
            expect(before, isNull);
          } else {
            expect(before?.upper, upper(acknowledged));
          }
          await _backdateWindows(abandoned, staleGrant);
          expect(await _windows(abandoned, staleGrant), [stale['window_id']]);

          // Record receipts after the abandoned grant is stale so another grant's
          // check-in cannot open under a conservative cutoff that predates them.
          final expected = await live.threeChanges();
          final fresh = await live.page();
          expect(ids(fresh), expected);
          expect(await _grantForWindow(live, fresh), isNot(staleGrant));
          expect(await _grantCheckpoint(abandoned, staleGrant), before);
          expect(await _windows(abandoned, staleGrant), isEmpty);
        },
      );
    }
  });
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

Future<({DateTime upper, String boundaryIds})?> _grantCheckpoint(
  AttentionFixture f,
  String grant,
) async {
  final rows = await f.api.oauth.query(
    '''
SELECT upper, boundary_ids::text FROM public.agent_attention_checkpoint
WHERE grant_id = @grant
''',
    {'grant': grant},
  );
  final row = rows.singleOrNull;
  if (row == null) return null;
  return (upper: row[0]! as DateTime, boundaryIds: row[1]! as String);
}

Future<void> _backdateWindows(
  AttentionFixture f,
  String grant, {
  int hours = 25,
  bool preserveUpper = false,
}) async {
  // For a resumable window, leave its snapshot upper intact: it bounds event
  // delivery and is the checkpoint value the client expects after ack.
  // The expiry cases shift upper too, so no other timestamp looks recent.
  final assignments =
      (await f.api.oauth.query(
            '''
SELECT string_agg(format('%I = %I - make_interval(hours => %s)',
                         column_name, column_name, @hours::int), ', ')
FROM information_schema.columns
WHERE table_schema = 'public' AND table_name = 'agent_attention_window'
  AND data_type IN ('timestamp with time zone', 'timestamp without time zone')
  AND column_name NOT IN ('lower', 'after_at')
  AND NOT (@preserveUpper::boolean AND column_name = 'upper')
''',
            {'hours': hours, 'preserveUpper': preserveUpper},
          )).single.single!
          as String;
  await f.api.oauth.query(
    'UPDATE public.agent_attention_window SET $assignments WHERE grant_id = @grant',
    {'grant': grant},
  );
}
