import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/transparency_hint_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'support/forward_send_form_driver.dart';
import 'support/forward_transparency_harness.dart';
import 'support/forward_transparency_wire_fixture.dart';

void main() {
  testWidgets(
    'the Request send form shows its visibility disclosure with wire-loaded recipients',
    (tester) async {
      final sent = <WireSent>[];
      await withRemoteWire(forwardTransparencyWireResponses, sent, (
        remote,
      ) async {
        final realtime = buildTestRealtimeSync();
        final beacons = BeaconRepository(remote, realtime.port);
        final forwards = ForwardRepository(remote, beacons, realtime.port);
        addTearDown(realtime.port.dispose);
        addTearDown(beacons.dispose);
        addTearDown(forwards.dispose);
        final cubit = ForwardCubit(
          beaconId: forwardRequestId,
          forwardCase: buildTestForwardCase(
            forwards,
            accountId: forwardViewer.id,
          ),
          effects: FakeUiEffectPort(),
          checkForwardPermission: true,
        );
        addTearDown(cubit.close);
        await pumpForwardTransparencyPage(tester, cubit: cubit);
        expect(
          sent.map((request) => request.operationName),
          contains('ForwardCandidatesFetch'),
        );
        expect(find.text(forwardRecipient.displayName), findsOneWidget);
        await selectTransparencyRecipient(tester);
        await openForwardSendForm(tester);
        expect(find.text(forwardVisibilityCopy), findsOneWidget);
      });
    },
  );
}
