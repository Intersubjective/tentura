@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

// Live evidence for parity entrypoints, populated only after a successful
// HTTP tools/call and validation of the returned content.
final successful = <String>{};

Future<void> main() => McpPgFixture.register('tags_list', (fixture) {
  group('Tag list membership', () {
    test(
      'lists only my tags with safe names and complete memberships',
      () async {
        final harness = fixture();
        final data = PeopleReadPgFixture(harness);
        final owner = await data.createUser('Garden owner');
        final peer = await data.createUser('Garden neighbour');
        final phantom = await data.createPhantom(owner, 'Anna K.');
        final first = await data.createTag(owner, 'Neighbours');
        final second = await data.createTag(owner, 'Gardeners', order: 1);
        await data.createTag(peer, 'Private to my neighbour');
        await data.voteFor(owner, peer);
        await data.tagPhantom(owner, first, phantom);
        await data.tagUser(owner, first, peer);
        await data.tagUser(owner, second, peer);

        final token = await data.token(owner);
        final result = readToolOutput(
          await callPeopleReadTool(harness, token, tagsListTool),
        );
        expect(
          jsonRows(result['tags']),
          unorderedEquals([
            _tag(first, 'Neighbours', [phantom, peer]),
            _tag(second, 'Gardeners', [peer]),
          ]),
        );
        successful.add(tagsListTool);
      },
    );
  });
});

Matcher _tag(String id, String name, List<String> members) => allOf(
  containsPair('id', id),
  containsPair('name', readText(name)),
  containsPair('memberIds', unorderedEquals(members)),
  containsPair('memberCount', members.length),
);
