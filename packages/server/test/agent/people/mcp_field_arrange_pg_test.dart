@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/constellation_layout_snapshot.dart';
import 'package:tentura_server/domain/use_case/constellation_layout_snapshot_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/field_arrange_client_job.dart';
import '../../support/field_arrange_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';

const _arrange = 'tentura_field_arrange';

ConstellationPoint _units(Object? value) {
  final point = value! as JsonObject;
  return (
    x: (point['xUnits']! as num).toDouble(),
    y: (point['yUnits']! as num).toDouble(),
  );
}

JsonObject _summary(JsonObject preview) => preview['summary']! as JsonObject;

FieldPositions _positions(JsonObject preview) => {
  for (final entry in (preview['positions']! as JsonObject).entries)
    entry.key: _units(entry.value),
};

FieldPositions _centres(JsonObject preview) => {
  for (final group in jsonRows(_summary(preview)['groups']))
    group['tagId']! as String: _units(group['centre']),
};

Future<void> main() => McpPgFixture.register('field_arrange', (fixture) {
  group('Field arrangement', () {
    final field = FieldArrangeFixture();
    late McpPgFixture harness;
    late String owner;
    late String token;
    late Map<String, Set<String>> tags;
    final circle = field.circle;
    final pin = field.pin;
    final magnet = field.magnet;
    final storage = field.storage;
    var op = 0;

    setUp(() async {
      harness = fixture();
      await field.reset(harness);
      owner = field.owner;
      tags = field.tags;
      token = await field.people.token(owner, scopes: ['field.write']);
    });

    Future<JsonObject> call(
      String name,
      JsonObject arguments, {
      bool conflict = false,
    }) async {
      final response = await callPeopleReadTool(
        harness,
        token,
        name,
        arguments,
      );
      final result = requireResult(response);
      if (conflict && result['isError'] == true) {
        return toolErrorDetails(result);
      }
      expect(result['isError'], isNot(true), reason: response.body);
      expect(
        result['structuredContent'],
        isA<JsonObject>(),
        reason: response.body,
      );
      return result['structuredContent']! as JsonObject;
    }

    Future<JsonObject> preview({
      String mode = 'by_tags',
      String? scope,
      List<JsonObject>? groups,
    }) async {
      final before = await storage();
      final result = await call(_arrange, {
        'groups':
            groups ??
            [
              for (final id in tags.keys) {'tagId': id},
            ],
        'mode': mode,
        'scope': ?scope,
      });
      expect(
        await storage(),
        before,
        reason: 'Preview must not change the stored layout',
      );
      expect(
        result['preview_token'],
        isA<String>().having((v) => v.trim(), 'token', isNotEmpty),
      );
      return result;
    }

    Future<JsonObject> apply(JsonObject plan, {bool conflict = false}) =>
        call(_arrange, {
          'operation_id': 'apply-${op++}',
          'preview_token': plan['preview_token'],
        }, conflict: conflict);

    Future<FieldPositions> anchors() async => {
      for (final row in await harness.oauth.query(
        'SELECT target_id, x_units, y_units FROM public.constellation_anchor '
        'WHERE viewer_id = @owner AND tombstone_at IS NULL',
        {'owner': owner},
      ))
        row[0]! as String: (x: row[1]! as double, y: row[2]! as double),
    };

    Future<FieldPositions> magnets() async => {
      for (final m in await getIt<ConstellationTagMagnetCase>().list(
        viewerId: owner,
      ))
        m.tagId: (x: m.xUnits, y: m.yUnits),
    };

    Future<List<ConstellationLayoutSnapshot>> snapshots() =>
        getIt<ConstellationLayoutSnapshotCase>().list(viewerId: owner);

    group('with a saved layout', () {
      late String first;
      late String pinned;
      late String originalSnapshot;

      setUp(() async {
        first = await circle(3);
        await circle(2);
        pinned = tags[first]!.first;
        await pin({pinned: (x: 1, y: 2)});
        await magnet(first, (x: -8, y: 6));
        originalSnapshot = (await getIt<ConstellationLayoutSnapshotCase>().save(
          viewerId: owner,
          kind: ConstellationLayoutSnapshotKind.history.index,
          reason: ConstellationLayoutSnapshotReason.manual.index,
          clientOpId: 'before',
        )).id;
        // Make the last manual snapshot distinguishable from the rebuild.
        await pin({pinned: (x: -21, y: 17)});
        await magnet(first, (x: 4, y: -3));
        expect((await anchors())[pinned], (x: -21.0, y: 17.0));
        expect((await magnets())[first], (x: 4.0, y: -3.0));
      });

      Future<void> restore(String snapshotId) async {
        await call('tentura_field_restore', {
          'operation_id': 'restore',
          'snapshot_id': snapshotId,
        });
      }

      test(
        'restore by snapshot ID overwrites later manual pin and magnet moves',
        () async {
          await restore(originalSnapshot);
          expect(await anchors(), {pinned: (x: 1.0, y: 2.0)});
          expect(await magnets(), {first: (x: -8.0, y: 6.0)});
        },
      );

      test(
        'preview reports group centres, member counts and moving pin IDs without writing',
        () async {
          final before = await storage();
          final pins = await anchors();
          final plan = await preview(scope: 'all');
          expect(await storage(), before);
          final summary = _summary(plan);
          expect(
            jsonRows(summary['groups']),
            unorderedEquals([
              for (final entry in tags.entries)
                allOf(
                  containsPair('tagId', entry.key),
                  containsPair('count', entry.value.length),
                ),
            ]),
          );
          final centres = _centres(plan);
          expect(centres[first], (x: 4.0, y: -3.0));
          for (final c in centres.values) {
            expect(c.x.abs(), lessThanOrEqualTo(40));
            expect(c.y.abs(), lessThanOrEqualTo(40));
          }
          final points = _positions(plan);
          expect(points.keys, containsAll(pins.keys));
          final moved = pins.keys.where((id) => pins[id] != points[id]);
          expect(moved, [pinned]);
          expect(summary['pinsThatWouldMove'], 1);
          expect(summary['pinIdsThatWouldMove'], unorderedEquals(moved));
        },
      );

      for (final target in ['manual pin', 'tag magnet']) {
        test(
          'a moved $target conflicts by ID without changing any layout rows',
          () async {
            final plan = await preview(scope: 'all');
            final isPin = target == 'manual pin';
            if (isPin) {
              await pin({pinned: (x: -15, y: 8)});
              expect((await anchors())[pinned], (x: -15.0, y: 8.0));
            } else {
              await magnet(first, (x: -15, y: 8));
              expect((await magnets())[first], (x: -15.0, y: 8.0));
            }
            final beforeApply = await storage();
            final result = await apply(plan, conflict: true);
            expect(result['code'], 'conflict');
            expect(result['changedNodes'], contains(isPin ? pinned : first));
            expect(await storage(), beforeApply);
          },
        );
      }

      test(
        'an expired claim during conflict release returns stale_fence',
        () async {
          final plan = await preview(scope: 'all');
          await pin({pinned: (x: -15, y: 8)});
          final before = await storage();
          // With a live fence, the same preview fails before completion.
          expect((await apply(plan, conflict: true))['code'], 'conflict');
          final db = harness.oauth;
          // Expire only this claim, without waiting for the real lease timeout.
          await db.query(r'''
CREATE FUNCTION public.expire_arrange_claim() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.lease_until := clock_timestamp() - interval '1 second';
  RETURN NEW;
END
$$
''');
          addTearDown(() async {
            await db.query(
              'DROP FUNCTION public.expire_arrange_claim() CASCADE',
            );
          });
          await db.query('''
CREATE TRIGGER expire_arrange_claim BEFORE INSERT ON public.agent_operation
FOR EACH ROW WHEN (NEW.tool = 'tentura_field_arrange' AND NEW.operation_id = 'stale-release')
EXECUTE FUNCTION public.expire_arrange_claim()
''');
          final response = await callPeopleReadTool(harness, token, _arrange, {
            'operation_id': 'stale-release',
            'preview_token': plan['preview_token'],
          });
          final result = requireResult(response);
          expect(result['isError'], isTrue);
          expect(toolErrorDetails(result), {'code': 'stale_fence'});
          expect(await storage(), before);
          final claim = await db.query('''
SELECT state, lease_until <= clock_timestamp()
FROM public.agent_operation
WHERE tool = 'tentura_field_arrange' AND operation_id = 'stale-release'
''');
          expect(claim.single, ['running', true]);
        },
      );

      test(
        'a failed magnet insert rolls back earlier anchors and the rebuild snapshot in the owner scope',
        () async {
          final db = harness.oauth;
          // A sequence remembers that we reached the late failure even after
          // rollback. An unrelated error or an early refusal cannot pass.
          await db.query('CREATE SEQUENCE public.arrange_failure_seen');
          addTearDown(() async {
            await db.query(
              'DROP FUNCTION IF EXISTS public.reject_arranged_magnet() CASCADE',
            );
            await db.query('DROP SEQUENCE public.arrange_failure_seen');
          });
          await db.query(r'''
CREATE FUNCTION public.reject_arranged_magnet() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF current_setting('tentura.owner_scopes', true)::jsonb @> jsonb_build_array(NEW.viewer_id)
     AND (SELECT count(*) FROM public.constellation_anchor
          WHERE viewer_id = NEW.viewer_id AND tombstone_at IS NULL) > 1
     AND EXISTS (SELECT 1 FROM public.constellation_layout_snapshot
                 WHERE viewer_id = NEW.viewer_id AND reason = 3) THEN
    PERFORM nextval('public.arrange_failure_seen');
  END IF;
  RAISE EXCEPTION 'injected failure placing a new tag magnet';
END
$$
''');
          await db.query('''
CREATE TRIGGER reject_arranged_magnet AFTER INSERT ON public.constellation_tag_magnet
FOR EACH ROW EXECUTE FUNCTION public.reject_arranged_magnet()
''');
          final plan = await preview(scope: 'all');
          final before = await storage();
          final response = await callPeopleReadTool(harness, token, _arrange, {
            'operation_id': 'rollback-layout',
            'preview_token': plan['preview_token'],
          });
          final marker = await db.query(
            'SELECT is_called FROM public.arrange_failure_seen',
          );
          expect(
            marker.single.single,
            isTrue,
            reason:
                'Must reach the failing magnet after writing pins and history: ${response.body}',
          );
          expect(await storage(), before);
          if (response.statusCode == 200) {
            final body = jsonDecode(response.body) as JsonObject;
            expect(
              body,
              anyOf(
                contains('error'),
                containsPair('result', containsPair('isError', true)),
              ),
            );
          } else {
            expect(response.statusCode, greaterThanOrEqualTo(500));
          }
        },
      );

      test(
        'apply stores the preview and one rebuild snapshot of the previous layout',
        () async {
          final oldPins = await anchors();
          final oldMagnets = await magnets();
          final plan = await preview(scope: 'all');
          final positions = _positions(plan);
          final centres = _centres(plan);
          expect(
            positions.keys,
            unorderedEquals(tags.values.expand((ids) => ids)),
          );
          expect(centres.keys, unorderedEquals(tags.keys));
          await apply(plan);
          expectFieldPositions(await anchors(), positions);
          expectFieldPositions(await magnets(), centres);
          final history = await snapshots();
          expect(history, hasLength(2));
          final saved = history.singleWhere((s) => s.id != originalSnapshot);
          expect(saved.reason, ConstellationLayoutSnapshotReason.rebuild);
          expect(saved.anchors, hasLength(oldPins.length));
          expect({
            for (final a in saved.anchors) a.targetId: (x: a.x, y: a.y),
          }, oldPins);
          expect(saved.magnets, hasLength(oldMagnets.length));
          expect({
            for (final m in saved.magnets!) m.tagId: (x: m.xUnits, y: m.yUnits),
          }, oldMagnets);
        },
      );

      test(
        'restore after apply returns both pins and magnets to their prior state',
        () async {
          final oldPins = await anchors();
          final oldMagnets = await magnets();
          await apply(await preview(scope: 'all'));
          expect(await anchors(), isNot(equals(oldPins)));
          expect(await magnets(), isNot(equals(oldMagnets)));
          final saved = (await snapshots()).singleWhere(
            (s) => s.id != originalSnapshot,
          );
          await restore(saved.id);
          expect(await anchors(), oldPins);
          expect(await magnets(), oldMagnets);
        },
      );
    });

    field.previewTests(({mode = 'by_tags', scope, groups}) async {
      final plan = await preview(mode: mode, scope: scope, groups: groups);
      final summary = _summary(plan);
      return (
        positions: _positions(plan),
        pinsThatWouldMove: summary['pinsThatWouldMove']! as int,
        pinIdsThatWouldMove: (summary['pinIdsThatWouldMove']! as List<Object?>)
            .cast<String>(),
        overPopulation: summary['overPopulation']! as int,
      );
    });
    test(
      'by_tags previews the client Rearrange by tags job’s pinned writes',
      () async {
        final expected = await clientTagWrites(field);
        expectFieldPositions(_positions(await preview()), expected);
      },
    );
  });
});
