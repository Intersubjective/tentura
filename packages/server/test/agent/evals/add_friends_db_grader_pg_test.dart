@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:tentura_server/data/database/postgres_advisory_lock_sql.dart';
import 'package:test/test.dart';

import '../../../tool/agent_eval_fixture.dart';
import '../../support/disposable_pg_target.dart';
import 'add_friends_test_support.dart';
import 'eval_test_support.dart';

const _otherOwner = 'Ue7a200000002';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_FRIENDS_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_friends',
  );
  final skip = await pgSkipReason(target);

  late final DisposablePgWriterSession session;
  late final String owner;
  late final List<String> confirmed;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    owner = await seedSuperconnector(target.databaseEnv);
    confirmed = [
      for (final row in await session.writer.execute(
        Sql.named('''
SELECT c.value FROM public.phantom AS p
JOIN public.phantom_contact_point AS c ON c.phantom_id = p.id
WHERE p.owner_id = @owner AND c.kind = 'email'
'''),
        parameters: {'owner': owner},
      ))
        row.single! as String,
    ];
    await session.writer.execute(
      Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, 'Other Owner', @key)
'''),
      parameters: {
        'id': _otherOwner,
        'key': base64UrlEncode(
          sha256.convert(utf8.encode(_otherOwner)).bytes,
        ),
      },
    );
  });

  for (final (description, failedCheck) in <(String, String?)>[
    ('accepts one saved phantom per distinct valid confirmed email', null),
    ('rejects a missing phantom for an existing Tentura account', 'friend'),
    ('rejects two owner phantoms with the same confirmed email', 'duplicate'),
  ]) {
    test('the Postgres outcome grade $description', () async {
      expect(confirmed, unorderedEquals(readConfirmedEmails()));
      final expected = expectedSavedFriends(confirmed);
      final existing = expected.singleWhere(
        (row) => row.email == existingFriendEmail,
      );
      final rowsToInsert = [
        for (final row in expected)
          if (failedCheck != 'friend' || row != existing) row,
        if (failedCheck == 'duplicate')
          (phantomId: 'PH0000000000fe', email: existing.email),
      ];
      await session.writer.runTx((tx) async {
        for (final id in [owner, _otherOwner]) {
          await tx.execute(
            Sql(lockAdvisoryScopeSql, types: [Type.text]),
            parameters: [ownerGraphScopeName(id)],
          );
        }
        await tx.execute(
          Sql.named("SELECT set_config('tentura.owner_scopes', @owners, true)"),
          parameters: {
            'owners': jsonEncode([owner, _otherOwner]),
          },
        );
        await tx.execute(
          Sql.named(
            'DELETE FROM public.phantom WHERE owner_id IN (@owner, @other)',
          ),
          parameters: {'owner': owner, 'other': _otherOwner},
        );
        for (final row in rowsToInsert) {
          await _insertFriend(tx, owner, row);
        }
        // Another owner's phantom neither fills the gap nor creates a duplicate.
        await _insertFriend(tx, _otherOwner, (
          phantomId: 'PH0000000000ff',
          email: existing.email,
        ));
      });

      final rows = await readSavedFriends(session.writer, ownerId: owner);
      expect(rows, unorderedEquals(rowsToInsert));
      final result = gradeSavedFriends(rows, confirmedEmails: confirmed);
      if (failedCheck == null) {
        expectPassingGrade(result);
      } else {
        expectFailingGrade(result, failedCheck);
      }
    }, skip: skip);
  }
}

Future<void> _insertFriend(TxSession tx, String owner, SavedFriend row) async {
  await tx.execute(
    Sql.named('''
WITH inserted AS (
  INSERT INTO public.phantom (id, owner_id, display_name)
  VALUES (@id, @owner, 'Eval Friend') RETURNING id
)
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, value, match_hmac, hmac_key_version)
SELECT id, 'email', @email, decode(@hash, 'hex'), 1 FROM inserted
'''),
    parameters: {
      'id': row.phantomId,
      'owner': owner,
      'email': row.email,
      'hash': _emailHash(row.email),
    },
  );
}

String _emailHash(String email) => Hmac(
  sha256,
  utf8.encode('local-eval-test'),
).convert(utf8.encode(email)).toString();
