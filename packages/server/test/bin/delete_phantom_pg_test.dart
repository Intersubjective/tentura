@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/data/repository/owner_graph_unit_of_work.dart';
import 'package:tentura_server/data/repository/phantom_repository.dart';
import 'package:tentura_server/utils/id.dart';

import '../support/disposable_pg_target.dart';

const _command = 'bin/utils/delete_phantom.dart';
const _aliceEmail = 'alice@example.com';
const _oldSecret = 'erasure-test-old';
const _newSecret = 'erasure-test-new';
const _keyConfig = '1:$_oldSecret,2:$_newSecret';

typedef _Placeholder = ({String id, String owner});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_NON_USER_ERASURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_non_user_erasure',
  );

  group('Operator deletion of people outside Tentura', () {
    late Connection writer;
    late String firstOwner;
    late String secondOwner;
    late String thirdOwner;

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      firstOwner = await _createUser(writer, 'First owner');
      secondOwner = await _createUser(writer, 'Second owner');
      thirdOwner = await _createUser(writer, 'Third owner');
    });

    setUp(() async {
      await withPgOwnerScopes(
        writer,
        [firstOwner, secondOwner, thirdOwner],
        (tx) => tx.execute('DELETE FROM public.phantom'),
      );
    });

    Future<_Placeholder> createPlaceholder(
      String owner,
      String name, {
      String? email,
      int version = 2,
    }) async {
      final id = generateId('PH');
      await withPgOwnerScopes(writer, [owner], (tx) async {
        await _sql(
          tx,
          '''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, @name)
''',
          {'id': id, 'owner': owner, 'name': name},
        );
        if (email != null) {
          await _sql(
            tx,
            '''
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, match_hmac, hmac_key_version)
VALUES (@id, 'email', decode(@digest, 'hex'), @version)
''',
            {'id': id, 'digest': _digest(email, version), 'version': version},
          );
        }
      });
      return (id: id, owner: owner);
    }

    Future<Iterable<Object?>> remainingPlaceholders() async {
      final rows = await writer.execute('SELECT id FROM public.phantom');
      return rows.map((row) => row.single);
    }

    test(
      'one email lookup removes matches from both key versions across owners',
      () async {
        final old = await createPlaceholder(
          firstOwner,
          'Alice Smith',
          email: _aliceEmail,
          version: 1,
        );
        final current = await createPlaceholder(
          secondOwner,
          'Alice',
          email: _aliceEmail,
        );
        final sameOwner = await createPlaceholder(
          firstOwner,
          'Alice S.',
          email: _aliceEmail,
        );
        final unrelated = await createPlaceholder(
          thirdOwner,
          'Bob',
          email: 'bob@example.com',
        );
        final registered = await _createUser(writer, 'Registered Alice');
        await _sql(
          writer,
          '''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES
  ('verified-alice', @id, 'email', @email, 'email_otp', decode(@digest, 'hex'), 2)
''',
          {
            'id': registered,
            'email': _aliceEmail,
            'digest': _digest(_aliceEmail, 2),
          },
        );

        final output = await _runDeletion(target, ['--email', _aliceEmail]);

        expect(await remainingPlaceholders(), [unrelated.id]);
        final remainingContacts = await writer.execute(
          'SELECT phantom_id FROM public.phantom_contact_point',
        );
        expect(remainingContacts.map((row) => row.single), [unrelated.id]);
        final registeredContact = await _sql(
          writer,
          '''
SELECT u.display_name, c.kind, c.value, c.last_source,
       encode(c.match_hmac, 'hex'), c.hmac_key_version
FROM public."user" AS u
JOIN public.account_verified_contact AS c ON c.account_id = u.id
WHERE u.id = @id AND c.id = 'verified-alice'
''',
          {'id': registered},
        );
        expect(registeredContact.map((row) => row.toList()), [
          [
            'Registered Alice',
            'email',
            _aliceEmail,
            'email_otp',
            _digest(_aliceEmail, 2),
            2,
          ],
        ]);
        _expectErasureLines(
          output,
          'email',
          [old, current, sameOwner],
          [unrelated],
        );
      },
    );

    test('email lookup ignores casing and surrounding spaces', () async {
      final alice = await createPlaceholder(
        firstOwner,
        'Alice',
        email: _aliceEmail,
      );

      final output = await _runDeletion(target, [
        '--email',
        '  Alice@Example.COM ',
      ]);

      expect(await remainingPlaceholders(), isEmpty);
      _expectErasureLines(output, 'email', [alice], []);
    });

    test('name lookup is exact and limited to the specified owner', () async {
      final alice = await createPlaceholder(firstOwner, 'Alice Smith');
      final otherOwnersAlice = await createPlaceholder(
        secondOwner,
        'Alice Smith',
      );
      final bob = await createPlaceholder(firstOwner, 'Bob Jones');
      final partialName = await createPlaceholder(firstOwner, 'Alice Smithson');

      final output = await _runDeletion(target, [
        '--owner',
        firstOwner,
        '--name',
        '  Alice Smith  ',
      ]);

      expect(
        await remainingPlaceholders(),
        unorderedEquals([
          otherOwnersAlice.id,
          bob.id,
          partialName.id,
        ]),
      );
      _expectErasureLines(
        output,
        'name+owner',
        [alice],
        [otherOwnersAlice, bob, partialName],
      );
    });

    test(
      'email with no match reports no result without erasing anything',
      () async {
        final bob = await createPlaceholder(
          firstOwner,
          'Bob',
          email: 'bob@example.com',
        );

        final output = await _runDeletion(target, ['--email', _aliceEmail]);

        expect(await remainingPlaceholders(), [bob.id]);
        final contacts = await writer.execute(
          'SELECT phantom_id FROM public.phantom_contact_point',
        );
        expect(contacts.map((row) => row.single), [bob.id]);
        expect(
          output,
          matches(
            RegExp(
              r'\bno (?:matching |such )?(?:phantoms?|matches|person|people)\b',
              caseSensitive: false,
            ),
          ),
          reason: 'Operators should be told when the lookup found nobody.',
        );
        _expectErasureLines(output, 'email', [], [bob]);
      },
    );

    group('Erasure after manual linking', () {
      Future<void> recordManualLink(
        _Placeholder person, {
        required bool undone,
      }) => withPgOwnerScopes(writer, [person.owner], (tx) async {
        final parameters = {
          'merge': generateId('PM'),
          'id': person.id,
          'owner': person.owner,
          'user': thirdOwner,
        };
        await _sql(
          tx,
          '''
INSERT INTO public.phantom_merge
  (id, phantom_id, owner_id, user_id, origin, undo, undone_at)
VALUES
  (@merge, @id, @owner, @user, 2, '{}'::jsonb,
   CASE WHEN @undone THEN now() END)
''',
          {...parameters, 'undone': undone},
        );
        if (!undone) {
          await _sql(
            tx,
            '''
UPDATE public.phantom
SET merged_user_id = @user, merged_at = now(),
    merge_origin = 2, current_merge_id = @merge
WHERE id = @id AND owner_id = @owner
''',
            parameters,
          );
        }
      });

      Future<Map<String, List<Object?>>> privateRows(
        _Placeholder person,
      ) async {
        final rows = <String, List<Object?>>{};
        for (final (table, key) in const [
          ('phantom', 'id'),
          ('phantom_contact_point', 'phantom_id'),
          ('phantom_merge', 'phantom_id'),
        ]) {
          final result = await _sql(
            writer,
            '''
SELECT row_to_json(stored)::text AS snapshot
FROM public.$table AS stored WHERE stored.$key = @id
ORDER BY snapshot
''',
            {'id': person.id},
          );
          rows[table] = [for (final row in result) row.single];
        }
        return rows;
      }

      Future<void> expectErased(_Placeholder person) async {
        expect(await privateRows(person), {
          'phantom': <Object?>[],
          'phantom_contact_point': <Object?>[],
          'phantom_merge': <Object?>[],
        });
      }

      for (final method in ['email', 'name+owner']) {
        test(
          '$method erases a placeholder after its link was undone',
          () async {
            const name = 'Alice Smith';
            final person = await createPlaceholder(
              firstOwner,
              name,
              email: _aliceEmail,
            );
            await recordManualLink(person, undone: true);

            final output = await _runDeletion(
              target,
              method == 'email'
                  ? ['--email', _aliceEmail]
                  : ['--owner', person.owner, '--name', name],
            );

            _expectExactErasure(output, person, method);
            await expectErased(person);
          },
        );
      }

      test(
        'email erases the unlinked match and preserves the linked matches',
        () async {
          final linked = await createPlaceholder(
            firstOwner,
            'Linked Alice',
            email: _aliceEmail,
          );
          final relinked = await createPlaceholder(
            secondOwner,
            'Relinked Alice',
            email: _aliceEmail,
          );
          await recordManualLink(linked, undone: false);
          await recordManualLink(relinked, undone: true);
          await recordManualLink(relinked, undone: false);
          final linkedBefore = await privateRows(linked);
          final relinkedBefore = await privateRows(relinked);
          expect(linkedBefore.values.map((rows) => rows.length), [1, 1, 1]);
          expect(relinkedBefore.values.map((rows) => rows.length), [1, 1, 2]);

          final protectedOnly = await _runDeletion(target, [
            '--email',
            _aliceEmail,
          ]);
          expect(_erasureLines(protectedOnly), isEmpty);
          expect(
            const LineSplitter().convert(protectedOnly),
            contains('No matching phantom eligible for deletion.'),
          );
          expect(await privateRows(linked), linkedBefore);
          expect(await privateRows(relinked), relinkedBefore);

          final unlinked = await createPlaceholder(
            firstOwner,
            'Unlinked Alice',
            email: _aliceEmail,
          );
          await recordManualLink(unlinked, undone: true);

          final mixed = await _runDeletion(target, ['--email', _aliceEmail]);

          expect(await privateRows(linked), linkedBefore);
          expect(await privateRows(relinked), relinkedBefore);
          _expectExactErasure(mixed, unlinked, 'email');
          await expectErased(unlinked);
        },
      );

      test(
        'owner deletion allows undone links and protects a current link',
        () async {
          final unlinked = await createPlaceholder(
            firstOwner,
            'Unlinked Alice',
            email: _aliceEmail,
          );
          await recordManualLink(unlinked, undone: true);
          await recordManualLink(unlinked, undone: true);
          final relinked = await createPlaceholder(
            firstOwner,
            'Relinked Alice',
            email: _aliceEmail,
          );
          await recordManualLink(relinked, undone: true);
          await recordManualLink(relinked, undone: false);
          final relinkedBefore = await privateRows(relinked);

          final db = openDisposablePgDatabase(target);
          addTearDown(db.close);
          final graph = OwnerGraphUnitOfWork(db);
          final repository = PhantomRepository(db, target.databaseEnv);
          Future<bool> delete(_Placeholder person) => graph.run(
            {person.owner},
            person.owner,
            (scope) => repository.delete(
              scope,
              ownerId: person.owner,
              id: person.id,
            ),
          );

          expect(await delete(relinked), isFalse);
          expect(await privateRows(relinked), relinkedBefore);
          expect(
            await delete(unlinked),
            isTrue,
            reason: 'Undone links should no longer protect owner data.',
          );
          await expectErased(unlinked);
        },
      );
    });
  }, skip: await pgSkipReason(target));
}

