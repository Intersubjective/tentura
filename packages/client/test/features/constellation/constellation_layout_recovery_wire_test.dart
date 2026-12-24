@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_anchor_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_case_builders.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/field_layout_recovery_controls.dart';

void main() {
  testWidgets(
    'Wire history previews without mutations and deeper Rearrange saves without moving pins',
    (tester) async {
      await usePhoneSurface(tester);
      final historyServer = LayoutHistoryServer();
      final saved = historyServer.seed(
        kind: 1,
        createdAt: DateTime.utc(2026, 12, 15),
        at: {arrangePersonOne: arrangePosition(-2, -3)},
      );
      final newSnapshot = historyServer.seed(
        kind: 1,
        reason: 2,
        createdAt: DateTime.utc(2026, 12, 16),
        at: historyServer.anchors,
      );
      const viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
      final payload = constellationFieldWire(
        now: DateTime.utc(2026, 12, 18),
        viewerId: viewer.id,
        phantoms: const [],
        contacts: const {'p1': 'Amy', 'p2': 'Bea', 'p3': 'Cal'},
        anchorRevision: historyServer.revision,
        anchors: historyServer.wireAnchors,
      );
      final sent = <WireSent>[];
      late ConstellationCubit cubit;
      await tester.runAsync(
        () => withRemoteWire(
          {
            'ConstellationFieldFetch': payload,
            'ConstellationLayoutSnapshots': {
              '__typename': 'query_root',
              'constellationLayoutSnapshots': [saved.wire],
            },
            'ConstellationLayoutSnapshotSave': {
              '__typename': 'mutation_root',
              'constellationLayoutSnapshotSave': newSnapshot.wire,
            },
          },
          sent,
          (remote) async {
            await remote.getAuthToken();
            final sync = buildTestRealtimeSync();
            addTearDown(sync.port.dispose);
            final fixture = ConstellationStoreFixture(
              ConstellationRepository(remote),
              accountId: viewer.id,
              realtime: sync.case_,
            );
            final placement = ConstellationPlacementCase(
              ConstellationAnchorRepository(remote),
              fixture.store,
              FakeClockPort(),
              FakeWakeUpPort(),
              realtime: sync.case_,
              env: const Env.fromEnvironment(),
              logger: Logger('FieldLayoutRecoveryWire'),
            );
            addTearDown(placement.dispose);
            cubit = ConstellationCubit(
              case_: fixture.store,
              viewer: viewer,
              anchorCase: buildTestAnchorCase(),
              placementCase: placement,
              loadOnCreate: false,
            );
            addTearDown(cubit.close);
            await cubit.load().timeout(const Duration(seconds: 15));
          },
          deferClose: addTearDown,
        ),
      );
      await pumpArrangeBody(
        tester,
        cubit,
        arrangeV2Enabled: true,
        locale: const Locale('ru'),
        surface: kPhoneSurface,
      );
      Map<String, Offset?> positions() => {
        for (final id in ['p1', 'p2', 'p3'])
          id: cubit.graphController.getPositionOrNullForId('fp:$id'),
      };
      final before = positions();
      expect(before.values, everyElement(isNotNull));
      expect(sent.map((r) => r.operationName), ['ConstellationFieldFetch']);
      await openLayoutRecovery(tester);
      final copy = fieldLayoutCopy(tester);
      await tapLayoutControl(
        tester,
        find.text(copy.constellationLayoutHistory),
      );
      final row = find.byType(ConstellationLayoutThumbnail);
      expect(row, findsOneWidget);
      await tapLayoutControl(tester, row);
      expect(positions()['p1'], isNot(before['p1']));
      await tapLayoutControl(tester, find.text(copy.buttonCancel));
      expect(positions(), before);
      final nonMutatingRequests = [
        'ConstellationFieldFetch',
        'ConstellationLayoutSnapshots',
      ];
      expect(sent.map((r) => r.operationName), nonMutatingRequests);
      expect(cubit.canUndoArrangement, isFalse);
      await openAutomaticLayoutActions(tester);
      await tapLayoutControl(tester, find.text(copy.constellationRearrange));
      expect(positions()['p1'], before['p1']);
      expect(positions()['p2'], before['p2']);
      expect(sent.map((r) => r.operationName), [
        ...nonMutatingRequests,
        'ConstellationLayoutSnapshotSave',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
