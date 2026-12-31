@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/closure_view.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/commitment_query_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_closure_pg_fixture.dart';
import 'mcp_request_pg_fixture.dart';

Future<void> main() => RequestPgFixture.register('request_close', (fixture) {
  group('Closing a Request', () {
    for (final (forms, challenge) in const [
      (false, 'confirmation_required'),
      (true, 'input_required with an embedded form'),
    ]) {
      test(
        'returns $challenge without changing the Request, then cancels '
        'after confirmation when nobody committed',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          expect(
            (await data.row(id))['status'],
            BeaconStatus.open.smallintValue,
          );

          final response = await data.confirmClose(id, forms: forms);
          expectReportedStatus(response, BeaconStatus.cancelled);
          expect(
            (await data.row(id))['status'],
            BeaconStatus.cancelled.smallintValue,
          );
          expect(await data.epochs(id), isEmpty);
        },
      );
    }

    test(
      'eligible voters open a live Final check instead of cancellation',
      () async {
        final data = fixture();
        final id = await data.seed(published: true);
        final helpers = await data.admitCommitters(id);

        final response = await data.confirmClose(id);
        expectReportedStatus(response, BeaconStatus.reviewOpen);
        final status = (await data.row(id))['status'];
        expect(status, isNot(BeaconStatus.cancelled.smallintValue));
        expect(status, BeaconStatus.reviewOpen.smallintValue);
        final live = (await data.epochs(id)).single;
        expect(live['status'], ClosureEpochStatus.evaluating.dbValue);
        final view = await getIt<ClosureCase>().state(
          beaconId: id,
          viewerId: helpers.first,
        );
        expect(view.epoch, live['epoch']);
        expect(view.status, ClosureEpochStatus.evaluating);
        expect(view.role, ClosureRole.voter);
        expect(
          view.members.where((m) => !m.notInRequest).map((m) => m.id),
          contains(helpers.first),
        );
      },
    );

    for (final removed in [false, true]) {
      final helper = removed ? 'former' : 'active';
      test(
        'a single $helper committer settles immediately through closure',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          final helpers = await data.admitCommitters(id, count: 1);
          if (removed) {
            await getIt<CoordinationCase>().removeFromRoom(
              beaconId: id,
              offerUserId: helpers.single,
              actorUserId: data.owner,
              reason: 'No longer available',
            );
            final commitments = getIt<CommitmentQueryCase>();
            expect(await commitments.currentCommitterUserIds(id), isEmpty);
            expect(await commitments.everHadCommitter(id), isTrue);
          }

          final response = await data.confirmClose(id);
          expectReportedStatus(response, BeaconStatus.closed);
          final status = (await data.row(id))['status'];
          expect(status, isNot(BeaconStatus.cancelled.smallintValue));
          expect(status, BeaconStatus.closed.smallintValue);
          expect(
            (await data.epochs(id)).single['status'],
            ClosureEpochStatus.finalized.dbValue,
          );
        },
      );
    }

    group('Success confirmation on MCP close', () {
      for (final (helpers, status) in const [
        (1, BeaconStatus.closed),
        (3, BeaconStatus.reviewOpen),
      ]) {
        test(
          'close with $helpers committers keeps the legacy result and confirms success only when requested',
          () async {
            final data = fixture();
            for (final choice in [null, false, true]) {
              final id = await data.seed(published: true);
              await data.admitCommitters(id, count: helpers);
              final response = await data.confirmClose(
                id,
                successConfirmed: choice,
              );
              expectReportedStatus(response, status);
              final content = requireJsonMap(
                expectApplied(response)['structuredContent'],
              );
              expect(content.keys, unorderedEquals(['request_id', 'status']));
              expect(content['request_id'], id);
              expect((await data.row(id))['status'], status.smallintValue);
              expect(await data.confirmation(id), (
                pending: choice == true && status == BeaconStatus.reviewOpen,
                published: choice == true && status == BeaconStatus.closed,
              ));
            }
          },
        );
      }

      test(
        'close rejects a non-Boolean success choice before changing the Request',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          await data.admitCommitters(id, count: 1);
          final before = await data.row(id);
          final invalid = await data.call(closeTool, 'invalid-close', {
            'request_id': id,
            'success_confirmed': 'true',
          }, confirm: true);
          requireRpcError(invalid, -32602);
          expect(await data.row(id), before);
          expect(await data.epochs(id), isEmpty);
          expect(await data.confirmation(id), (
            pending: false,
            published: false,
          ));
          // An unknown argument also gives -32602: prove the Boolean is accepted.
          expectConfirmationRequired(
            await data.call(closeTool, 'valid-close', {
              'request_id': id,
              'success_confirmed': true,
            }),
          );
          expect(await data.row(id), before);
        },
      );

      test(
        'a pending operation ID cannot confirm a different success choice',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          await data.admitCommitters(id, count: 1);
          final before = await data.row(id);
          for (final choice in [false, true]) {
            final operation = 'keep-close-choice-$choice';
            expect(
              expectConfirmationRequired(
                await data.call(closeTool, operation, {
                  'request_id': id,
                  'success_confirmed': choice,
                }),
              ),
              operation,
            );
            final changed = await data.call(closeTool, operation, {
              'request_id': id,
              'success_confirmed': !choice,
            }, confirm: true);
            expect(
              toolErrorDetails(requireResult(changed)),
              containsPair('code', 'operation_id_reused'),
            );
            expect(await data.row(id), before);
            expect(await data.epochs(id), isEmpty);
            expect(await data.confirmation(id), (
              pending: false,
              published: false,
            ));
          }
        },
      );

      test(
        'confirming success cannot turn a close with no committers into a result',
        () async {
          final data = fixture();
          final id = await data.seed(published: true);
          final response = await data.confirmClose(id, successConfirmed: true);
          expectReportedStatus(response, BeaconStatus.cancelled);
          expect(
            (await data.row(id))['status'],
            BeaconStatus.cancelled.smallintValue,
          );
          expect(await data.epochs(id), isEmpty);
          expect(await data.confirmation(id), (
            pending: false,
            published: false,
          ));
          final optIns = await data.mcp.oauth.query(
            '''
SELECT beacon_id FROM public.beacon_closure_success WHERE beacon_id = @id
''',
            {'id': id},
          );
          expect(optIns, isEmpty);
        },
      );
    });

    for (final status in [
      BeaconStatus.open,
      BeaconStatus.cancelled,
      BeaconStatus.closed,
    ]) {
      final foreign = status == BeaconStatus.open;
      final target = foreign ? 'another author’s' : 'an already ${status.name}';
      final result = status == BeaconStatus.closed ? 'confirms' : 'refuses';
      test('$result closing $target Request without changing it', () async {
        final data = fixture();
        final id = await data.seed(published: true, foreign: foreign);
        if (status == BeaconStatus.cancelled) {
          await getIt<BeaconCase>().beaconCancel(
            beaconId: id,
            userId: data.owner,
          );
        } else if (status == BeaconStatus.closed) {
          await data.closeInApp(id, count: 1);
        }
        final before = await data.row(id);
        expect(before['status'], status.smallintValue);
        final epochs = await data.epochs(id);
        final args = {'request_id': id};
        var response = await data.call(closeTool, 'check-close', args);
        // Authorization may reject the call before issuing a challenge.
        if (asksConfirmation(requireResult(response))) {
          final pending = expectConfirmationRequired(response);
          expect(await data.row(id), before);
          response = await data.call(closeTool, pending, args, confirm: true);
        }
        if (status == BeaconStatus.closed) {
          expectReportedStatus(response, BeaconStatus.closed);
        } else {
          expectRequestRefused(response);
        }
        expect(await data.row(id), before);
        expect(await data.epochs(id), epochs);
      });
    }
  });
});
