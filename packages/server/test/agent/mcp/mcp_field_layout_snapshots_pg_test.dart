@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_field_anchors_fixture.dart';
import 'mcp_field_tags_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => fieldTests('field_layouts', actor, (owner) {
  for (final (kind, tool, label) in [
    (1, fieldRestore, 'history'),
    (0, favouriteRestore, 'favourite'),
  ]) {
    test(
      'restoring $label moves surviving people, reports departures and keeps later app edits',
      () async {
        final me = owner();
        final person = await me.people.createPhantom(me.id, 'Clara');
        final departed = await me.people.createPhantom(me.id, 'Naomi');
        await me.appPlace(person, 12, -4);
        await me.appPlace(departed, 5, 6);
        final saved = await me.apply(snapshotSave, 'save', {
          'kind': kind,
          'reason': 0,
        });
        final id = saved['snapshot_id'];
        expect(id, allOf(isA<String>(), isNotEmpty));
        final entry = allOf(containsPair('id', id), containsPair('kind', kind));
        expect(
          jsonRows((await me.read(snapshots))['snapshots']),
          contains(entry),
        );
        final app = await me.appRows(
          'constellationLayoutSnapshots',
          '{ id kind anchors { targetId } }',
        );
        expect(app, contains(entry));
        expect(
          ids(app.single['anchors'], 'targetId'),
          unorderedEquals([person, departed]),
        );

        await me.appPlace(person, -20, 7);
        final tag = appResult<JsonObject>(
          await me.mutate(
            'personTagCreate',
            'name: "Crew", clientOpId: "new-tag"',
            '{ id }',
          ),
        );
        await me.mutate(
          'personTagMembersApply',
          'ops: [{tagId: "${tag['id']}", personId: "$person", op: "add", source: 0}], clientOpId: "join"',
        );
        await me.mutate(
          'personNoteUpsert',
          'subjectPhantomId: "$person", body: "Later note"',
        );
        final later = appResult<String>(
          await me.mutate('phantomCreate', 'name: "Later helper"'),
        );
        expect(await me.mutate('phantomDelete', 'id: "$departed"'), isTrue);
        expect(
          await me.appAnchors(),
          contains(
            allOf(
              containsPair('targetId', person),
              containsPair('xUnits', -20),
            ),
          ),
        );

        final result = await me.apply(tool, 'restore', {'snapshot_id': id});
        expect(result['snapshot_id'], id);
        expect(jsonRows(result['skipped']), [
          allOf(
            containsPair('targetId', departed),
            containsPair('reason', 'not_on_field'),
          ),
        ]);
        expect(await me.appAnchors(), [
          {'targetId': person, 'xUnits': 12, 'yUnits': -4},
        ]);
        expect(
          ids((await me.field())['phantoms']),
          unorderedEquals([person, later]),
        );
        expect(
          await me.appMemberships(),
          contains(
            allOf(
              containsPair('tagId', tag['id']),
              containsPair('personIds', [person]),
            ),
          ),
        );
        expect(
          await me.graph(
            'personNote',
            'personNote(subjectPhantomId: "$person") { body }',
          ),
          [
            {'body': 'Later note'},
          ],
        );
      },
    );

    test(
      'missing and foreign $label snapshots give the same refusal and leave both layouts intact',
      () async {
        final me = owner();
        final other = await actor(me.mcp, 'Other', allScopes: true);
        final person = await me.people.createPhantom(me.id, 'Clara');
        await me.appPlace(person, 2, 3);
        final foreign = appResult<JsonObject>(
          await other.mutate(
            'constellationLayoutSnapshotSave',
            'kind: $kind, reason: 0, clientOpId: "save"',
            '{ id }',
          ),
        );
        expect(
          ids((await other.read(snapshots))['snapshots']),
          contains(foreign['id']),
        );
        expect(
          ids((await me.read(snapshots))['snapshots']),
          isNot(contains(foreign['id'])),
        );
        const storage = [
          'agent_operation',
          'agent_operation_effect',
          'constellation_layout_snapshot',
          'constellation_anchor',
          'constellation_anchor_cursor',
          'constellation_tag_magnet',
        ];
        final before = await me.snapshot(storage);
        for (final id in [foreign['id'], 'LS000000000000']) {
          final error = await me.denied(tool, 'restore-$id', {
            'snapshot_id': id,
          });
          expect(error['code'], 'snapshot_not_found');
          expect(await me.snapshot(storage), before);
        }
      },
    );
  }
});
