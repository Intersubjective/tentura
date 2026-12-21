@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_field_anchors_fixture.dart';
import 'mcp_field_tags_fixture.dart';
import 'mcp_pg_fixture.dart' show expectMcpUnauthenticated;

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_anchors', actor, (owner) {
  const storage = [
    'constellation_anchor',
    'constellation_anchor_cursor',
    'constellation_layout_snapshot',
  ];
  JsonObject placement(String person) => {
    'positions': {
      person: {'xUnits': 8.5, 'yUnits': -3.25},
    },
  };

  Future<void> verify(List<JsonObject> expected) async {
    for (final rows in [
      jsonRows((await owner().read(anchors))['anchors']),
      await owner().appAnchors(),
    ]) {
      expect([
        for (final row in rows)
          {
            for (final key in ['targetId', 'xUnits', 'yUnits']) key: row[key],
          },
      ], expected);
    }
  }

  test(
    'apply and reset agree with app anchors and replay does not advance the revision',
    () async {
      final me = owner();
      final person = await me.people.createPhantom(me.id, 'Clara');
      final input = placement(person);
      final result = await me.apply(anchorsApply, 'place', input);
      await verify([
        {'targetId': person, 'xUnits': 8.5, 'yUnits': -3.25},
      ]);
      await me.expectReplay(anchorsApply, 'place', input, result, storage);
      await me.apply(anchorsReset, 'reset', {});
      await verify([]);
    },
  );

  test(
    'a manual placement after preview wins and the conflict identifies the moved person',
    () async {
      final me = owner();
      final person = await me.people.createPhantom(me.id, 'Naomi');
      final preview = await me.read(anchorsApply, placement(person));
      expect(preview['preview_token'], isA<String>());
      expect(await me.appAnchors(), isEmpty);
      await me.appPlace(person, 14, -9);
      final before = await me.snapshot(storage);
      final error = await me.denied(anchorsApply, 'stale', {
        'preview_token': preview['preview_token'],
      });
      expect(error['code'], 'conflict');
      expect(error['changedNodes'], contains(person));
      expect(await me.snapshot(storage), before);
      await verify([
        {'targetId': person, 'xUnits': 14, 'yUnits': -9},
      ]);
    },
  );

  test(
    'revocation after preview prevents placement even with the original token',
    () async {
      final me = owner();
      final person = await me.people.createPhantom(me.id, 'Clara');
      final preview = await me.read(anchorsApply, placement(person));
      expect(preview['preview_token'], allOf(isA<String>(), isNotEmpty));
      await me.mcp.expectMutationSuccess(
        me.jwt,
        revokeGrant(me.grant),
        'agentGrantRevoke',
      );
      final before = await me.snapshot(storage);
      expectMcpUnauthenticated(
        await me.call(anchorsApply, {
          'operation_id': 'revoked',
          'preview_token': preview['preview_token'],
        }),
      );
      expect(await me.snapshot(storage), before);
      expect(await me.appAnchors(), isEmpty);
    },
  );

  test(
    'legacy pin and unpin previews still commit positions readable as anchors',
    () async {
      final me = owner();
      final person = await me.people.createPhantom(me.id, 'Clara');
      final targets = {
        'ids': [person],
      };
      final arrange = await me.read('tentura_field_arrange', {
        'groups': [
          {
            'personIds': [person],
          },
        ],
      });
      expect(arrange['summary'], isA<JsonObject>());
      expect(arrange['preview_token'], isA<String>());
      for (final pin in [true, false]) {
        final tool = pin ? 'tentura_field_pin' : 'tentura_field_unpin';
        final preview = await me.read(tool, {
          ...targets,
          if (pin) ...placement(person),
        });
        expect(preview['preview_token'], isA<String>());
        final applied = await me.apply(tool, pin ? 'pin' : 'unpin', {
          'preview_token': preview['preview_token'],
        });
        expect(applied['snapshot_id'], isA<String>());
        expect(applied['revision'], (await me.read(fieldGet))['revision']);
        await verify([
          if (pin) {'targetId': person, 'xUnits': 8.5, 'yUnits': -3.25},
        ]);
      }
    },
  );

  test(
    'missing and foreign people are unavailable without an operation or placement',
    () async {
      final me = owner();
      final other = await me.people.createUser('Other');
      final foreign = await me.people.createPhantom(other, 'Other helper');
      const watched = [...storage, 'agent_operation', 'agent_operation_effect'];
      final before = await me.snapshot(watched);
      for (final person in [foreign, 'PH000000000000']) {
        final error = await me.denied(
          anchorsApply,
          'place-$person',
          placement(person),
        );
        expect(error['code'], 'person_unavailable');
        expect(await me.snapshot(watched), before);
      }
    },
  );
});
