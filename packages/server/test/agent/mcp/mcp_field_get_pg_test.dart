@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;

import '../../support/constellation_anchor_batch_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

// Live evidence for parity entrypoints, populated only after a successful
// HTTP tools/call and validation of the returned content.
final successful = <String>{};

Future<void> main() => McpPgFixture.register('field_get', (fixture) {
  group('Field snapshot', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String owner;
    late String token;

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      owner = await data.createUser('Garden owner');
      token = await data.token(owner);
    });

    Future<http.Response> call([JsonObject args = const {}]) =>
        callPeopleReadTool(harness, token, fieldGetTool, args);

    Future<int> revision() async {
      final rows = await harness.oauth.query(
        'SELECT revision FROM public.constellation_anchor_cursor '
        'WHERE viewer_id = @owner',
        {'owner': owner},
      );
      return rows.isEmpty ? 0 : rows.single.single! as int;
    }

    Future<({List<String> anchors, List<String> cursor})>
    anchorStorage() async {
      final anchors = await harness.oauth.query(
        'SELECT to_jsonb(a)::text FROM public.constellation_anchor a '
        'WHERE viewer_id = @owner ORDER BY id',
        {'owner': owner},
      );
      final cursor = await harness.oauth.query(
        'SELECT to_jsonb(c)::text FROM public.constellation_anchor_cursor c '
        'WHERE viewer_id = @owner',
        {'owner': owner},
      );
      return (
        anchors: [for (final row in anchors) row.single! as String],
        cursor: [for (final row in cursor) row.single! as String],
      );
    }

    test(
      'returns only the documented fields and enveloped node labels',
      () async {
        const peerName = 'Map neighbour';
        const phantomName = 'Anna K.';
        const title = 'Plant new trees';
        final peer = await data.createUser(peerName);
        await data.voteFor(owner, peer);
        final phantom = await data.createPhantom(owner, phantomName);
        final request = await data.createRequest(owner, title);
        await _pin(owner, ConstellationAnchorPhantomTarget(phantom));

        final page = readToolOutput(await call());
        expect(page.keys, unorderedEquals(['nodes', 'revision', 'nextCursor']));
        expect(page['nextCursor'], isNull);
        final nodes = jsonRows(page['nodes']);
        expect(nodes, hasLength(3));
        expect(
          {for (final node in nodes) node['id']: node['kind']},
          {peer: 'user', phantom: 'phantom', request: 'request'},
        );
        final labels = {peer: peerName, phantom: phantomName, request: title};
        for (final node in nodes) {
          expect(
            node.keys,
            unorderedEquals([
              'id',
              'kind',
              'label',
              'tagIds',
              'xUnits',
              'yUnits',
              'pinned',
            ]),
          );
          expect(node['label'], readText(labels[node['id']]!));
        }
        successful.add(fieldGetTool);
      },
    );

    test('shows only the Field owner’s tags on each person', () async {
      final peer = await data.createUser('Map neighbour');
      await data.voteFor(owner, peer);
      final phantom = await data.createPhantom(owner, 'Anna K.');
      final untagged = await data.createPhantom(owner, 'Boris');
      final request = await data.createRequest(owner, 'Plant new trees');
      final other = await data.createUser('Another gardener');
      final firstTag = await data.createTag(owner, 'Neighbours');
      final secondTag = await data.createTag(owner, 'Gardeners', order: 1);
      final foreignTag = await data.createTag(other, 'Volunteers');
      await data.tagUser(owner, firstTag, peer);
      await data.tagUser(owner, secondTag, peer);
      await data.tagPhantom(owner, secondTag, phantom);
      await data.tagUser(other, foreignTag, peer);

      final nodes = _nodesById(readToolOutput(await call()));
      expect(
        nodes[peer],
        containsPair('tagIds', unorderedEquals([firstTag, secondTag])),
      );
      expect(nodes[phantom], containsPair('tagIds', [secondTag]));
      expect(nodes[untagged], containsPair('tagIds', const <String>[]));
      expect(nodes[request], containsPair('tagIds', const <String>[]));
    });

    test(
      'reports live pins, coordinates, and the owner’s anchor revision',
      () async {
        final peer = await data.createUser('Map neighbour');
        await data.voteFor(owner, peer);
        final phantom = await data.createPhantom(owner, 'Anna K.');
        final unanchored = await data.createPhantom(owner, 'Boris');
        final request = await data.createRequest(owner, 'Plant new trees');
        await _pin(owner, ConstellationAnchorTarget.person(peer));
        // Retain the tombstone while keeping the person visible in the Field.
        // Clearing the live FK invokes the same trigger as account deletion.
        await data.ownerWrite(
          owner,
          'UPDATE public.constellation_anchor SET person_id = NULL '
          'WHERE viewer_id = @owner AND person_id = @peer',
          {'owner': owner, 'peer': peer},
        );
        final tombstone = await harness.oauth.query(
          'SELECT tombstone_at FROM public.constellation_anchor '
          'WHERE viewer_id = @owner AND target_id = @peer',
          {'owner': owner, 'peer': peer},
        );
        expect(tombstone.single.single, isNotNull);
        await _pin(owner, ConstellationAnchorPhantomTarget(phantom));
        await _pin(owner, ConstellationAnchorTarget.beacon(request));
        final storedRevision = await revision();
        expect(storedRevision, greaterThan(0));

        final page = readToolOutput(await call());
        expect(page['revision'], _matchesRevision(storedRevision));
        final nodes = _nodesById(page);
        expect(nodes[phantom], _placement(pinned: true, x: 12.5, y: -3));
        expect(nodes[request], _placement(pinned: true, x: 12.5, y: -3));
        expect(nodes[peer], _placement(pinned: false));
        expect(nodes[unanchored], _placement(pinned: false));
      },
    );

    test('ignores another viewer’s pin on the same person', () async {
      final peer = await data.createUser('Shared neighbour');
      final other = await data.createUser('Another gardener');
      await data.voteFor(owner, peer);
      await data.voteFor(other, peer);
      final phantom = await data.createPhantom(owner, 'Anna K.');
      await _pin(owner, ConstellationAnchorPhantomTarget(phantom));
      final before = await revision();
      await _pin(other, ConstellationAnchorTarget.person(peer));

      final page = readToolOutput(await call());
      expect(_nodesById(page)[peer], _placement(pinned: false));
      expect(page['revision'], _matchesRevision(before));
      expect(await revision(), before);
    });

    test('pages through unique ascending IDs and replays a cursor', () async {
      final ids = [
        for (final name in ['Anna', 'Boris', 'Clara', 'Daria', 'Eve'])
          await data.createPhantom(owner, name),
      ]..sort();

      Future<JsonObject> page([String? cursor]) async =>
          readToolOutput(await call({'limit': 2, 'cursor': ?cursor}));

      final first = await page();
      final cursor = _nextCursor(first);
      final second = await page(cursor);
      final third = await page(_nextCursor(second));
      final pages = [first, second, third].map((p) => jsonRows(p['nodes']));
      expect(pages.map((rows) => rows.length), [2, 2, 1]);
      expect(pages.expand((rows) => rows.map((row) => row['id'])), ids);
      expect(third, containsPair('nextCursor', null));
      expect(await page(cursor), second);
      for (final result in [first, second, third]) {
        expect(result['revision'], _matchesRevision(0));
      }
    });

    test(
      'accepts a limit of 100 and rejects limits outside 1 through 100',
      () async {
        final phantom = await data.createPhantom(owner, 'Anna K.');
        final tooSmall = await call({'limit': 0});
        final tooLarge = await call({'limit': 101});
        final accepted = await call({'limit': 100});
        _expectInvalidParams(tooSmall);
        _expectInvalidParams(tooLarge);
        expect(jsonRows(readToolOutput(accepted)['nodes']), [
          containsPair('id', phantom),
        ]);
      },
    );

    test(
      'rejects altered cursors and cursors from another grant for the same owner',
      () async {
        for (final name in ['Anna', 'Boris']) {
          await data.createPhantom(owner, name);
        }
        // The OAuth fixture reuses a fixed authorization state between grants.
        await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
        final otherToken = await data.token(owner);
        final grants = await harness.oauth.query(
          'SELECT id FROM public.agent_grant WHERE user_id = @owner',
          {'owner': owner},
        );
        expect(grants, hasLength(2));

        final cursor = _nextCursor(readToolOutput(await call({'limit': 1})));
        final tampered =
            '${cursor[0] == 'A' ? 'B' : 'A'}${cursor.substring(1)}';
        final altered = await call({'limit': 1, 'cursor': tampered});
        final wrongGrant = await callPeopleReadTool(
          harness,
          otherToken,
          fieldGetTool,
          {'limit': 1, 'cursor': cursor},
        );
        _expectInvalidParams(altered);
        _expectInvalidParams(wrongGrant);
        expect(
          jsonRows(
            readToolOutput(
              await callPeopleReadTool(harness, otherToken, fieldGetTool, {
                'limit': 1,
              }),
            )['nodes'],
          ),
          hasLength(1),
        );
      },
    );

    test(
      'leaves anchor rows and the cursor unchanged on repeated reads',
      () async {
        final phantom = await data.createPhantom(owner, 'Anna K.');
        final request = await data.createRequest(owner, 'Plant new trees');
        await _pin(owner, ConstellationAnchorPhantomTarget(phantom));
        await _pin(owner, ConstellationAnchorTarget.beacon(request));
        final before = await anchorStorage();
        expect(before.anchors, hasLength(2));
        expect(before.cursor, hasLength(1));

        for (var read = 0; read < 2; read++) {
          final page = readToolOutput(await call());
          expect(_nodesById(page).keys, unorderedEquals([phantom, request]));
          final after = await anchorStorage();
          expect(after.anchors, orderedEquals(before.anchors));
          expect(after.cursor, orderedEquals(before.cursor));
        }
      },
    );
  });
});

