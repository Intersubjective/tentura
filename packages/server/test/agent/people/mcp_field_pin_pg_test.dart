@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_field_arrange.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/domain/use_case/field_arrange_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/constellation_anchor_batch_fixture.dart';
import '../../support/field_arrange_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';

const _pin = 'tentura_field_pin';
const _unpin = 'tentura_field_unpin';
const _arrange = 'tentura_field_arrange';
const _old = (x: -21.0, y: 17.0);
const _new = (x: 8.5, y: -3.25);

JsonObject _pinAt(FieldPositions points) => {
  'ids': points.keys.toList(),
  'positions': {
    for (final MapEntry(key: id, value: p) in points.entries)
      id: {'xUnits': p.x, 'yUnits': p.y},
  },
};

FieldPositions _positions(JsonObject plan) => {
  for (final entry in (plan['positions']! as JsonObject).entries)
    entry.key: _point(entry.value! as JsonObject),
};

ConstellationPoint _point(JsonObject point) => (
  x: (point['xUnits']! as num).toDouble(),
  y: (point['yUnits']! as num).toDouble(),
);

void _expectNode(JsonObject page, String id, ConstellationPoint? position) {
  final node = jsonRows(page['nodes']).singleWhere((node) => node['id'] == id);
  expect(node, containsPair('pinned', position != null), reason: id);
  expect(node, containsPair('xUnits', position?.x), reason: id);
  expect(node, containsPair('yUnits', position?.y), reason: id);
}

// Seed non-person targets independently of the MCP tools under test.
Future<void> _seedPin(String owner, ConstellationAnchorTarget target) async {
  await constellationAnchorRepositoryFor(getIt<TenturaDb>()).applyAnchorUpsert(
    viewerId: owner,
    context: kConstellationContext,
    target: target,
    position: const ConstellationAnchorPosition(
      xUnits: 12,
      yUnits: -4,
      coordinateSpaceVersion: 1,
    ),
  );
}

