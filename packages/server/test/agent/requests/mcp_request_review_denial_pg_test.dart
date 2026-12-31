@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/data/database/migration/_migrations.dart'
    show m0442;

import '../../../tool/mcp_conformance/probe.dart';
import '../grants/agent_grants_pg_fixture.dart'
    show AgentGrantsPgFixture, revokeGrant;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_request_review_fixture.dart';

Future<void> _unavailable(
  Review r,
  String action, {
  KnowledgeViewer? caller,
  bool stale = false,
}) async {
  final who = caller ?? r.actor(action);
  final before = await r.snapshot(who);
  final unknown = await r.send(action, who: who, request: generateId('B'));
  expectMcpRefusal(unknown, 'request_unavailable');
  final reply = await r.send(
    action,
    who: who,
    args: {if (stale) 'expected_epoch': r.epoch + 1},
  );
  expectMcpRefusal(reply, 'request_unavailable');
  expect(
    requireResult(reply),
    requireResult(unknown),
    reason: '$action leaks why the Request was unavailable',
  );
  expect(
    await r.snapshot(who),
    before,
    reason: '$action changed a refused review',
  );
}

// Keep pre-retirement review snapshots, but install the independent table
// that the current reopen path clears.
Future<void> main() => lifecycleTests(
  'review_denial',
  _denialTests,
  lastInclusiveVersion: '0436',
  extraStatements: m0442.statements,
);

void _denialTests(Lifecycle Function() fixture) {
  test(
    'helpers cannot judge for the author and authors cannot vote for helpers',
    () async {
      final r = await Review.open(fixture());
      for (final action in ['outcome', 'story', 'split']) {
        await _unavailable(r, action, caller: r.b);
      }
      for (final action in voteActions) {
        await _unavailable(r, action, caller: r.author);
      }
    },
  );
  for (final departure in ['voluntary', 'removed']) {
    test(
      'a $departure departure allows marks but not votes or author decisions',
      () async {
        final r = await Review.open(fixture(), departure: departure);
        expect((await r.state(r.c))['role'], 'member');
        for (final action in ['outcome', 'story', 'split', ...voteActions]) {
          await _unavailable(r, action, caller: r.c);
        }
        await r.act('mark', who: r.c);
        expect((await r.state(r.c))['myMarks'], [r.b.id]);
      },
    );
  }
  test(
    'a valid member id from another live Request cannot redirect a review',
    () async {
      final r = await Review.open(fixture());
      final other = await Review.open(r.f);
      expect((await other.read(other.a))['role'], 'voter');
      final before = await other.snapshot(other.author);
      for (final action in ['outcome', 'mark', 'support', 'acknowledge']) {
        await r.invalid(action, {'user_id': other.a.id});
      }
      expect(await other.snapshot(other.author), before);
    },
  );
  for (final condition in [
    'outside the roster',
    'stale epoch',
    'after reopening',
    'from a previous Final check',
  ]) {
    test(
      'writes $condition give the same refusal as an unknown Request and spend nothing',
      () async {
        final r = await Review.open(fixture());
        final outsider = condition == 'outside the roster'
            ? await r.f.reader(r.id)
            : null;
        if (condition == 'after reopening' ||
            condition == 'from a previous Final check') {
          await r.f.apply(reopenTool, r.id);
          expect((await r.f.app(r.id)).status, BeaconStatus.open);
          if (condition == 'from a previous Final check') {
            await getIt<ClosureCase>().close(
              authorId: r.author.id,
              beaconId: r.id,
            );
            expect((await r.state(r.author))['epoch'], r.epoch + 1);
          }
        }
        for (final action in reviewActions) {
          await _unavailable(
            r,
            action,
            caller: outsider,
            stale: condition == 'stale epoch',
          );
        }
      },
    );
  }
  test(
    'finalization allows only private marks at the finalized epoch',
    () async {
      final r = await Review.open(fixture());
      await r.finish();
      for (final action in reviewActions) {
        if (action == 'mark') {
          await r.act(action);
          expect((await r.state(r.author))['myMarks'], [r.b.id]);
          expect((await r.state(r.b))['myMarks'], isEmpty);
        } else {
          await _unavailable(r, action);
        }
      }
    },
  );
  test(
    'a stale epoch cannot change a finalized mark',
    () async {
      final r = await Review.open(fixture());
      await r.finish();
      await _unavailable(r, 'mark', stale: true);
      expect((await r.state(r.author))['myMarks'], isEmpty);
    },
  );
  test(
    'a revoked grant is unauthenticated and a read-only grant lists and reaches only the review read',
    () async {
      final r = await Review.open(fixture());
      final api = r.f.api;
      final calls = {
        reviewTool: {'request_id': r.id},
        actTool: {
          'request_id': r.id,
          'operation_id': 'set-story',
          ...r.fields('story'),
        },
        revokeTool: {
          'request_id': r.id,
          'operation_id': 'withdraw',
          ...r.revocation,
        },
      };
      final before = await r.snapshot(r.author);
      await api.expectMutationSuccess(
        r.author.jwt,
        revokeGrant(r.author.grant),
        'agentGrantRevoke',
      );
      for (final call in calls.entries) {
        expectMcpUnauthenticated(await r.author.call(call.key, call.value));
      }
      expect(await r.snapshot(r.author), before);
      final reader = await writer(api, r.author.id, scopes: ['tentura.read']);
      final readerBefore = await r.snapshot(reader);
      final names = listedMcpToolNames(
        await listMcpTools(api.probe, reader.token),
      );
      expect(names, contains(reviewTool));
      expect((await r.read(reader))['role'], 'author');
      expect(names, isNot(contains(actTool)));
      expect(names, isNot(contains(revokeTool)));
      expectMcpScopeDenial(
        await reader.call(actTool, calls[actTool]!),
        'requests.write',
      );
      expectUnknownTool(await reader.call(revokeTool, calls[revokeTool]!));
      expect(await r.snapshot(reader), readerBefore);
    },
  );
}