Future<void> _pin(String viewer, ConstellationAnchorTarget target) async {
  await constellationAnchorRepositoryFor(getIt<TenturaDb>()).applyAnchorUpsert(
    viewerId: viewer,
    context: kConstellationContext,
    target: target,
    position: const ConstellationAnchorPosition(
      xUnits: 12.5,
      yUnits: -3,
      coordinateSpaceVersion: 1,
    ),
  );
}

Map<Object?, JsonObject> _nodesById(JsonObject page) => {
  for (final node in jsonRows(page['nodes'])) node['id']: node,
};

// The contract specifies the cursor value without choosing a JSON encoding.
Matcher _matchesRevision(int revision) => anyOf(revision, revision.toString());

Matcher _placement({required bool pinned, double? x, double? y}) => allOf(
  containsPair('pinned', pinned),
  containsPair('xUnits', x),
  containsPair('yUnits', y),
);

String _nextCursor(JsonObject page) {
  final cursor = page['nextCursor'];
  expect(cursor, isA<String>().having((value) => value, 'value', isNotEmpty));
  return cursor! as String;
}

void _expectInvalidParams(http.Response response) {
  expectMcpError(response, -32602);
  final rpc = jsonDecode(response.body) as JsonObject;
  expect(rpc['error'], containsPair('message', 'Invalid params'));
}