Future<void> main() => McpPgFixture.register('field_pin', (fixture) {
  group('Field pin tools', () {
    for (final tool in [_pin, _unpin]) {
      test('$tool is registered with only the field.write scope', () {
        final writes = mcpFieldWrites(
          getIt<FieldArrangeCase>(),
          AgentOperationRepository(getIt<TenturaDb>()),
        );
        expect(writes[_arrange]?.requiredScopes, ['field.write']);
        expect(writes[tool]?.requiredScopes, ['field.write'], reason: tool);
      });

      test(
        'field.write alone lists $tool as a private reversible write',
        () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: ['field.write'])).access;
          final tools = listedMcpTools(
            await listMcpTools(harness.probe, token),
          );
          final entries = tools.where((entry) => entry['name'] == tool);
          expect(
            entries,
            hasLength(1),
            reason: 'Missing $tool for field.write',
          );
          final entry = entries.single;
          expect(
            entry['securitySchemes'],
            contains(
              allOf(
                containsPair('type', 'oauth2'),
                containsPair('scopes', ['field.write']),
              ),
            ),
          );
          for (final schema in ['inputSchema', 'outputSchema']) {
            expect(
              entry[schema],
              containsPair('type', 'object'),
              reason: schema,
            );
          }
          expect(
            entry['annotations'],
            allOf(
              containsPair('readOnlyHint', false),
              containsPair('openWorldHint', false),
              containsPair('destructiveHint', false),
            ),
          );
        },
      );
    }
  });

  group('Field pin tool previews and writes', () {
    final field = FieldArrangeFixture();
    late McpPgFixture harness;
    late String token;
    var operation = 0;

    setUp(() async {
      harness = fixture();
      await field.reset(harness);
      token = await field.people.token(
        field.owner,
        scopes: ['tentura.read', 'field.write'],
      );
    });

    Future<JsonObject> call(
      String tool,
      JsonObject args, {
      bool refused = false,
    }) async {
      final response = await callPeopleReadTool(harness, token, tool, args);
      final result = requireResult(response);
      expect(
        result['isError'],
        refused ? isTrue : isNot(true),
        reason: response.body,
      );
      if (refused) return toolErrorDetails(result);
      final content = result['structuredContent'];
      expect(content, isA<JsonObject>(), reason: response.body);
      return content! as JsonObject;
    }

    Future<FieldPositions> anchors() async => {
      for (final row in await harness.oauth.query(
        'SELECT target_id, x_units, y_units FROM public.constellation_anchor '
        'WHERE viewer_id = @owner AND tombstone_at IS NULL',
        {'owner': field.owner},
      ))
        row[0]! as String: (x: row[1]! as double, y: row[2]! as double),
    };

    Future<JsonObject> preview(String tool, JsonObject args) async {
      final before = await field.storage();
      final plan = await call(tool, args);
      expect(await field.storage(), before, reason: '$tool preview wrote rows');
      expect(plan['preview_token'], allOf(isA<String>(), isNotEmpty));
      return plan;
    }

    JsonObject applyArgs(JsonObject plan) => {
      'operation_id': 'apply-${operation++}',
      'preview_token': plan['preview_token'],
    };

    Future<JsonObject> apply(String tool, JsonObject plan) async {
      final result = await call(tool, applyArgs(plan));
      expect(result['snapshot_id'], allOf(isA<String>(), isNotEmpty));
      expect(result['revision'], allOf(isA<String>(), isNotEmpty));
      return result;
    }

    Future<JsonObject> readAfter(JsonObject result) async {
      final page = await call(fieldGetTool, {});
      expect(page['revision'], result['revision']);
      return page;
    }

    Future<void> restore(JsonObject result) async {
      await call('tentura_field_restore', {
        'operation_id': 'restore-${operation++}',
        'snapshot_id': result['snapshot_id'],
      });
    }

    test('pin stores the previewed person and Request positions and reports '
        'the new Field revision', () async {
      final person = await field.peer();
      final request = await field.people.createRequest(
        field.owner,
        'Plant trees',
      );
      final expected = {person: _new, request: _old};
      final plan = await preview(_pin, _pinAt(expected));
      expect(_positions(plan), expected);
      final result = await apply(_pin, plan);
      expect(await anchors(), _positions(plan));
      final page = await readAfter(result);
      _expectNode(page, person, _new);
      _expectNode(page, request, _old);
    });

    test('unpin tombstones only the listed anchors on apply', () async {
      final person = await field.peer();
      final keep = await field.peer();
      final phantom = await field.people.createPhantom(field.owner, 'Anna');
      final request = await field.people.createRequest(
        field.owner,
        'Plant trees',
      );
      await field.pin({person: _old, keep: _new});
      await _seedPin(field.owner, ConstellationAnchorPhantomTarget(phantom));
      await _seedPin(field.owner, ConstellationAnchorTarget.beacon(request));
      final ids = [person, phantom, request];
      final plan = await preview(_unpin, {'ids': ids});
      final result = await apply(_unpin, plan);
      expect(await anchors(), {keep: _new});
      final removed = await harness.oauth.query(
        'SELECT target_id FROM public.constellation_anchor '
        'WHERE viewer_id = @owner AND tombstone_at IS NOT NULL',
        {'owner': field.owner},
      );
      expect(removed.map((row) => row.single), unorderedEquals(ids));
      final page = await readAfter(result);
      for (final id in ids) {
        _expectNode(page, id, null);
      }
      _expectNode(page, keep, _new);
    });

    test('omitted positions preserve a pin and place an unpinned phantom '
        'at its bounded preview point', () async {
      final person = await field.peer();
      final phantom = await field.people.createPhantom(field.owner, 'Anna');
      await field.pin({person: _old});
      final plan = await preview(_pin, {
        'ids': [person, phantom],
      });
      final point = _positions(plan)[phantom]!;
      expect(point.x.abs(), lessThanOrEqualTo(40));
      expect(point.y.abs(), lessThanOrEqualTo(40));
      final result = await apply(_pin, plan);
      expect(await anchors(), {person: _old, phantom: point});
      final page = await readAfter(result);
      _expectNode(page, person, _old);
      _expectNode(page, phantom, point);
    });

    test(
      'default arrangement preserves a pin while placing its neighbour',
      () async {
        final tag = await field.circle(2);
        final person = field.tags[tag]!.first;
        await field.magnet(tag, (x: 4, y: 2));
        await apply(_pin, await preview(_pin, _pinAt({person: _old})));
        expect(await anchors(), {person: _old});
        final plan = await preview(_arrange, {
          'groups': [
            {'tagId': tag},
          ],
        });
        final summary = plan['summary']! as JsonObject;
        expect(summary['pinIdsThatWouldMove'], isEmpty);
        expect(_positions(plan)[person], _old);
        await call(_arrange, applyArgs(plan));
        final stored = await anchors();
        expect(stored.keys, unorderedEquals(field.tags[tag]!));
        expect(stored[person], _old);
      },
    );

    test('unpinned_only arrangement moves a released person', () async {
      final tag = await field.circle(2);
      final person = field.tags[tag]!.first;
      await field.magnet(tag, (x: 4, y: 2));
      await field.pin({person: _old});
      final release = await preview(_unpin, {
        'ids': [person],
      });
      _expectNode(await readAfter(await apply(_unpin, release)), person, null);
      final plan = await preview(_arrange, {
        'scope': 'unpinned_only',
        'groups': [
          {'tagId': tag},
        ],
      });
      final proposed = _positions(plan)[person]!;
      expect(proposed, isNot(_old));
      await call(_arrange, applyArgs(plan));
      expect((await anchors())[person], proposed);
    });

    test(
      'restoring a pin snapshot removes new pins and reverts moved pins',
      () async {
        final moved = await field.peer();
        final added = await field.peer();
        await field.pin({moved: _old});
        final before = await anchors();
        final points = {moved: _new, added: _old};
        final result = await apply(_pin, await preview(_pin, _pinAt(points)));
        expect(await anchors(), points);
        await restore(result);
        expect(await anchors(), before);
        final page = await call(fieldGetTool, {});
        _expectNode(page, added, null);
        _expectNode(page, moved, _old);
      },
    );

    test('restoring an unpin snapshot reinstates the old position', () async {
      final person = await field.peer();
      await field.pin({person: _old});
      final plan = await preview(_unpin, {
        'ids': [person],
      });
      final result = await apply(_unpin, plan);
      expect(await anchors(), isEmpty);
      await restore(result);
      expect(await anchors(), {person: _old});
      _expectNode(await call(fieldGetTool, {}), person, _old);
    });

    for (final tool in [_pin, _unpin]) {
      test('$tool changes only the viewer’s pin on a shared person', () async {
        final other = FieldArrangeFixture();
        await other.reset(harness);
        final person = await field.peer();
        await other.people.voteFor(other.owner, person);
        await other.pin({person: _old});
        final foreign = await other.storage();
        if (tool == _unpin) await field.pin({person: _new});
        final plan = await preview(
          tool,
          tool == _pin
              ? _pinAt({person: _new})
              : {
                  'ids': [person],
                },
        );
        await apply(tool, plan);
        expect(await anchors(), {if (tool == _pin) person: _new});
        expect(await other.storage(), foreign);
      });

      for (final kind in [
        'foreign phantom',
        'off-Field Request',
        'unknown ID',
      ]) {
        test(
          '$tool rejects $kind alone or with a valid ID',
          () async {
            final other = FieldArrangeFixture();
            await other.reset(harness);
            final valid = await field.peer();
            if (tool == _unpin) await field.pin({valid: _old});
            final bad = switch (kind) {
              'foreign phantom' => ConstellationAnchorPhantomTarget(
                await other.people.createPhantom(other.owner, 'Boris'),
              ),
              'off-Field Request' => ConstellationAnchorTarget.beacon(
                await other.people.createRequest(
                  other.owner,
                  'Private request',
                ),
              ),
              _ => ConstellationAnchorTarget.person(generateId('U')),
            };
            if (kind != 'unknown ID') await _seedPin(other.owner, bad);
            final nodes = jsonRows((await call(fieldGetTool, {}))['nodes']);
            expect(
              nodes.map((node) => node['id']),
              allOf(contains(valid), isNot(contains(bad.id))),
            );
            final before = await field.storage();
            final foreign = await other.storage();
            for (final ids in [
              [bad.id],
              [valid, bad.id],
              [bad.id, valid, generateId('U')],
            ]) {
              final error = await call(tool, {'ids': ids}, refused: true);
              expect(
                error['rejectedIds'],
                unorderedEquals(ids.where((id) => id != valid)),
              );
              expect(await field.storage(), before);
              expect(await other.storage(), foreign);
            }
          },
        );
      }

      test(
        '$tool rejects the entire preview after a manual pin move',
        () async {
          final first = await field.peer();
          final moved = await field.peer();
          await field.pin({first: _old, moved: _new});
          final plan = await preview(
            tool,
            tool == _pin
                ? _pinAt({first: _new, moved: _old})
                : {
                    'ids': [first, moved],
                  },
          );
          await field.pin({moved: (x: 2, y: 7)});
          final before = await field.storage();
          final error = await call(tool, applyArgs(plan), refused: true);
          expect(error['code'], 'conflict');
          expect(error['changedNodes'], contains(moved));
          expect(await field.storage(), before);
        },
      );

      test('$tool refuses 401 Field IDs and names the 400 limit', () async {
        final ids = [for (var i = 0; i < 401; i++) await field.peer()];
        await field.pin({ids.first: _old});
        final before = await field.storage();
        final error = await call(tool, {'ids': ids}, refused: true);
        expect(jsonEncode(error), matches(RegExp(r'(^|\D)400(\D|$)')));
        expect(await field.storage(), before);
      });
    }
  });
});
