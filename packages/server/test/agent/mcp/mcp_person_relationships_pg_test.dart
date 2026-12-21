@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_network_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => networkTests('person_relations', actor, (viewer) {
  for (final reciprocal in [false, true]) {
    test(
      '${reciprocal ? 'reciprocal' : 'outgoing only'} trust reports explicit directions, app mutual friends and ordered path',
      () async {
        final me = viewer();
        final peer = await me.people.createUser('Selected');
        final shared = await me.mutual('Shared');
        await me.visibleTo(me.id, peer);
        await me.visibleTo(me.id, shared);
        await me.visibleTo(peer, shared);
        await me.people.voteFor(me.id, peer);
        if (reciprocal) await me.people.voteFor(peer, me.id);
        await me.derived(me.id, peer);
        final friends = ids(
          await me.graph('mutualFriends', 'mutualFriends(id: "$peer") { id }'),
        );
        final chain = ids(
          await me.graph(
            'constellationTrustChain',
            'constellationTrustChain(personId: "$peer") { userId }',
          ),
          'userId',
        );
        expect(friends, [shared]);
        expect(chain, [me.id, peer]);
        final result = await me.network(relationships, {'person_id': peer});
        expect(result['trustedByMe'], true);
        expect(result['trustsMe'], reciprocal);
        expect(personIds(result['mutualFriends']), unorderedEquals(friends));
        expect(personIds(result['trustChain']), chain);
      },
    );
  }
  test(
    'a visible person without a path has the same empty trust chain as the app',
    () async {
      final me = viewer();
      final peer = await me.people.createUser('Visible without marks');
      await me.visibleTo(me.id, peer);
      final path = ids(
        await me.graph(
          'constellationTrustChain',
          'constellationTrustChain(personId: "$peer") { userId }',
        ),
        'userId',
      );
      expect(path, isEmpty);
      final result = await me.network(relationships, {'person_id': peer});
      expect(result['trustChain'], path);
      expect(result['trustedByMe'], false);
      expect(result['trustsMe'], false);
    },
  );
  test(
    'mutual trust matches the app, excluding one-way marks and derived reciprocal edges',
    () async {
      final me = viewer();
      final peer = await me.mutual('Selected');
      final mutual = await me.mutual('Reciprocal');
      final oneWay = await me.mutual('One way');
      final derived = await me.mutual('Derived');
      await me.people.voteFor(peer, mutual);
      await me.people.voteFor(mutual, peer);
      await me.people.voteFor(peer, oneWay);
      await me.derived(peer, derived);
      await me.derived(derived, peer);
      final app = await me.graph(
        'constellationMutualTrust',
        'constellationMutualTrust(personId: "$peer")',
      );
      expect(app, unorderedEquals([me.id, mutual]));
      final result = await me.network(
        mutualTrust,
        {'person_id': peer},
        [oneWay, derived],
      );
      expect(
        personIds(result['personIds']),
        unorderedEquals(app! as List<Object?>),
      );
    },
  );
});
