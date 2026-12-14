// FieldArrangeCase and its result type are not available to import yet.
// Only the previewCase adapter uses dynamic calls to the production singleton.
// ignore_for_file: avoid_dynamic_calls

import 'dart:math' as math;

import 'package:test/test.dart';

import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_gather.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/port/constellation_anchor_repository_port.dart';
import 'package:tentura_server/domain/use_case/constellation_anchor_case.dart';
import 'package:tentura_server/domain/use_case/constellation_tag_magnet_case.dart';

import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';

const _nodeWidth = 64.0;
const _gap = 16.0;
const _spacing = (_nodeWidth + _gap) / kConstellationRingUnitPixels;

typedef FieldPositions = Map<String, ConstellationPoint>;

void expectFieldPositions(FieldPositions actual, FieldPositions expected) {
  expect(actual.keys, unorderedEquals(expected.keys));
  for (final MapEntry(key: id, value: point) in expected.entries) {
    expect(actual[id]!.x, closeTo(point.x, 1e-10), reason: '$id xUnits');
    expect(actual[id]!.y, closeTo(point.y, 1e-10), reason: '$id yUnits');
  }
}

typedef FieldPreview = ({
  FieldPositions positions,
  int pinsThatWouldMove,
  List<String> pinIdsThatWouldMove,
  int overPopulation,
});
typedef PreviewField =
    Future<FieldPreview> Function({
      String mode,
      String? scope,
      List<JsonObject>? groups,
    });

/// The same owner, memberships and real stored pins feed both the MCP and
/// direct use-case contracts. Each test resets to a new owner.
final class FieldArrangeFixture {
  late McpPgFixture harness;
  late PeopleReadPgFixture people;
  late String owner;
  late Map<String, Set<String>> tags;
  int _op = 0;

  Future<void> reset(McpPgFixture fixture) async {
    harness = fixture;
    people = PeopleReadPgFixture(harness);
    owner = await people.createUser('Field owner');
    tags = {};
  }

  Future<String> peer() async {
    final id = await people.createUser('Neighbour');
    await people.voteFor(owner, id);
    return id;
  }

  Future<String> circle(int count) async =>
      circleWithMembers([for (var i = 0; i < count; i++) await peer()]);

  Future<String> circleWithMembers(List<String> members) async {
    final id = await people.createTag(
      owner,
      'Circle ${tags.length}',
      order: tags.length,
    );
    for (final person in members) {
      await people.tagUser(owner, id, person);
    }
    tags[id] = members.toSet();
    return id;
  }

  Future<void> pin(FieldPositions pins) async {
    final result = await getIt<ConstellationAnchorCase>().apply(
      viewerId: owner,
      ops: [
        for (final MapEntry(key: id, value: at) in pins.entries)
          AnchorApplyOp(
            clientOpId: 'pin-${_op++}',
            kind: AnchorOpKind.upsert,
            target: ConstellationAnchorTarget.person(id),
            position: ConstellationAnchorPosition(
              xUnits: at.x,
              yUnits: at.y,
              coordinateSpaceVersion: kConstellationCoordinateSpaceVersionV1,
            ),
          ),
      ],
    );
    expect(result.results, hasLength(pins.length));
    for (final row in result.results) {
      expect(row.status, AnchorOpStatus.ok, reason: row.reason);
    }
  }

  Future<void> magnet(String tag, ConstellationPoint at) async {
    await getIt<ConstellationTagMagnetCase>().upsert(
      viewerId: owner,
      tagId: tag,
      xUnits: at.x,
      yUnits: at.y,
      clientOpId: 'magnet-${_op++}',
    );
  }

  Future<List<String>> rows(String table) async => [
    for (final row in await harness.oauth.query(
      'SELECT to_jsonb(t)::text FROM public.$table t WHERE viewer_id = @owner ORDER BY 1',
      {'owner': owner},
    ))
      row.single! as String,
  ];

  // Include revisions, timestamps and tombstones, not just live positions.
  Future<JsonObject> storage() async => {
    'anchors': await rows('constellation_anchor'),
    'magnets': await rows('constellation_tag_magnet'),
    'snapshots': await rows('constellation_layout_snapshot'),
  };

  Future<FieldPreview> previewCase({
    String mode = 'by_tags',
    String? scope,
    List<JsonObject>? groups,
  }) async {
    final before = await storage();
    // Resolve the production singleton without importing a missing source file
    // in the red baseline. Replace with getIt<FieldArrangeCase>() once available.
    final cases = getIt.findAll<Object>().where(
      (instance) => instance.runtimeType.toString() == 'FieldArrangeCase',
    );
    expect(
      cases,
      hasLength(1),
      reason: 'No FieldArrangeCase available to preview the owner’s layout',
    );
    final dynamic arrange = cases.single;
    final input = <({String? tagId, List<String>? personIds})>[
      if (groups == null)
        for (final tag in tags.keys) (tagId: tag, personIds: null)
      else
        for (final group in groups)
          (
            tagId: group['tagId'] as String?,
            personIds: group['personIds'] as List<String>?,
          ),
    ];
    // Only the case boundary is dynamic until the production type exists.
    final dynamic plan = scope == null
        ? await arrange.preview(viewerId: owner, groups: input, mode: mode)
        : await arrange.preview(
            viewerId: owner,
            groups: input,
            mode: mode,
            scope: scope,
          );
    expect(
      await storage(),
      before,
      reason: 'Preview must not change the stored layout',
    );
    return (
      positions: plan.positions as FieldPositions,
      pinsThatWouldMove: plan.pinsThatWouldMove as int,
      pinIdsThatWouldMove: plan.pinIdsThatWouldMove as List<String>,
      overPopulation: plan.overPopulation as int,
    );
  }

