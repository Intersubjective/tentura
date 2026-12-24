import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/data/repository/constellation_tag_magnet_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';

import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/field_magnet_gestures.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

void main() {
  const mutation = 'ConstellationTagMagnetUpsert';
  for (final moving in [false, true]) {
    final action = moving
        ? 'move restores the original chip'
        : 'first drop removes the new chip';
    testWidgets('a rejected magnet $action without retrying the write', (
      tester,
    ) async {
      final realtime = buildTestRealtimeSync();
      addTearDown(realtime.port.dispose);
      final sent = <WireSent>[];
      final writes = sent.where((r) => r.operationName == mutation);
      final gate = Completer<void>();
      // A tag with members attracts a node into the control and the label
      // then correctly clears that obstacle rather than centring on the drop.
      final tag = moving ? tagLensEmpty : tagLensNeighbour;
      final centre = constellationCanvasCentrePoint();
      final original = Offset(centre.x + 450, centre.y - 180);
      final units = constellationPointToV1Anchor((
        x: original.dx,
        y: original.dy,
      ));
      await withRemoteWire(
        {
          'ConstellationTagMagnets': {
            '__typename': 'query_root',
            'constellationTagMagnets': [
              if (moving)
                {
                  '__typename': 'v2_ConstellationTagMagnet',
                  'tagId': tag.id,
                  'xUnits': units.xUnits,
                  'yUnits': units.yUnits,
                  'revision': 1,
                },
            ],
          },
        },
        sent,
        (remote) async {
          final body = await mountTagLensBody(
            tester,
            field: tagLensHarnessField().copyWith(requests: const []),
            surfaceSize: const Size(1440, 900),
            tagMagnetCase: ConstellationTagMagnetCase(
              ConstellationTagMagnetRepository(remote),
              realtime.case_,
            ),
          );
          await settleTagLensBody(tester);
          expect(
            sent.map((r) => r.operationName),
            contains('ConstellationTagMagnets'),
          );
          // Both destinations are away from the node cluster. The control
          // centre, unlike the text, includes the trailing menu button.
          final graph = body.field.graphController
            ..fitToRect(
              Rect.fromCenter(
                center: Offset(centre.x, centre.y),
                width: 1100,
                height: 520,
              ),
              maxScale: 1,
            );
          await settleTagLensBody(tester);
          final layer = find.byType(ConstellationTagMagnetLayer);
          final map = tester.getRect(layer);
          final chip = fieldMagnet(tag.name);
          void expectAt(Offset scene) {
            expect(body.field.tagMagnets, hasLength(1));
            expect(
              (body.field.tagMagnets[tag.id]! - scene).distance,
              lessThan(1e-6),
            );
            expect(chip.hitTestable(), findsOneWidget);
            final displayed = tester.getCenter(magnetControl(chip));
            final expected = map.topLeft + graph.sceneToViewportLocal(scene);
            expect((displayed - expected).distance, lessThan(1));
          }

          if (moving) {
            expectAt(original);
          } else {
            expect(body.field.tagMagnets, isEmpty);
            expect(chip, findsNothing);
          }
          final target = map.topLeft + const Offset(165, 135);
          final destination = graph.globalToScene(target)!;
          try {
            final drag = await dragFieldTag(
              tester,
              moving ? chip : fieldRowChip(tag.name),
              target,
            );
            await drag.up();
            await settleTagLensBody(tester);
            expect(writes, hasLength(1));
            final vars = writes.single.variables;
            final expected = constellationPointToV1Anchor((
              x: destination.dx,
              y: destination.dy,
            ));
            expect(vars['tagId'], tag.id);
            expect(vars['xUnits'], closeTo(expected.xUnits, 1e-8));
            expect(vars['yUnits'], closeTo(expected.yUnits, 1e-8));
            expectAt(destination);
          } finally {
            gate.complete();
          }
          await settleTagLensBody(tester);
          await tester.pump(const Duration(seconds: 5));
          if (moving) {
            expectAt(original);
          } else {
            expect(body.field.tagMagnets, isEmpty);
            expect(chip, findsNothing);
          }
          expect(writes, hasLength(1));
          expect(
            sent.map((r) => r.operationName),
            isNot(contains('ConstellationTagMagnetRemove')),
          );
          expect(body.rig.repository.appliedOps, isEmpty);
        },
        errorFor: (request) async {
          if (request.operationName != mutation) return null;
          await gate.future;
          return wireCodeError(1002);
        },
      );
    });
  }
}
