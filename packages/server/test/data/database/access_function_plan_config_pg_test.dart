@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

const _author = 'UplanAuthor01';
const _outsider = 'UplanOutside1';
const _steward = 'UplanSteward1';
const _roleMember = 'UplanRoleMem1';
const _roomMember = 'UplanRoomMem1';

const _readable = 'BplanReadable';
const _private = 'BplanPrivate1';
const _bothLinks = 'BplanBothLink';
const _parentOnly = 'BplanOnlyPar1';
const _rootOnly = 'BplanOnlyRoot';
const _shared = 'BplanShared01';

const _generic = '{plan_cache_mode=force_generic_plan}';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_ACCESS_PLAN_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_access_plan',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  late DisposablePgWriterSession session;
  late Connection writer;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    writer = session.writer;
    await _seedVisibility(writer);
  });
  tearDownAll(() => tearDownDisposablePgWriter(session: session));

  test(
    'access checks retain generic plans and results after NULL ids',
    () async {
      // Use one physical connection: the NULL probes contribute to the same
      // session's plan history as the permission checks on real IDs.
      for (var i = 0; i < 6; i++) {
        expect(await _readAccess(writer, null), [false, 0]);
      }
      expect(await _readAccess(writer, _readable), [true, greaterThan(0)]);
      expect(await _readAccess(writer, _private), [false, 0]);
      expect(await _readAccess(writer, null), [false, 0]);
      expect(await _readAccess(writer, _readable), [true, greaterThan(0)]);

      expect(await _functionAttributes(writer, 'beacon_can_read_content'), [
        _generic,
        1000,
        's',
        false,
        'plpgsql',
      ]);
      expect(await _functionAttributes(writer, 'beacon_access_reasons'), [
        _generic,
        100,
        's',
        false,
        'plpgsql',
      ]);
    },
  );

  for (final (edge, onlyThisEdge, onlyOtherEdge) in [
    ('parent', _parentOnly, _rootOnly),
    ('root', _rootOnly, _parentOnly),
  ]) {
    test(
      'lineage $edge checks access only when a source id is stored',
      () async {
        final projections = await writer.runTx((tx) async {
          await tx.execute("SET LOCAL track_functions = 'all'");
          return {
            'neither link set': await _lineage(tx, edge, _readable, _author),
            'both links set and source readable': await _lineage(
              tx,
              edge,
              _bothLinks,
              _author,
            ),
            'both links set and source unreadable': await _lineage(
              tx,
              edge,
              _bothLinks,
              _outsider,
            ),
            'only this link set': await _lineage(
              tx,
              edge,
              onlyThisEdge,
              _author,
            ),
            'only the other link set': await _lineage(
              tx,
              edge,
              onlyOtherEdge,
              _author,
            ),
          };
        });
        expect(projections, {
          'neither link set': (null, 0),
          'both links set and source readable': (_readable, 1),
          'both links set and source unreadable': (null, 1),
          'only this link set': (_readable, 1),
          'only the other link set': (null, 0),
        });
      },
    );
  }

  test(
    'shared Request bonds keep their results with a cached generic plan',
    () async {
      // Roll back each fixture so pairs have only the one shared beacon under
      // test, rather than inheriting a grant from another status or kind.
      for (final (label, kind, status, published, bonded) in [
        ('open Request', 0, 0, true, true),
        ('live Request, status 5', 0, 5, true, true),
        ('live Request, status 7', 0, 7, true, true),
        ('live Request, status 8', 0, 8, true, true),
        ('Request, status 1', 0, 1, true, false),
        ('deleted Request', 0, 2, true, false),
        ('draft Request', 0, 3, true, false),
        ('closed Request', 0, 6, true, false),
        ('unpublished open Request', 0, 0, false, false),
        ('open Post', 1, 0, true, false),
      ]) {
        await writer.runTx((tx) async {
          await _seedSharedBeacon(
            tx,
            kind: kind,
            status: status,
            published: published,
          );
          for (final (a, b) in [
            (_author, _steward),
            (_author, _roleMember),
            (_author, _roomMember),
            (_steward, _roleMember),
            (_steward, _roomMember),
          ]) {
            await _expectBond(tx, a, b, bonded, label);
          }
          if (kind == 0 && status == 0 && published) {
            for (final invalid in [null, '', '   ']) {
              await _expectBond(tx, _author, invalid, false, 'invalid id');
            }
            await _expectBond(tx, _author, _author, false, 'same person');

            // Neither block involves the Request author: the steward and each
            // participant otherwise remain members of the same Request.
            await tx.execute('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES ('$_steward', '$_roleMember', '$_steward'),
       ('$_roomMember', '$_steward', '$_roomMember')
''');
            await _expectBond(
              tx,
              _steward,
              _roleMember,
              false,
              'steward blocks',
            );
            await _expectBond(
              tx,
              _steward,
              _roomMember,
              false,
              'participant blocks',
            );
          }
          await tx.rollback();
        });
      }

      expect(await _functionAttributes(writer, 'person_bond'), [
        _generic,
        100,
        's',
        false,
        'plpgsql',
      ]);
    },
  );
}

Future<List<Object?>> _readAccess(Connection writer, String? beaconId) async {
  final rows = await writer.execute(
    Sql.named('''
SELECT public.beacon_can_read_content(@id, @viewer),
       public.beacon_access_reasons(@id, @viewer)
'''),
    parameters: {'id': beaconId, 'viewer': _author},
  );
  return rows.single.toList();
}

Future<List<Object?>> _functionAttributes(
  Connection writer,
  String name,
) async {
  final rows = await writer.execute(
    Sql.named('''
SELECT p.proconfig::text, p.procost::double precision,
       p.provolatile::text, p.prosecdef, l.lanname::text
FROM pg_proc p
JOIN pg_language l ON l.oid = p.prolang
WHERE p.oid = @signature::regprocedure
'''),
    parameters: {'signature': 'public.$name(text,text)'},
  );
  return rows.single.toList();
}

Future<int> _accessCalls(TxSession tx) async =>
    (await tx.execute('''
SELECT COALESCE(SUM(calls), 0)::int
FROM pg_stat_xact_user_functions
WHERE funcid = 'public.beacon_can_read_content(text,text)'::regprocedure
''')).single.single!
        as int;

Future<(Object?, int)> _lineage(
  TxSession tx,
  String edge,
  String beacon,
  String viewer,
) async {
  final before = await _accessCalls(tx);
  final rows = await tx.execute(
    Sql.named('''
SELECT public.beacon_get_lineage_${edge}_beacon_id(
  b, json_build_object('x-hasura-user-id', @viewer::text)
)
FROM public.beacon b WHERE b.id = @beacon
'''),
    parameters: {'beacon': beacon, 'viewer': viewer},
  );
  return (rows.single.single, await _accessCalls(tx) - before);
}

Future<void> _expectBond(
  TxSession tx,
  String a,
  String? b,
  bool expected,
  String label,
) async {
  final rows = await tx.execute(
    Sql.named('SELECT public.person_bond(@a, @b), public.person_bond(@b, @a)'),
    parameters: {'a': a, 'b': b},
  );
  expect(rows.single.toList(), [expected, expected], reason: '$label: $a / $b');
}

Future<void> _seedVisibility(Connection writer) async {
  for (final (index, id) in [
    _author,
    _outsider,
    _steward,
    _roleMember,
    _roomMember,
  ].indexed) {
    await writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
      parameters: {'id': id, 'key': pgTestPublicKey('accessPlan', index + 1)},
    );
  }
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at)
VALUES ('$_readable', '$_author', 'Readable Request', '', 0, false, now()),
       ('$_private', '$_outsider', 'Private Request', '', 0, false, now())
''');
  await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, is_discoverable, published_at,
   stored_lineage_parent_beacon_id, stored_lineage_root_beacon_id)
VALUES ('$_bothLinks', '$_outsider', 'Both links', '', 0, false, now(),
        '$_readable', '$_readable'),
       ('$_parentOnly', '$_outsider', 'Parent link', '', 0, false, now(),
        '$_readable', NULL),
       ('$_rootOnly', '$_outsider', 'Root link', '', 0, false, now(),
        NULL, '$_readable')
''');
}

Future<void> _seedSharedBeacon(
  TxSession tx, {
  required int kind,
  required int status,
  required bool published,
}) async {
  await tx.execute(
    Sql.named('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$_shared', '$_author', @title, '', @kind, @status, false,
        CASE WHEN @published::boolean THEN now() END)
'''),
    parameters: {
      'title': kind == 0 ? 'Shared Request' : '',
      'kind': kind,
      'status': status,
      'published': published,
    },
  );
  await tx.execute('''
INSERT INTO public.beacon_steward (beacon_id, user_id)
VALUES ('$_shared', '$_steward')
''');
  await tx.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$_shared', '$_roleMember', 1, 0),
       ('$_shared', '$_roomMember', 0, 3)
''');
}
