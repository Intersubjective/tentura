import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

const _helper = 'Uhelper000001';
const _epoch = 4;

Map<String, dynamic> _review({required bool done}) => {
  '__typename': 'query_root',
  'closureState': {
    '__typename': 'ClosureState',
    'epoch': _epoch,
    'status': 0,
    'role': 'author',
    'members': [
      {
        '__typename': 'ClosureMember',
        'id': _helper,
        'displayName': 'Ada the volunteer',
        'notInRequest': false,
      },
    ],
    'outcomes': [
      if (done)
        {
          '__typename': 'ClosureOutcomeEntry',
          'helperId': _helper,
          'outcome': 'done',
        },
    ],
    'myMarks': <String>[],
    'closesAt': '2030-01-10T12:00:00Z',
    'canCloseNow': done,
    'canReopen': true,
    'extensionsUsed': 0,
  },
};

void main() {
  testWidgets(
    'saving Done does not request confirmation attribution',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final sent = <WireSent>[];
      var done = false;
      await withRemoteWire(
        const {},
        sent,
        responseFor: (request) async => switch (request.operationName) {
          'ClosureState' => _review(done: done),
          'ClosureSaveOutcome' => _saveOutcome(
            request,
            onSaved: () => done = true,
          ),
          _ => throw StateError(
            'Unexpected operation: ${request.operationName}',
          ),
        },
        (remote) async {
          final cubit = ClosureAuthorCubit(
            ClosureCase(ClosureRepository(remote)),
            beaconId: closureRequestId,
          );
          addTearDown(cubit.close);
          await pumpClosureTransparencyPage(tester, cubit);
          expect(find.text('Ada the volunteer'), findsOneWidget);
          expect(find.text(showMyNameCopy), findsNothing);
          expect(find.text(anonymousCopy), findsNothing);

          final outcome = find.text('Done');
          await tester.tap(outcome);
          await tester.pumpAndSettle();
          expect(
            sent.map((request) => request.operationName),
            contains('ClosureSaveOutcome'),
          );
          expect(done, isTrue, reason: 'The server saved the helper outcome');
          expectClosureOptionSelected(tester, outcome, selected: true);
          expect(find.text(showMyNameCopy), findsNothing);
          expect(find.text(anonymousCopy), findsNothing);
          expect(visibilityLink, findsNothing);
        },
      );
    },
  );
}

Map<String, dynamic> _saveOutcome(
  WireSent request, {
  required void Function() onSaved,
}) {
  expect(request.variables, containsPair('beaconId', closureRequestId));
  expect(request.variables, containsPair('expectedEpoch', _epoch));
  expect(request.variables, containsPair('helperId', _helper));
  expect(request.variables, containsPair('outcome', 'done'));
  onSaved();
  return {'closureSaveOutcome': true};
}
