@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_field_anchors_fixture.dart';
import 'mcp_field_tags_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart' show refusal;
import 'mcp_parity_fixture.dart';
import 'mcp_people_read_pg_fixture.dart' show callPeopleReadTool;
import 'mcp_pg_fixture.dart' show expectMcpScopeDenial;
import 'mcp_transport_fixture.dart' show expectUnknownTool;

const _entry = 'packages/server/test/agent/parity/n03_pg_test.dart';

// The shared snapshot is refreshed as tools are added. Keep the pre-extension
// contracts independent so a refresh cannot hide a removed argument or result.
void _preserved(Object? old, Object? current, String path) {
  if (old is InventoryJson) {
    expect(current, isA<InventoryJson>(), reason: path);
    final now = current! as InventoryJson;
    for (final entry in old.entries) {
      expect(now, contains(entry.key), reason: path);
      _preserved(entry.value, now[entry.key], '$path.${entry.key}');
    }
  } else {
    expect(current, old, reason: path);
  }
}

Future<void> main() => coverageTests();

Future<void> coverageTests({Map<String, Set<String>>? registered}) async {
  final contract = LifecycleActors();
  final citations = <String, Set<String>>{};
  if (registered != null) {
    registered['packages/server/test/agent/mcp/mcp_field_tags_coverage_pg_test.dart'] =
        contract.successful;
    tearDownAll(() {
      for (final citation in citations.entries) {
        final called = citation.key == _entry
            ? registered.values.expand((tools) => tools).toSet()
            : registered[citation.key];
        expect(
          called,
          containsAll(citation.value),
          reason: 'Missing successful HTTP calls in ${citation.key}',
        );
      }
    });
  }
  test(
    'every Field and tag action names runnable production evidence or a reviewed exclusion in both inventories',
    () async {
      expectAccepted(await runChecker([]), 'live production inventory');
      final rows = inventoryRows(
        readInventory(),
      ).where((row) => row['owner'] == 'N03');
      expect(rows.map((row) => row['id']), containsAll(fieldActions.keys));
      final lines = coverageArtifact('md').split('\n');
      for (final row in rows) {
        final id = row['id']! as String;
        final status = row['status'];
        expect(status, isIn(['full', 'excluded']), reason: id);
        expect(
          lines.where((line) => line.startsWith('- `$id` $status:')),
          hasLength(1),
          reason: id,
        );
        if (status == 'excluded') {
          expect(
            row['exclusion'],
            isIn([
              'credentials',
              'sessions',
              'account deletion',
              'grant management',
              'complaints',
              'internal/dev',
              'dormant feature',
              'device-only',
            ]),
            reason: id,
          );
          expect(
            (row['exclusionReason'] as String?)?.trim(),
            allOf(isNotNull, isNotEmpty),
            reason: id,
          );
          continue;
        }
        final tools = names(row, 'tools');
        expect(tools, isNotEmpty, reason: id);
        if (fieldActions[id] case final String action) {
          expect(tools, contains(action), reason: id);
        }
        final path = row['testPath']! as String;
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: id);
        if (registered != null) {
          expect(path, isIn([_entry, ...registered.keys]), reason: id);
        }
        (citations[path] ??= <String>{}).addAll(tools);
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  await fieldTests('field_contract', contract, (owner) {
    test(
      'a read-only grant can discover Field and tag reads but cannot mutate either',
      () async {
        final me = owner();
        await me.mcp.oauth.query('DELETE FROM public.oauth_authorize_tx');
        final token = await me.people.token(me.id);
        final names = listedMcpTools(
          await listMcpTools(me.mcp.probe, token),
        ).map((tool) => tool['name']);
        expect(
          names,
          containsAll([
            fieldGet,
            fieldItems,
            fieldRequests,
            fieldSearch,
            fieldHidden,
            anchors,
            magnets,
            snapshots,
            tagsList,
            tagsOf,
            memberships,
            autoTags,
            autoMembers,
            suggestionState,
          ]),
        );
        for (final tool in [
          anchorsApply,
          anchorsReset,
          fieldHide,
          fieldUnhide,
          magnetUpsert,
          magnetRemove,
          snapshotSave,
          fieldRestore,
          favouriteRestore,
          acknowledgeNew,
          tagCreate,
          tagUpdate,
          tagDelete,
          tagRestore,
          tagMembersApply,
          autoPref,
          suggestionRecord,
        ]) {
          expect(names, isNot(contains(tool)));
        }
        final before = await me.snapshot([
          'constellation_layout_snapshot',
          'person_tag',
        ]);
        expectMcpScopeDenial(
          await callPeopleReadTool(me.mcp, token, snapshotSave, {
            'operation_id': 'save',
            'kind': 1,
            'reason': 0,
          }),
          'field.write',
        );
        expectMcpScopeDenial(
          await callPeopleReadTool(me.mcp, token, tagCreate, {
            'operation_id': 'create',
            'name': 'Crew',
          }),
          'people.write',
        );
        expect(
          await me.snapshot(['constellation_layout_snapshot', 'person_tag']),
          before,
        );
      },
    );
    test(
      'legacy Field and tag payloads still succeed with their original results alongside the new actions',
      () async {
        final me = owner();
        final tools = listedMcpTools(
          await listMcpTools(me.mcp.probe, me.token),
        );
        final legacy =
            jsonDecode(
                  File(
                    'test/agent/mcp/field_tags_legacy_contract.json',
                  ).readAsStringSync(),
                )
                as InventoryJson;
        final snapshot =
            jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as InventoryJson;
        expect(legacy, hasLength(8));
        const evidence = 'tentura_person_tag_evidence';
        final retired = legacy.remove(evidence)! as InventoryJson;
        expect(snapshot['tools'], isNot(contains(evidence)));
        expect(tools.map((t) => t['name']), isNot(contains(evidence)));
        expectUnknownTool(
          await me.call(evidence, jsonRows(retired['legacyCalls']).single),
        );
        _preserved(legacy, snapshot['tools'], 'tools');
        final listed = tools.map((t) => t['name']).toSet();
        expect(listed, containsAll(legacy.keys));
        await _replayLegacyCalls(
          me,
          legacy,
          snapshot['tools']! as InventoryJson,
        );
        expect(contract.successful, containsAll(legacy.keys));
        expectAccepted(
          await runChecker(['--check-schema-snapshot']),
          'legacy schemas',
        );
        final full = inventoryRows(
          readInventory(),
        ).where((row) => row['owner'] == 'N03' && row['status'] != 'excluded');
        expect(
          listed,
          containsAll({
            for (final row in full) ...names(row, 'tools'),
            for (final row in full)
              if (fieldActions[row['id']] case final String name) name,
          }),
        );
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  });
}

// Seed the literal person and phantom IDs from the recorded calls.
Future<void> _replayLegacyCalls(
  KnowledgeViewer me,
  InventoryJson frozen,
  InventoryJson canonical,
) async {
  await me.mcp.oauth.query(
    'INSERT INTO public."user" (id, display_name, public_key) '
    'VALUES (@id, @id, @key)',
    {
      'id': legacyCallPerson,
      'key': base64Encode(utf8.encode(legacyCallPerson.padRight(32, '0'))),
    },
  );
  await me.people.voteFor(me.id, legacyCallPerson);
  await me.people.voteFor(legacyCallPerson, me.id);
  await me.people.ownerWrite(
    me.id,
    'INSERT INTO public.phantom (id, owner_id, display_name) '
    "VALUES (@id, @owner, 'Legacy contact')",
    {'id': legacyCallPhantom, 'owner': me.id},
  );
  Future<JsonObject> replay(String name, {String? snapshotId}) async {
    final tool = canonical[name]! as InventoryJson;
    final args = jsonRows(tool['legacyCalls']).single;
    // The recorded snapshot placeholder is deliberately not a valid entity
    // ID. Check that exact call, then replay its shape with a real snapshot.
    if (snapshotId != null) {
      expect(refusal(await me.call(name, args))['code'], 'snapshot_not_found');
    }
    final output = await me.read(name, {...args, 'snapshot_id': ?snapshotId});
    final original = frozen[name]! as InventoryJson;
    final schema = original['outputSchema']! as InventoryJson;
    if (schema.containsKey('required')) {
      expect(output.keys, containsAll(names(schema, 'required')), reason: name);
    }
    return output;
  }

  final field = await replay(fieldGet);
  expect(
    ids(field['nodes']),
    unorderedEquals([legacyCallPerson, legacyCallPhantom]),
  );
  expect(field['revision'], isA<String>());
  expect(field['nextCursor'], isNull);
  final arrange = await replay('tentura_field_arrange');
  expect(arrange['preview_token'], isA<String>());
  expect(arrange['summary'], isA<JsonObject>());
  expect(arrange['positions'], contains(legacyCallPhantom));
  late String beforeUnpin;
  for (final tool in ['tentura_field_pin', 'tentura_field_unpin']) {
    final preview = await replay(tool);
    expect(preview['preview_token'], isA<String>());
    if (tool == 'tentura_field_pin') {
      final positions = preview['positions']! as JsonObject;
      expect(
        positions[legacyCallPerson],
        allOf(
          containsPair('xUnits', isA<num>()),
          containsPair('yUnits', isA<num>()),
        ),
      );
    }
    final result = await me.apply(tool, 'commit-$tool', {
      'preview_token': preview['preview_token'],
    });
    expect(result['snapshot_id'], isA<String>());
    if (tool == 'tentura_field_unpin') {
      beforeUnpin = result['snapshot_id']! as String;
    }
    expect(result['revision'], (await me.read(fieldGet))['revision']);
  }
  final restored = await replay(fieldRestore, snapshotId: beforeUnpin);
  expect(restored['snapshot_id'], beforeUnpin);
  expect(ids(await me.appAnchors(), 'targetId'), [legacyCallPerson]);
  final applied = await replay('tentura_tags_apply');
  expect(applied['tag_ids'], [isA<String>()]);
  final tags = jsonRows((await replay(tagsList))['tags']);
  expect(ids(tags), applied['tag_ids']);
  expect(tags.single['name'], readText('legacy'));
}
