@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../activity/agent_activity_pg_fixture.dart' show ActivityApi;
import '../mcp/mcp_transport_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../token/oauth_token_pg_fixture.dart' show OAuthTokenFixture;
import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_replay', (fixture) {
  test(
    'revocation retries and altered arguments cannot spend a unit or change existing credits',
    () async {
      final r = await Review.open(fixture());
      await r.act('acknowledge');
      await r.finish();
      await r.seedCredit(r.author);
      await r.seedCredit(r.author, tag: 'storage');
      final before = await r.snapshot(r.author);
      final logs = await r.f.api.activity(r.author.jwt, r.author.grant);
      for (final tag in ['transport', 'transport', 'storage']) {
        expectUnknownTool(
          await r.f.send(
            revokeTool,
            r.id,
            key: 'save-review',
            fields: {...r.revocation, 'tag': tag},
            confirm: true,
          ),
        );
        expect(await r.snapshot(r.author), before);
        expect(await r.f.api.activity(r.author.jwt, r.author.grant), logs);
      }
    },
  );
  for (final action in reviewActions) {
    test(
      '$action replays only the original arguments, audits and charges once, and respects the outward limit',
      () async {
        final r = await Review.open(fixture());
        final caller = r.actor(action);
        final db = r.f.api.oauth;
        const tool = actTool;
        if (action == 'done' || action == 'skip') await r.act('support');
        final fields = r.fields(action);
        final changed = switch (action) {
          'outcome' => r.fields(action, {'outcome': 'notDone'}),
          'story' => r.fields(action, {'body': 'Another story'}),
          'split' => r.fields(action, {'split': r.shares(40, 40)}),
          'mark' || 'support' => r.fields(action, {'on': false}),
          'done' => r.fields('skip'),
          'skip' => r.fields('done'),
          _ => r.fields(action, {'attribution': 'anonymous'}),
        };
        final before = await r.snapshot(caller);
        final units = await caller.usage();
        Future<List<JsonObject>> audit() async {
          final page = await r.f.api.activity(caller.jwt, caller.grant);
          expect(page['nextCursor'], isNull);
          return jsonRows(page['items']);
        }

        final logsBefore = await audit();
        const op = 'save-review';
        final first = expectApplied(
          await r.f.send(
            tool,
            r.id,
            caller: caller,
            key: op,
            fields: fields,
          ),
        );
        final after = await r.snapshot(caller);
        expect(
          after['rows'],
          action == 'acknowledge'
              ? equals(before['rows'])
              : isNot(equals(before['rows'])),
        );
        expect(after['units'], units + 1);
        final logs = await audit();
        expect(logs, hasLength(logsBefore.length + 1));
        expect(logs.where((item) => item['operationId'] == op), [
          containsPair('tool', tool),
        ]);
        final again = await r.f.send(
          tool,
          r.id,
          caller: caller,
          key: op,
          fields: fields,
        );
        expect(expectApplied(again), first);
        expect(await audit(), logs);
        expect(await r.snapshot(caller), after);
        expectMcpRefusal(
          await r.f.send(
            tool,
            r.id,
            caller: caller,
            key: op,
            fields: changed,
          ),
          'operation_id_reused',
        );
        expect(await r.snapshot(caller), after);
        const limited = 'at-limit';
        final active = await db.lookupAccess(caller.token);
        final limit = active!.grant.consent.policy.dailyOutwardBudget!;
        await db.query(
          "UPDATE public.agent_budget_usage SET units=@limit WHERE grant_id=@grant::uuid AND utc_day=(now() AT TIME ZONE 'UTC')::date",
          {'grant': caller.grant, 'limit': limit},
        );
        final exhausted = await r.snapshot(caller);
        expect(exhausted['units'], limit);
        expectMcpRefusal(
          await r.f.send(
            tool,
            r.id,
            caller: caller,
            key: limited,
            fields: changed,
          ),
          'rate_limited',
        );
        expect(await r.snapshot(caller), exhausted);
      },
    );
  }
  test(
    'new operation ids each cost one unit but leave one outcome, support, mark, commit and no acknowledgements or credit',
    () async {
      final r = await Review.open(fixture());
      for (final (action, table) in const [
        ('outcome', 'outcome'),
        ('support', 'support'),
        ('mark', 'mark'),
        ('done', 'commit'),
        ('acknowledge', 'acknowledgement'),
      ]) {
        final caller = r.actor(action);
        final units = await caller.usage();
        for (var n = 1; n <= 2; n++) {
          await r.act(action);
          expect(await caller.usage(), units + n);
          final rows = await r.f.api.oauth.query(
            'SELECT 1 FROM public.beacon_closure_$table WHERE beacon_id=@id',
            {'id': r.id},
          );
          expect(
            rows,
            hasLength(action == 'acknowledge' ? 0 : 1),
            reason: action,
          );
        }
      }
      await r.finish();
      expect(await r.credits(r.author), isEmpty);
    },
  );
  test('a story cannot publish the author’s stored contact email', () async {
    final r = await Review.open(fixture());
    const email = 'driver@example.com';
    await importPhantomContact(r.f.data.privacy, r.author.id, email: email);
    final before = await r.snapshot(r.author);
    expectPrivacyRefusal(
      await r.send('story', args: {'body': 'Ask $email for directions'}),
      storedContactReason,
      [email],
    );
    expect(await r.snapshot(r.author), before);
    expect((await r.state(r.author))['story'], isNull);
  });
  test(
    'later app edits to outcome, mark and support replace what the assistant last saw',
    () async {
      final r = await Review.open(fixture());
      await r.act('outcome');
      await r.act('mark');
      await r.act('support');
      final initial = await r.state(r.author);
      expect(initial['outcomes'], [
        {'helperId': r.a.id, 'outcome': 'done'},
      ]);
      expect(initial['myMarks'], [r.b.id]);
      expect((await r.state(r.a))['mySupport'], [r.b.id]);
      expect((await r.read(r.author))['outcomes'], initial['outcomes']);
      expect((await r.read(r.a))['mySupport'], [r.b.id]);
      expect(
        await r.mutate(
          r.author,
          'closureSaveOutcome',
          'helperId:"${r.a.id}", outcome: cantJudge',
        ),
        isTrue,
      );
      expect(
        await r.mutate(
          r.author,
          'closureSetMark',
          'targetId:"${r.b.id}", on:false',
        ),
        isTrue,
      );
      expect(
        await r.mutate(
          r.a,
          'closureToggleSupport',
          'targetId:"${r.c.id}", on:true',
          '{released}',
        ),
        containsPair('released', r.b.id),
      );
      final latest = await r.read(r.author);
      expect(latest['outcomes'], [
        {'helperId': r.a.id, 'outcome': 'cantJudge'},
      ]);
      expect(latest['myMarks'], isEmpty);
      expect((await r.read(r.a))['mySupport'], [r.c.id]);
    },
  );
}, lastInclusiveVersion: '0436');
