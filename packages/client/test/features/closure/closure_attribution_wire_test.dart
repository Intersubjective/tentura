import 'dart:ui' show Size;

import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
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
    'confirmation attribution appears with the named default after a Done outcome is saved',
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
          expectClosureOptionSelected(
            tester,
            find.text(showMyNameCopy),
            selected: true,
          );
          expectClosureOptionSelected(
            tester,
            find.text(anonymousCopy),
            selected: false,
          );
        },
      );
    },
  );
  for (final (label, choices, expected) in const [
    ('the default', <String>[], 'named'),
    ('Anonymous', [anonymousCopy], 'anonymous'),
    (
      'switching back to Show my name',
      [anonymousCopy, showMyNameCopy],
      'named',
    ),
    ('a rejected save', [anonymousCopy], 'anonymous'),
  ]) {
    testWidgets(
      'confirmation attribution saves $expected before closing with $label',
      (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1440, 900);
        addTearDown(tester.view.reset);
        final sent = <WireSent>[];
        final paths = <String>[];
        final rejected = label == 'a rejected save';
        if (rejected && !GetIt.I.isRegistered<Logger>()) {
          GetIt.I.registerSingleton<Logger>(Logger('Closure wire test'));
          addTearDown(() => GetIt.I.unregister<Logger>());
        }
        var done = false;
        const responses = <String, Map<String, dynamic>>{
          'HelpOffersWithCoordination': {
            'helpOffersWithCoordination': [
              {
                '__typename': 'HelpOfferWithCoordinationRow',
                'beaconId': closureRequestId,
                'userId': _helper,
                'message': 'I can fix the pipe',
                'helpType': '["plumbing"]',
                'status': 0,
                'offerKind': 0,
                'stakeState': 0,
                'isDirectAuthorForward': false,
                'createdAt': '2030-01-08T12:00:00Z',
                'updatedAt': '2030-01-08T12:00:00Z',
                'user': {
                  '__typename': 'User',
                  'id': _helper,
                  'displayName': 'Ada the volunteer',
                  'description': '',
                  'is_mutual_friend': false,
                  'trusts_viewer': false,
                },
              },
            ],
          },
          'ClosureSaveAcknowledgements': {
            'closureSaveAcknowledgements': true,
          },
          'BeaconCloseNow': {'beaconCloseNow': true},
        };
        await withRemoteWire(
          responses,
          sent,
          requestPaths: paths,
          responseFor: (request) async => switch (request.operationName) {
            'ClosureState' => _review(done: done),
            'ClosureSaveOutcome' => _saveOutcome(
              request,
              onSaved: () => done = true,
            ),
            _ =>
              responses[request.operationName] ??
                  (throw StateError(
                    'Unexpected operation: ${request.operationName}',
                  )),
          },
          errors: {
            if (rejected)
              'ClosureSaveAcknowledgements': {
                'message': 'Could not save confirmation',
              },
          },
          (remote) async {
            final cubit = ClosureAuthorCubit(
              ClosureCase(ClosureRepository(remote)),
              beaconId: closureRequestId,
            );
            addTearDown(cubit.close);
            await pumpClosureTransparencyPage(tester, cubit);
            await tester.tap(find.text('Done'));
            await tester.pumpAndSettle();
            expectClosureOptionSelected(
              tester,
              find.text('Done'),
              selected: true,
            );
            for (final choice in choices) {
              final option = find.text(choice);
              expect(option.hitTestable(), findsOneWidget);
              await tester.tap(option);
              await tester.pumpAndSettle();
              expectClosureOptionSelected(tester, option, selected: true);
            }
            final finish = find.text('Finish now');
            await tester.scrollUntilVisible(
              finish,
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pumpAndSettle();
            expect(finish.hitTestable(), findsOneWidget);
            await tester.tap(finish);
            await tester.pumpAndSettle();
            final writes = sent
                .where(
                  (r) => const {
                    'ClosureSaveAcknowledgements',
                    'BeaconCloseNow',
                  }.contains(r.operationName),
                )
                .toList();
            expect(writes.map((r) => r.operationName), [
              'ClosureSaveAcknowledgements',
              if (!rejected) 'BeaconCloseNow',
            ]);
            final acknowledgement = writes.first;
            expect(
              paths[sent.indexOf(acknowledgement)],
              endsWith('/api/v2/graphql'),
            );
            expect(acknowledgement.variables, {
              'beaconId': closureRequestId,
              'expectedEpoch': _epoch,
              'helperId': _helper,
              'slugs': ['plumbing'],
              'attribution': expected,
              'fitTagLimit': true,
            });
            if (rejected) expect(finish, findsOneWidget);
          },
        );
      },
    );
  }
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
