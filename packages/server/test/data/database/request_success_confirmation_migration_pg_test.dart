@Tags(['pg'])
library;

import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/request_success_confirmation.dart';
import '../../support/request_success_pg_stack.dart';

const _author = 'Uoldresult01';
const _helpers = ['Uoldhelper01', 'Uoldhelper02', 'Uoldhelper03'];
const _direct = 'Boldresult01';
const _settled = 'Boldresult02';
const _review = 'Boldresult03';
const _fresh = 'Bnewresult01';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SUCCESS_UPGRADE_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_success_upgrade',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(
      target: target,
      lastInclusiveVersion: '0441',
    );
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session));

  Future<List<List<Object?>>> rows(String sql) async =>
      (await session.writer.execute(sql)).map((r) => r.toList()).toList();

  // Inspect the actual ACL, including PUBLIC and roles the writer is not a
  // member of, rather than only the current role's effective privileges.
  Future<List<List<Object?>>> grants() => rows('''
SELECT n.nspname, c.relname, a.grantee::text, a.privilege_type, a.is_grantable
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(c.relacl) a
WHERE c.relkind IN ('r', 'p', 'v', 'm', 'f') AND a.grantee <> c.relowner
  AND n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
ORDER BY 1, 2, 3, 4, 5
''');
  Future<List<List<Object?>>> publications() => rows('''
SELECT pubname, schemaname, tablename FROM pg_publication_tables ORDER BY 1, 2, 3
''');

  test('upgrading 0441 leaves old closures and expiring reviews unconfirmed '
      'without adding grants or publications', () async {
    final writer = session.writer;
    const version = 'SELECT max(version) FROM public.schema_version';
    expect((await rows(version)).single.single, '0441');
    for (final (i, id) in [_author, ..._helpers].indexed) {
      await writer.execute('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', '${pgTestPublicKey('oldresult', i + 1)}')
''');
    }
    await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES ('$_direct', '$_author', 'Direct close', '', 6, now()),
       ('$_settled', '$_author', 'Finalized epoch', '', 6, now()),
       ('$_review', '$_author', 'Final check', '', 5, now()),
       ('$_fresh', '$_author', 'Still open', '', 0, now())
''');
    await writer.execute('''
INSERT INTO public.beacon_closure
  (beacon_id, epoch, status, opened_at, closes_at, finalized_at, finalize_reason)
VALUES ('$_settled', 1, 1, now() - interval '8 days', now(), now(), 1),
       ('$_review', 1, 0, now() - interval '8 days', now() - interval '1 day', NULL, NULL)
''');
    for (final id in [_settled, _review]) {
      await writer.execute('''
INSERT INTO public.beacon_closure_story (beacon_id, body) VALUES ('$id', 'All done')
''');
      for (final helper in _helpers) {
        await writer.execute('''
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES ('$id', 1, '$helper', true)
''');
        await writer.execute('''
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$id', '$helper', 1)
''');
      }
    }
    await writer.execute('''
INSERT INTO public.beacon_closure_result (beacon_id, epoch, user_id, outcome, band, helped)
SELECT beacon_id, epoch, user_id, 1, 0, 1.0 / 3
FROM public.beacon_closure_member WHERE beacon_id = '$_settled'
''');
    final beforeGrants = await grants();
    final beforePublications = await publications();
    await migrateDbSchema(writer);
    expect(
      (await rows(version)).single.single,
      isA<String>().having(
        (v) => v.compareTo('0441'),
        'version order',
        greaterThan(0),
      ),
      reason: 'A registered upgrade must reach already deployed databases',
    );
    expect(await grants(), beforeGrants);
    expect(await publications(), beforePublications);

    final db = openDisposablePgDatabase(target);
    addTearDown(db.close);
    final stack = RequestSuccessPgStack(db);
    Future<void> checkOld(String id, BeaconStatus status) async {
      expect((await stack.beacons.getBeaconById(beaconId: id)).status, status);
      expect(await stack.confirmation(id), (
        pending: false,
        published: false,
      ), reason: 'No author opted in on $id');
    }

    await checkOld(_direct, BeaconStatus.closed);
    expect(await stack.closures.latestEpoch(_direct), isNull);
    await checkOld(_settled, BeaconStatus.closed);
    expect(
      (await stack.closures.latestEpoch(_settled))!.status,
      ClosureEpochStatus.finalized,
    );
    await checkOld(_review, BeaconStatus.reviewOpen);
    expect((await stack.closures.liveEpoch(_review))!.epoch, 1);
    await stack.sweep.runDue();
    await checkOld(_review, BeaconStatus.closed);
    expect(
      (await stack.closures.latestEpoch(_review))!.finalizeReason,
      FinalizeReason.expired.dbValue,
    );

    // The upgraded database must also be able to store a new opt-in.
    await closeRequest(
      stack.closure,
      authorId: _author,
      beaconId: _fresh,
      successConfirmed: true,
    );
    expect(await stack.confirmation(_fresh), (pending: false, published: true));
    await checkOld(_direct, BeaconStatus.closed);
    await checkOld(_settled, BeaconStatus.closed);
    await checkOld(_review, BeaconStatus.closed);
  });
}
