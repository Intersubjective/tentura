import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/constellation/data/repository/constellation_tag_magnet_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:tentura_root/domain/constellation/constellation_layout.dart';

import '../../support/constellation_tag_lens_body_harness.dart';
import '../../support/field_magnet_gestures.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

const _operation = 'ConstellationTagMagnets';
// No members to attract into the chip's path and displace the rendered label.
const _tag = tagLensEmpty;

Map<String, dynamic> _magnetList(Offset scene, {required int revision}) {
  final units = constellationPointToV1Anchor((x: scene.dx, y: scene.dy));
  return {
    '__typename': 'query_root',
    'constellationTagMagnets': [
      {
        '__typename': 'v2_ConstellationTagMagnet',
        'tagId': _tag.id,
        'xUnits': units.xUnits,
        'yUnits': units.yUnits,
        'revision': revision,
      },
    ],
  };
}

void main() {
  testWidgets(
    'the Field shows a remotely recreated magnet at its new position '
    'even when no refresh saw it missing',
    (tester) async {
      await usePhoneSurface(tester);
      final realtime = buildTestRealtimeSync();
      addTearDown(realtime.port.dispose);
      final centre = constellationCanvasCentrePoint();
      final inspectionCentre = Offset(centre.x + 850, centre.y);
      final oldPosition = inspectionCentre + const Offset(0, -110);
      final newPosition = inspectionCentre + const Offset(0, 110);
      final responses = {_operation: _magnetList(oldPosition, revision: 4)};
      final sent = <WireSent>[];
      final reads = sent.where(
        (request) => request.operationName == _operation,
      );

      await withRemoteWire(responses, sent, (remote) async {
        final body = await mountTagLensBody(
          tester,
          field: tagLensHarnessField().copyWith(requests: const []),
          tagList: [_tag],
          memberList: const [],
          tagMagnetCase: ConstellationTagMagnetCase(
            ConstellationTagMagnetRepository(remote),
            realtime.case_,
          ),
          locale: const Locale('ru'),
          surfaceSize: kPhoneSurface,
        );
        final graph = body.field.graphController;
        final layer = find.byType(ConstellationTagMagnetLayer);
        final label = fieldMagnet(_tag.name);

        Future<void> expectRenderedAt(Offset position) async {
          // Inspect both locations at the same zoom and centre, independent
          // of any automatic fit after an invalidation.
          graph.fitToRect(
            Rect.fromCenter(center: inspectionCentre, width: 180, height: 300),
            maxScale: 1,
          );
          await settleTagLensBody(tester);
          expect(label, findsOneWidget);
          final displayed = tester.getCenter(magnetControl(label));
          final expected =
              tester.getTopLeft(layer) + graph.sceneToViewportLocal(position);
          expect(
            (displayed - expected).distance,
            lessThan(1),
            reason: 'tag control was at $displayed, expected $expected',
          );
        }

        expect(reads, isNotEmpty);
        await expectRenderedAt(oldPosition);
        final readsBefore = reads.length;

        // The other session removes and then replaces the same tag's magnet
        // before this Field reads again. Both owner-scoped hints are updates;
        // even the first refetch sees the replacement, not an empty list.
        responses[_operation] = _magnetList(newPosition, revision: 1);
        for (final revision in [17, 18]) {
          realtime.port.emitChange(
            RealtimeEntityChange(
              kind: RealtimeEntityKind.personTag,
              aggregateId: tagLensHarnessEgo.id,
              operation: RealtimeOperation.update,
              source: RealtimeChangeSource.serverInvalidation,
              revision: BigInt.from(revision),
            ),
          );
        }
        await settleTagLensBody(tester);
        expect(reads.length, greaterThan(readsBefore));
        await expectRenderedAt(newPosition);
        expect(tester.takeException(), isNull);
      }, sessionSubject: tagLensHarnessEgo.id);
    },
  );
}
