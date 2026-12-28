import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

const _closureStateResponse = {
  '__typename': 'query_root',
  'closureState': {
    '__typename': 'ClosureState',
    'epoch': 4,
    'status': 0,
    'role': 'author',
    'members': [
      {
        '__typename': 'ClosureMember',
        'id': 'Uhelper000001',
        'displayName': 'Ada the volunteer',
        'helpTypes': ['tools'],
        'offerText': 'I can lend a ladder',
        'notInRequest': false,
      },
    ],
    'outcomes': <Object>[],
    'myMarks': <String>[],
    'closesAt': '2030-01-10T12:00:00Z',
    'canCloseNow': false,
    'canReopen': true,
    'extensionsUsed': 0,
  },
};

void main() {
  testWidgets(
    'a wire-loaded helper does not trigger a confirmation disclosure',
    (tester) async {
      final sent = <WireSent>[];
      await withRemoteWire({'ClosureState': _closureStateResponse}, sent, (
        remote,
      ) async {
        final cubit = ClosureAuthorCubit(
          ClosureCase(ClosureRepository(remote)),
          beaconId: closureRequestId,
        );
        addTearDown(cubit.close);
        await pumpClosureTransparencyPage(tester, cubit);
        expect(sent.single.operationName, 'ClosureState');
        expect(sent.single.variables['beaconId'], closureRequestId);
        expect(find.text('Ada the volunteer'), findsOneWidget);
        expect(find.text(confirmationVisibilityCopy), findsNothing);
        expect(
          find.text('Recording the outcome won’t publish a statement.'),
          findsOneWidget,
        );
        expect(visibilityLink, findsNothing);
      });
    },
  );
}
