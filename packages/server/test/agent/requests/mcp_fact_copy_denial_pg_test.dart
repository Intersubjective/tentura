@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_fact_copy_save_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';

Future<void> main() => lifecycleTests('fact_copy_denial', (fixture) {
  for (final sources in [true, false]) {
    test(
      sources
          ? 'unknown, hidden and removed sources cannot be distinguished by copying'
          : 'unknown destinations, unjoined Requests and foreign drafts give the same refusal',
      () async {
        final api = fixture().api;
        final room = await FactRoom.create(api);
        final caller = await FactSession.open(room, asUser: room.author);
        final source = await FactRoom.create(api);
        await source.invite(member: false, user: caller.who.id);
        final fact = await source.pin('Visible route', files: true);
        final hidden = await source.pin(
          'Secret route',
          visibility: 1,
          files: true,
        );
        final removed = await source.pin('Withdrawn route');
        await source.remove(removed);
        final draft = await FactRoom.create(api, draft: true);
        final unjoined = await FactRoom.create(api);
        await unjoined.invite(member: false, user: caller.who.id);
        final ids = sources
            ? [missingFact(fact), hidden, removed]
            : [generateId('B'), unjoined.id, draft.id];
        final before = await caller.content();
        List<int>? refusal;
        for (final id in ids) {
          final args = sources ? target(room.id, id) : target(id, fact);
          final reply = await caller.attempt(copyFact, args);
          expectUnavailable(reply, [...ids, room.id, source.id, fact, 'route']);
          refusal ??= reply.bodyBytes;
          expect(reply.bodyBytes, refusal);
          expect(await caller.content(), before);
        }
        // Prove the opposite endpoint of each denied pair is usable.
        await caller.createCopy(fact);
      },
    );
  }

  test(
    'closed Requests, expired Posts and the source itself cannot receive a copy',
    () async {
      final source = await FactRoom.create(fixture().api);
      final caller = await FactSession.open(source, asUser: source.author);
      final fact = await source.pin('Meeting map', files: true);
      final destinations = [
        source,
        await FactRoom.create(
          source.api,
          owner: source.author,
          status: BeaconStatus.closed,
        ),
        await FactRoom.create(
          source.api,
          owner: source.author,
          post: true,
          expired: true,
        ),
      ];
      final before = await caller.content();
      for (final dest in destinations) {
        final reply = await caller.attempt(copyFact, target(dest.id, fact));
        refused(reply);
        absent(reply.body, ['confirmation_required', 'Meeting map']);
        expect(await caller.content(), before);
      }
    },
  );

  test(
    'the per-user quota stops the next MCP copy across destinations but not another member',
    () async {
      final api = fixture().api;
      final source = await FactRoom.create(api);
      final room = await FactRoom.create(api, owner: source.author);
      final next = await FactRoom.create(api, owner: source.author);
      final caller = await FactSession.open(room, asUser: source.author);
      final fact = await source.pin('New route', files: true);
      // The production limiter counts recent copied revisions by actor,
      // not by destination. Exercise it with a two-copy test window.
      await caller.createCopy(await source.pin('First route'));
      await caller.createCopy(await source.pin('Second route'));
      expect(await room.appList(caller.who), hasLength(2));
      expect(await caller.who.usage(), 2);
      final before = await caller.content();
      expectMcpRefusal(
        await caller.attempt(copyFact, target(next.id, fact)),
        'rate_limited',
      );
      expect(await caller.content(), before);
      expect(await caller.who.usage(), 2);

      final member = await source.invite();
      await next.invite(user: member);
      final other = await FactSession.open(next, asUser: member);
      await other.createCopy(fact);
    },
  );

  test(
    'a discussion reader can list saved Facts but neither discovers nor calls any transfer write',
    () async {
      final source = await FactRoom.create(fixture().api);
      final room = await FactRoom.create(source.api, owner: source.author);
      final fact = await source.pin('Gate documents', files: true);
      final reader = await factReader(room.api, room.author, discussion: true);
      await reader.appSave(source.id, fact);
      final tools = listedMcpToolNames(
        await listMcpTools(room.api.probe, reader.token),
      );
      expect(tools, contains(savedFacts));
      expect((await reader.saved()).single['factCardId'], fact);
      final caller = FactSession(room, reader);
      final before = await caller.content();
      final pointers = await reader.rows('user_saved_fact');
      for (final tool in [copyFact, saveFact, unsaveFact]) {
        expect(tools, isNot(contains(tool)));
        final response = await reader.call(tool, {
          'operation_id': 'denied-$tool',
          'fact_id': fact,
          if (tool != unsaveFact)
            'request_id': tool == copyFact ? room.id : source.id,
        });
        expectMcpScopeDenial(response, 'discussions.write');
        expect(await reader.rows('user_saved_fact'), pointers);
        expect(await caller.content(), before);
      }
    },
  );

  for (final loss in [
    'grant revocation',
    'source membership loss',
    'destination membership loss',
  ]) {
    test('a pending copy cannot be confirmed after $loss', () async {
      final f = fixture();
      final restricted = await FactRoom.create(f.api, owner: f.author.id);
      final user = (await f.data.admitCommitters(
        restricted.id,
        count: 1,
      )).single;
      final own = await FactRoom.create(f.api, owner: user);
      final source = loss == 'source membership loss' ? restricted : own;
      final dest = source == restricted ? own : restricted;
      final fact = await source.pin(
        'Private instructions',
        visibility: 1,
        files: true,
      );
      final caller = await FactSession.open(
        dest,
        asUser: user,
        confirmAll: true,
      );
      final fields = {'fact_id': fact};
      final initial = await caller.content();
      final key = expectConfirmationRequired(
        await caller.attempt(copyFact, fields),
      );
      expect(await caller.content(), initial);
      final revoked = loss == 'grant revocation';
      if (revoked) {
        await f.api.expectMutationSuccess(
          caller.who.jwt,
          revokeGrant(caller.who.grant),
          'agentGrantRevoke',
        );
      } else {
        await removeHelper(restricted, user);
      }
      final before = await caller.content();
      final reply = await caller.attempt(
        copyFact,
        fields,
        operation: key,
        confirm: true,
      );
      if (revoked) {
        expectMcpUnauthenticated(reply);
      } else {
        refused(reply);
        absent(reply.body, ['confirmation_required', 'Private instructions']);
      }
      expect(await caller.content(), before);
      expect(await caller.who.usage(), 0);
    });
  }
}, factCopyRateMax: 2);