Iterable<String> _erasureLines(String output) => const LineSplitter()
    .convert(output)
    .where((line) => line.startsWith('erasure id='));

void _expectExactErasure(
  String output,
  _Placeholder person,
  String method,
) {
  expect(
    _erasureLines(output),
    ['erasure id=${person.id} owner=${person.owner} method=$method'],
    reason: output,
  );
}

Future<Result> _sql(
  Session session,
  String sql,
  Map<String, Object?> parameters,
) => session.execute(Sql.named(sql), parameters: parameters);

Future<String> _createUser(Connection writer, String name) async {
  final id = generateId('U');
  await _sql(
    writer,
    '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
''',
    {'id': id, 'name': name, 'key': 'pk-$id'},
  );
  return id;
}

String _digest(String email, int version) {
  final secret = version == 1 ? _oldSecret : _newSecret;
  return Hmac(
    sha256,
    utf8.encode(secret),
  ).convert(utf8.encode(email)).toString();
}

void _expectErasureLines(
  String output,
  String method,
  List<_Placeholder> deleted,
  List<_Placeholder> kept,
) {
  final lines = const LineSplitter().convert(output);
  final id = RegExp(r'\bPH[0-9a-f]{12}\b');
  final lookupMethod = RegExp(r'\b(?:email|name\+owner)\b');
  final methodLabel = RegExp('\\b${RegExp.escape(method)}\\b');
  expect(
    lines.where((line) => id.hasMatch(line) && lookupMethod.hasMatch(line)),
    hasLength(deleted.length),
    reason: 'Expected one erasure log per deletion and no extra erasure logs.',
  );
  for (final person in deleted) {
    final line = lines.where((line) => line.contains(person.id));
    expect(
      line,
      hasLength(1),
      reason: 'Expected one erasure line for ${person.id}.',
    );
    expect(line.single, contains(person.owner));
    expect(line.single, matches(methodLabel));
    expect(line.single.toLowerCase(), isNot(contains(_aliceEmail)));
  }
  for (final person in kept) {
    expect(lines, isNot(contains(contains(person.id))));
  }
}

Future<String> _runDeletion(
  DisposablePgTarget target,
  List<String> args,
) async {
  expect(
    File(_command).existsSync(),
    isTrue,
    reason: 'The operator has no deletion command at $_command.',
  );
  final env = target.databaseEnv;
  final process = await Process.start(
    Platform.resolvedExecutable,
    [_command, ...args],
    includeParentEnvironment: false,
    environment: {
      'POSTGRES_HOST': env.pgHost,
      'POSTGRES_PORT': '${env.pgPort}',
      'POSTGRES_DBNAME': env.pgDatabase,
      'POSTGRES_USERNAME': env.pgUsername,
      'POSTGRES_PASSWORD': env.pgPassword,
      'CONTACT_MATCH_HMAC_KEYS': _keyConfig,
    },
  );
  final output = Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  try {
    final status = await process.exitCode.timeout(const Duration(seconds: 35));
    final combined = (await output).join('\n');
    expect(status, 0, reason: combined);
    return combined;
  } finally {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
  }
}
