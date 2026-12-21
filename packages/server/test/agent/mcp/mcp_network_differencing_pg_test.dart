@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_network_fixture.dart';
import 'mcp_people_read_pg_fixture.dart' show peopleListTool;

final actor = LifecycleActors();
const _since = '2021-01-01T00:00:00Z';

Future<Map<String, JsonObject>> _snapshot(
  KnowledgeViewer me,
  String target, [
  List<String> absent = const [],
]) async {
  final results = <String, JsonObject>{};
  for (final tool in [statistics, relationships, mutualTrust, changes]) {
    final result = await me.network(tool, {
      if (personReads.contains(tool)) 'person_id': target,
      if (tool == changes) 'since': _since,
    }, absent);
    results[tool] = {...result}..remove('asOf');
    if (tool == changes) results[tool]!.remove('to');
  }
  return results;
}

Future<void> main() => networkTests('network_visibility', actor, (viewer) {
  test(
    'an invisible person linked to visible peers changes no network response',
    () async {
      final me = viewer();
      final target = await me.invitee('Selected', DateTime.utc(2022));
      final friend = await me.mutual('Other visible person');
      await me.people.voteFor(target, friend);
      await me.people.voteFor(friend, target);
      final before = await _snapshot(me, target);
      expect(before[statistics]!['people'], 2);
      expect(personIds(before[mutualTrust]!['personIds']), contains(friend));
      expect(personIds(before[changes]!['events']), [target]);
      final hidden = await me.people.createUser('Invisible neighbour');
      for (final peer in [target, friend]) {
        await me.people.voteFor(hidden, peer);
        await me.people.voteFor(peer, hidden);
        await me.derived(peer, hidden);
        await me.derived(hidden, peer);
      }
      expect(
        await _snapshot(me, target, [hidden, 'Invisible neighbour']),
        before,
      );
    },
  );

  for (final byViewer in [false, true]) {
    for (final bridge in [false, true]) {
      test(
        'blocking ${bridge ? 'an intermediary' : 'a peer'} ${byViewer ? 'by the viewer' : 'from the other side'} removes only authorized rows and paths, without a removal signal',
        () async {
          final me = viewer();
          final target = await me.people.createUser('Visible endpoint');
          await me.visibleTo(me.id, target);
          final middle = await me.invitee('Bridge person', DateTime.utc(2022));
          final peer = await me.invitee(
            'Peripheral person',
            DateTime.utc(2023),
          );
          for (final id in [middle, peer]) {
            await me.people.voteFor(target, id);
            await me.people.voteFor(id, target);
            await me.visibleTo(me.id, id);
            await me.visibleTo(target, id);
          }
          await me.derived(me.id, middle);
          await me.derived(middle, target);
          final removed = bridge ? middle : peer;
          final survivor = bridge ? peer : middle;
          final path = [me.id, middle, target];
          Future<void> verify(
            Map<String, JsonObject> snapshot,
            List<String> expected,
            List<String> chain,
          ) async {
            // The endpoint is listed too, even though neither side marked
            // trust. Only the two invitees contribute to the other counts.
            final listed = await me.read(peopleListTool, {'kind': 'user'});
            expect(listed['nextCursor'], isNull);
            final accounts = ids(listed['people']);
            expect(accounts, unorderedEquals([target, ...expected]));
            expect(snapshot[statistics]!['people'], accounts.length);
            for (final count in [
              'trustedByMe',
              'trustsMe',
              'mutualTrust',
              'joinedByMyInvitation',
            ]) {
              expect(
                snapshot[statistics]![count],
                expected.length,
                reason: count,
              );
            }
            expect(
              personIds(snapshot[relationships]!['mutualFriends']),
              unorderedEquals(expected),
            );
            expect(personIds(snapshot[relationships]!['trustChain']), chain);
            expect(
              personIds(snapshot[mutualTrust]!['personIds']),
              unorderedEquals(expected),
            );
            final events = jsonRows(snapshot[changes]!['events']);
            expect(personIds(events), unorderedEquals(expected));
            expect(events.map((e) => e['type']), everyElement('joined'));
          }

          final appPath = ids(
            await me.graph(
              'constellationTrustChain',
              'constellationTrustChain(personId: "$target") { userId }',
            ),
            'userId',
          );
          expect(appPath, path);
          final partners = await me.graph(
            'constellationMutualTrust',
            'constellationMutualTrust(personId: "$target")',
          );
          expect(partners, unorderedEquals([middle, peer]));
          final before = await _snapshot(me, target);
          await verify(before, [middle, peer], path);
          await me.block(removed, byViewer: byViewer);
          final after = await _snapshot(me, target, [
            removed,
            if (bridge) 'Bridge person' else 'Peripheral person',
            'person_unavailable',
            'blocked',
            if (bridge) '2022-01-01' else '2023-01-01',
          ]);
          await verify(after, [survivor], bridge ? [] : path);
          expect(
            after[changes]!['unavailable'],
            before[changes]!['unavailable'],
          );
          for (final tool in personReads) {
            expect(
              refusal(
                await me.networkCall(tool, {'person_id': removed}),
              )['code'],
              'person_unavailable',
            );
          }
        },
      );
    }
  }
  for (final tool in personReads) {
    test(
      '$tool refuses unknown, invisible and either blocked identity with identical bytes',
      () async {
        final me = viewer();
        final invisible = await me.people.createUser('Invisible');
        final inbound = await me.mutual('Blocks viewer');
        final outbound = await me.mutual('Blocked by viewer');
        await me.block(inbound, byViewer: false);
        await me.block(outbound, byViewer: true);
        List<int>? baseline;
        for (final id in [generateId('U'), invisible, inbound, outbound]) {
          final response = await me.networkCall(tool, {'person_id': id});
          expect(refusal(response)['code'], 'person_unavailable');
          expect(response.body, isNot(contains(id)));
          // The MCP probe sends one fixed JSON-RPC id, so compare even that.
          baseline ??= response.bodyBytes;
          expect(response.bodyBytes, orderedEquals(baseline));
        }
      },
    );
  }
});
