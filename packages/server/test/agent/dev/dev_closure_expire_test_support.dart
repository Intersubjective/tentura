import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/domain/closure/closure_entities.dart';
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
  String? mode,
}) => router.call(devClosureExpireTool, {
  'act_as': actor,
  'request_id': requestId,
  'mode': ?mode,
});

void expectExpirySucceeded(http.Response response) => expect(
  requireResult(response)['isError'],
  isNot(true),
  reason: response.body,
);

Future<void> createClosureTraceTables(DevPuppetPgFixture db) async {
  await db.query('''
CREATE TABLE public.test_mcp_closure_call (
  seq bigint GENERATED ALWAYS AS IDENTITY,
  kind text NOT NULL,
  beacon_id text,
  epoch integer,
  finalize_reason integer
)
''');
  await db.query('''
CREATE TABLE public.test_mcp_closure_sweep_observation (
  beacon_id text NOT NULL,
  epoch integer NOT NULL,
  status integer NOT NULL,
  closes_at timestamptz NOT NULL,
  deadline_passed boolean NOT NULL,
  deadline_recent boolean NOT NULL
)
''');
}

Future<String> seedEvaluatingRequest(
  DevPuppetPgFixture db, {
  required String author,
  bool reopened = false,
  int voterCount = 1,
}) async {
  final requestId = generateId('B');
  final epoch = reopened ? 2 : 1;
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
  if (reopened) {
    await db.query('''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES (@request, 1, ${ClosureEpochStatus.cancelled.dbValue},
        now() - interval '3 days', now() + interval '4 days')
''', ids);
  }
  await db.query(
    '''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES (@request, @epoch, 0, now() - interval '1 day', now() + interval '6 days')
''',
    {...ids, 'epoch': epoch},
  );
  for (var i = 0; i < voterCount; i++) {
    final helper = await db.createUser();
    await db.query(
      '''
INSERT INTO public.beacon_closure_member
  (beacon_id, epoch, user_id, departure, active_at_open)
VALUES (@request, @epoch, @helper, NULL, true)
''',
      {...ids, 'epoch': epoch, 'helper': helper},
    );
    await db.query(
      '''
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES (@request, @helper, @done)
''',
      {...ids, 'helper': helper, 'done': ClosureOutcome.done.smallintValue},
    );
  }
  return requestId;
}

typedef ClosureSnapshot = ({
  int status,
  DateTime openedAt,
  DateTime closesAt,
  int? finalizeReason,
  DateTime? finalizedAt,
  int requestStatus,
});

Future<ClosureSnapshot> readClosure(
  DevPuppetPgFixture db,
  String requestId, {
  int epoch = 1,
}) async {
  final row = (await db.query(
    '''
SELECT c.status, c.closes_at, c.finalize_reason, c.finalized_at, b.status, c.opened_at
FROM public.beacon_closure AS c
JOIN public.beacon AS b ON b.id = c.beacon_id
WHERE c.beacon_id = @request AND c.epoch = @epoch
''',
    {'request': requestId, 'epoch': epoch},
  )).single;
  return (
    status: row[0]! as int,
    openedAt: row[5]! as DateTime,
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
