import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';

const devClosureExpireTool = 'dev_closure_expire';

Future<http.Response> expireDevClosure(
  DevMcpRouterFixture router, {
  required String actor,
  required String requestId,
}) => router.call(devClosureExpireTool, {
  'act_as': actor,
  'request_id': requestId,
});

void expectExpirySucceeded(http.Response response) => expect(
  requireResult(response)['isError'],
  isNot(true),
  reason: response.body,
);

Future<String> seedEvaluatingRequest(
  DevPuppetPgFixture db, {
  required String author,
}) async {
  final requestId = generateId('B');
  final helper = await db.createUser();
  final ids = {'request': requestId};
  await db.query(
    '''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@request, @author, 'Garden cleanup', '', @reviewOpen, now())
''',
    {
      ...ids,
      'author': author,
      'reviewOpen': BeaconStatus.reviewOpen.smallintValue,
    },
  );
  await db.query('''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES (@request, 1, 0, now() - interval '1 day', now() + interval '6 days')
''', ids);
  await db.query(
    '''
INSERT INTO public.beacon_closure_member
  (beacon_id, epoch, user_id, departure, active_at_open)
VALUES (@request, 1, @helper, NULL, true)
''',
    {...ids, 'helper': helper},
  );
  await db.query(
    '''
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES (@request, @helper, @done)
''',
    {...ids, 'helper': helper, 'done': ClosureOutcome.done.smallintValue},
  );
  return requestId;
}

typedef ClosureSnapshot = ({
  int status,
  DateTime closesAt,
  int? finalizeReason,
  DateTime? finalizedAt,
  int requestStatus,
});

Future<ClosureSnapshot> readClosure(
  DevPuppetPgFixture db,
  String requestId,
) async {
  final row = (await db.query(
    '''
SELECT c.status, c.closes_at, c.finalize_reason, c.finalized_at, b.status
FROM public.beacon_closure AS c
JOIN public.beacon AS b ON b.id = c.beacon_id
WHERE c.beacon_id = @request AND c.epoch = 1
''',
    {'request': requestId},
  )).single;
  return (
    status: row[0]! as int,
    closesAt: row[1]! as DateTime,
    finalizeReason: row[2] as int?,
    finalizedAt: row[3] as DateTime?,
    requestStatus: row[4]! as int,
  );
}

void expectNotDue(ClosureSnapshot state) {
  expect(state.status, 0);
  expect(state.closesAt.isAfter(DateTime.timestamp()), isTrue);
  expect(state.finalizeReason, isNull);
  expect(state.finalizedAt, isNull);
  expect(state.requestStatus, BeaconStatus.reviewOpen.smallintValue);
}

void expectFinalizedByExpiry(ClosureSnapshot state) {
  expect(state.status, 1);
  expect(state.finalizeReason, FinalizeReason.expired.dbValue);
  expect(state.finalizedAt, isNotNull);
  expect(state.requestStatus, BeaconStatus.closed.smallintValue);
}
