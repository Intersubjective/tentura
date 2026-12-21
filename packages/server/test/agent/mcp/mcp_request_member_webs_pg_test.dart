@Tags(['pg', 'mr', 'repo-files'])
library;

import 'package:test/test.dart';

import '../../data/repository/beacon_hierarchy_pg_helpers.dart';
import 'mcp_network_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => networkTests('request_member_webs', actor, (viewer) {
  for (final involvement in [true, false]) {
    test(
      'member rows match beaconMemberWebs for ${involvement ? 'the author' : 'a parent-only content reader'}',
      () async {
        final author = viewer();
        final reader = involvement
            ? author
            : await actor(author.mcp, 'Parent author');
        final parent = await author.people.createRequest(reader.id, 'Parent');
        final request = generateId('B');
        await insertPublishedChildBeacon(
          writer: author.mcp.oauth.writer,
          childId: request,
          parentId: parent,
          ownerId: author.id,
          title: 'Child',
        );
        final helper = await reader.mutual('Inside');
        final recipient = await reader.mutual('Forwarded');
        await author.admit(request, helper);
        await author.forward(request, recipient);
        final app = jsonRows(
          await reader.graph(
            'beaconMemberWebs',
            'beaconMemberWebs(id: "$request") { personId state }',
          ),
        );
        final expected = [
          for (final row in app) (row['personId'], row['state']),
        ];
        expect(expected, contains((helper, 'INSIDE')));
        expect(
          expected,
          involvement
              ? contains((recipient, 'FORWARDED'))
              : isNot(contains((recipient, 'FORWARDED'))),
        );
        final result = await reader.network(
          memberWebs,
          {'request_id': request},
          [if (!involvement) recipient],
        );
        expect([
          for (final row in jsonRows(result['members']))
            (row['personId'], row['state']),
        ], unorderedEquals(expected));
      },
    );
  }
  test(
    'private and absent Requests give the same request_unavailable refusal',
    () async {
      final me = viewer();
      final other = await me.people.createUser('Other');
      final request = await me.people.createRequest(other, 'Hidden');
      Future<String> denied(String id) async {
        final response = await me.networkCall(memberWebs, {'request_id': id});
        expect(refusal(response)['code'], 'request_unavailable');
        expect(response.body, isNot(contains(id)));
        return response.body;
      }

      expect(await denied(request), await denied(generateId('B')));
    },
  );
});