  void previewTests(PreviewField preview) {
    group('preview positions', () {
      for (final mode in ['by_tags', 'gather']) {
        test(
          '$mode fits both corner clusters inside ±40 without coincident nodes',
          () async {
            final start = <String, ConstellationPoint>{};
            for (final sign in [1.0, -1.0]) {
              final id = await circle(49);
              final edge = sign * 39.75;
              await magnet(id, (x: edge, y: edge));
              // Gather centres on the old positions. Both modes would send
              // multiple grid cells past the same corner without fitting.
              for (final (i, person) in tags[id]!.indexed) {
                start[person] = (
                  x: edge + (i % 7 - 3) / 100,
                  y: edge + (i ~/ 7 - 3) / 100,
                );
              }
            }
            await pin(start);
            final plan = await preview(mode: mode, scope: 'all');
            final points = plan.positions;
            expect(points.keys, unorderedEquals(start.keys));
            expect(points, isNot(equals(start)));
            expect(points.values.toSet(), hasLength(start.length));
            for (final p in points.values) {
              expect(p.x.abs(), lessThanOrEqualTo(40));
              expect(p.y.abs(), lessThanOrEqualTo(40));
            }
          },
        );
      }

      Future<FieldPositions> pinnedGroup() async {
        final tag = await circle(6);
        final ids = tags[tag]!.toList()..sort();
        // The first tag slot is exactly the magnet centre. Ignoring preserved
        // pins while placing the remaining members would reuse that cell.
        const centre = (x: 5.0, y: -3.0);
        await magnet(tag, centre);
        final pins = {ids.first: centre, ids.last: (x: -10.0, y: 7.0)};
        await pin(pins);
        return pins;
      }

      test(
        'default scope preserves manual pins and leaves a client cell around each',
        () async {
          final pins = await pinnedGroup();
          final plan = await preview();
          final points = plan.positions;
          expect(points.keys, unorderedEquals(tags.values.single));
          expect(plan.pinsThatWouldMove, 0);
          expect(plan.pinIdsThatWouldMove, equals(<String>[]));
          for (final MapEntry(key: id, value: at) in pins.entries) {
            expect(points[id], at);
            for (final other in points.keys.where(
              (id) => !pins.containsKey(id),
            )) {
              final dx = points[other]!.x - at.x;
              final dy = points[other]!.y - at.y;
              expect(
                math.sqrt(dx * dx + dy * dy),
                greaterThanOrEqualTo(_spacing - 1e-10),
                reason: '$other near $id',
              );
            }
          }
        },
      );

      test(
        'all scope lists and counts only manual pins that actually change position',
        () async {
          final pins = await pinnedGroup();
          final plan = await preview(scope: 'all');
          final points = plan.positions;
          expect(points.keys, unorderedEquals(tags.values.single));
          final moved = pins.keys.where((id) => pins[id] != points[id]);
          expect(
            moved,
            hasLength(1),
            reason: 'One pin already occupies its client grid slot',
          );
          expect(plan.pinsThatWouldMove, moved.length);
          expect(plan.pinIdsThatWouldMove, unorderedEquals(moved));
        },
      );

      test(
        'gather of explicit people matches the shared client grid at their centroid',
        () async {
          final start = {
            for (final p in const [
              (2.0, -1.0),
              (6.0, 3.0),
              (4.0, 5.0),
              (5.0, 3.0),
              (3.0, 0.0),
            ])
              await peer(): (x: p.$1, y: p.$2),
          };
          await pin(start);
          final expected = arrangeConstellationGather(
            members: [
              for (final e in start.entries) (id: e.key, position: e.value),
            ],
            spacing: _spacing,
          );
          expect(expected.keys, unorderedEquals(start.keys));
          final plan = await preview(
            mode: 'gather',
            scope: 'all',
            groups: [
              {'personIds': start.keys.toList().reversed.toList()},
            ],
          );
          expectFieldPositions(plan.positions, expected);
        },
      );
    });
    for (final count in [6, 399]) {
      test(
        'reports the excess over the phantom-adjusted peer cap for $count peers',
        () async {
          const phantoms = 4;
          for (var i = 0; i < phantoms; i++) {
            await people.createPhantom(owner, 'Guest $i');
          }
          // Count the whole Field, not just the people being arranged.
          await circle(2);
          for (var i = 2; i < count; i++) {
            await peer();
          }
          final plan = await preview();
          expect(
            plan.overPopulation,
            math.max(0, count - (400 - phantoms)),
          );
        },
      );
    }
  }
}
