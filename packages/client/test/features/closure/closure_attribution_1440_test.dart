import 'dart:ui' show Size;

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
        'notInRequest': false,
      },
    ],
    'outcomes': [
      {
        '__typename': 'ClosureOutcomeEntry',
        'helperId': 'Uhelper000001',
        'outcome': 'done',
      },
    ],
    'myMarks': <String>[],
    'closesAt': '2030-01-10T12:00:00Z',
    'canCloseNow': true,
    'canReopen': true,
    'extensionsUsed': 0,
  },
};

void main() {
  testWidgets(
    'a saved Done outcome has no attribution controls at 1440 px',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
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
        expectClosureOptionSelected(tester, find.text('Done'), selected: true);
        expect(tester.takeException(), isNull);

        expect(find.text(showMyNameCopy), findsNothing);
        expect(find.text(anonymousCopy), findsNothing);
        expect(
          find.text('Recording the outcome won’t publish a statement.'),
          findsOneWidget,
        );
      });
    },
  );
}
