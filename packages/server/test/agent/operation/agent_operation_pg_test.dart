@Tags(['pg'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/util/agent_operation_digest.dart';

import '../../support/disposable_pg_target.dart';
import 'agent_operation_pg_fixture.dart';
import 'agent_operation_test_support.dart';
import 'downstream_key_contract.dart';

const _callDeadline = Duration(seconds: 5);
const _note = 'Private invitation note for Friday';
const _email = 'private-recipient@example.test';

Future<void> main() => registerAgentOperationTests(
  openDriver: RepositoryOperationDriver.new,
  deriveDownstreamKey: deriveAgentOperationKey,
);

Future<void> registerAgentOperationTests({
  OpenOperationDriver? openDriver,
  DeriveDownstreamKey? deriveDownstreamKey,
}) async {
  if (deriveDownstreamKey != null) {
    registerDownstreamKeyTest(deriveDownstreamKey);
  }
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_AGENT_OPERATION_TEST_DB',
    defaultNamePrefix: 'tentura_test_agent_operation',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OperationPgFixture fixture;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    fixture = OperationPgFixture(
      target,
      session.writer,
      openDriver: openDriver,
    );
  });
  setUp(() => fixture.seed());

  group('Operation identity and replay', () {
    test(
      'a completed retry returns the saved IDs without a second effect',
      () async {
        final worker = await fixture.openWorker();
        final result = await _finishOne(worker);

        final retry = await (await fixture.openWorker()).claim();

        expect(retry.status, 'done');
        expect(retry.result, result);
        expect((await fixture.operation()).result, result);
        expect(await fixture.phantoms(), result['ids']);
        expect(await fixture.effects(), [
          (
            entityKind: 'phantom',
            entityId: (result['ids']! as List<String>).single,
            outcome: 'created',
          ),
        ]);
      },
    );

    test(
      'changed arguments refuse the operation ID and preserve its audit row',
      () async {
        final worker = await fixture.openWorker();
        await _finishOne(worker);
        final original = await fixture.operation();

        final retry = await worker.claim(jsonArgs: '{"count":4}');

        expect(retry.status, 'operation_id_reused');
        final after = await fixture.operation();
        expect(after.hash, original.hash);
        expect(after.state, 'done');
        expect(after.result, original.result);
        expect(await fixture.effects(), hasLength(1));
        expect(await fixture.phantoms(), hasLength(1));
      },
    );

    test(
      'reordered JSON returns the saved result and stores the JCS SHA-256',
      () async {
        const canonical = '{"a":1,"b":[2]}';
        final worker = await fixture.openWorker();
        final result = await _finishOne(worker, jsonArgs: canonical);
        final expectedHash = sha256.convert(utf8.encode(canonical)).toString();
        expect((await fixture.operation()).hash, expectedHash);

        final retry = await worker.claim(jsonArgs: '{ "b" : [2], "a" : 1 }');

        expect(retry.status, 'done');
        expect(retry.result, result);
        expect((await fixture.operation()).hash, expectedHash);
        expect(await fixture.effects(), hasLength(1));
        expect(await fixture.phantoms(), hasLength(1));
      },
    );
  });

  group('Chunk recovery', () {
    test(
      'a failure in the third chunk keeps two chunks and retries only the third',
      () async {
        final worker = await fixture.openWorker();
        final claim = await worker.claim();
        expect(claim.status, 'claimed');
        final ids = <String>[];
        for (final index in [0, 1]) {
          await worker.commit(claim.fence, index, () async {
            final effect = await worker.createPhantom();
            ids.add(effect.entityId);
            return [effect];
          });
        }
        final interrupted = StateError('Third chunk interrupted');
        var reachedSettlement = false;
        await expectLater(
          worker.commit(
            claim.fence,
            2,
            () async => [await worker.createPhantom()],
            settleBudget: () async {
              reachedSettlement = true;
              throw interrupted;
            },
          ),
          throwsA(same(interrupted)),
        );
        expect(reachedSettlement, isTrue);

        expect((await fixture.operation()).state, 'partial');
        expect(await fixture.phantoms(), unorderedEquals(ids));
        final committedEffects = await fixture.effects();
        expect(
          committedEffects.map((effect) => effect.entityId),
          unorderedEquals(ids),
        );

        final retryWorker = await fixture.openWorker();
        final retry = await retryWorker.claim();
        expect(retry.status, 'claimed');
        expect(retry.completedChunks, unorderedEquals([0, 1]));
        final retried = <int>[];
        for (final index in [0, 1, 2]) {
          if (retry.completedChunks.contains(index)) continue;
          await retryWorker.commit(retry.fence, index, () async {
            retried.add(index);
            final effect = await retryWorker.createPhantom();
            ids.add(effect.entityId);
            return [effect];
          });
        }
        final result = {'ids': ids, 'count': 3};
        await retryWorker.complete(retry.fence, result);

        expect(retried, [2]);
        expect((await fixture.operation()).state, 'done');
        expect((await fixture.operation()).result, result);
        expect(await fixture.phantoms(), unorderedEquals(ids));
        final allEffects = await fixture.effects();
        expect(
          allEffects.map((effect) => effect.entityId),
          unorderedEquals(ids),
        );
        expect(allEffects, containsAll(committedEffects));
      },
    );
  });

  group('Claim leases and fences', () {
    test('an expired abandoned claim is reclaimed and finishes once', () async {
      final original = await fixture.openWorker();
      final claim = await original.claim();
      expect(claim.status, 'claimed');
      await original.close();
      expect((await fixture.operation()).state, 'running');
      expect(await fixture.effects(), isEmpty);
      expect(await fixture.phantoms(), isEmpty);
      await fixture.setLeaseRemaining(-1);

      final replacement = await fixture.openWorker();
      final retry = await replacement.claim().timeout(_callDeadline);
      expect(retry.status, 'claimed');
      expect(retry.fence, claim.fence + 1);
      expect(retry.completedChunks, isEmpty);
      await _writeAndFinish(replacement, retry.fence);

      expect((await fixture.operation()).state, 'done');
      expect((await fixture.operation()).fence, claim.fence + 1);
      final ids = await fixture.phantoms();
      expect(ids, hasLength(1));
      expect((await fixture.effects()).map((effect) => effect.entityId), ids);
    });

    test(
      'recovery after the domain commit reuses the recorded effect',
      () async {
        final original = await fixture.openWorker();
        final claim = await original.claim();
        expect(claim.status, 'claimed');
        await original.commit(
          claim.fence,
          0,
          () async => [await original.createPhantom()],
        );
        await original.close();
        final ids = await fixture.phantoms();
        expect(ids, hasLength(1));
        final recorded = await fixture.effects();
        expect(recorded.map((effect) => effect.entityId), ids);
        expect((await fixture.operation()).state, 'running');
        await fixture.setLeaseRemaining(-1);

        final replacement = await fixture.openWorker();
        final retry = await replacement.claim().timeout(_callDeadline);
        expect(retry.status, 'claimed');
        expect(retry.fence, claim.fence + 1);
        if (!retry.completedChunks.contains(0)) {
          await replacement.commit(
            retry.fence,
            0,
            () async => [await replacement.createPhantom()],
          );
        }
        final result = {'ids': ids, 'count': 1};
        await replacement.complete(retry.fence, result);

        expect(retry.completedChunks, [0]);
        expect((await fixture.operation()).state, 'done');
        expect((await fixture.operation()).result, result);
        expect(await fixture.phantoms(), ids);
        expect(await fixture.effects(), recorded);
      },
    );

    test(
      'a live claim returns a bounded retry hint and a chunk renews its lease',
      () async {
        final worker = await fixture.openWorker();
        final beforeClaim = await fixture.databaseClock();
        final claim = await worker.claim().timeout(_callDeadline);
        final afterClaim = await fixture.databaseClock();
        expect(claim.status, 'claimed');
        expect(
          (await fixture.operation()).leaseUntil,
          inInclusiveRange(beforeClaim + 60, afterClaim + 60),
        );
        final retryWorker = await fixture.openWorker();
        final retry = await retryWorker.claim().timeout(_callDeadline);

        expect(retry.status, 'in_progress');
        expect(retry.retryAfterSeconds, inInclusiveRange(1, 60));
        expect((await fixture.operation()).fence, claim.fence);
        expect(await fixture.effects(), isEmpty);
        expect(await fixture.phantoms(), isEmpty);

        await fixture.setLeaseRemaining(15);
        final shortened = (await fixture.operation()).leaseUntil!;
        final walStart = await fixture.markWalStart();
        await worker
            .commit(claim.fence, 0, () async {
              await worker.flushChunkWalAtCommit();
              return [await worker.createPhantom()];
            })
            .timeout(_callDeadline);

        final committedAt = await fixture.chunkCommitTimestamp(walStart);
        final renewed = await fixture.operation();
        expect(renewed.leaseUntil, greaterThan(shortened));
        expect(renewed.leaseUntil, greaterThanOrEqualTo(committedAt + 60));
        expect(renewed.fence, claim.fence);
        expect(await fixture.effects(), hasLength(1));
      },
    );

    test(
      'a reclaimed fence refuses the old worker without persisting its writes',
      () async {
        final original = await fixture.openWorker();
        final old = await original.claim();
        expect(old.status, 'claimed');
        await fixture.setLeaseRemaining(-1);
        final replacement = await fixture.openWorker();
        final renewed = await replacement.claim().timeout(_callDeadline);
        expect(renewed.status, 'claimed');
        expect(renewed.fence, old.fence + 1);

        await expectLater(
          original
              .commit(
                old.fence,
                0,
                () async => [await original.createPhantom()],
              )
              .timeout(_callDeadline),
          throwsA(
            isA<OperationRefusal>().having(
              (error) => error.code,
              'code',
              'stale_fence',
            ),
          ),
        );

        expect(await fixture.phantoms(), isEmpty);
        expect(await fixture.effects(), isEmpty);
        expect((await fixture.operation()).fence, renewed.fence);
        await _writeAndFinish(replacement, renewed.fence);
        expect(await fixture.phantoms(), hasLength(1));
        expect(await fixture.effects(), hasLength(1));
        expect((await fixture.operation()).state, 'done');
      },
    );
  });

  group('Audit privacy', () {
    test(
      'the schema only exposes approved audit fields and lease metadata',
      () async {
        final columns = await fixture.query('''
SELECT table_name, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'public'
  AND table_name IN ('agent_operation', 'agent_operation_effect')
''');
        final fields = <String, Map<String, String>>{};
        for (final row in columns) {
          (fields[row[0]! as String] ??= {})[row[1]! as String] =
              row[2]! as String;
        }
        expect(
          fields.keys,
          unorderedEquals(['agent_operation', 'agent_operation_effect']),
        );
        final operation = fields['agent_operation']!;
        final effects = fields['agent_operation_effect']!;
        expect(
          operation.keys,
          containsAll([
            'grant_id',
            'tool',
            'operation_id',
            'args_hash',
            'state',
            'result',
            'undo_handle',
            'confirmation_path',
            'lease_until',
            'fence',
          ]),
        );
        expect(
          effects.keys,
          containsAll(['entity_kind', 'entity_id', 'outcome']),
        );
        expect(operation['result'], anyOf('json', 'jsonb'));

        const permittedContent = {
          'agent_operation': {
            'id',
            'grant_id',
            'tool',
            'operation_id',
            'args_hash',
            'state',
            'result',
            'undo_handle',
            'confirmation_path',
          },
          'agent_operation_effect': {
            'id',
            'agent_operation_id',
            'operation_id',
            'grant_id',
            'tool',
            'entity_kind',
            'entity_id',
            'outcome',
          },
        };
        for (final MapEntry(key: table, value: types) in fields.entries) {
          final contentColumns = types.entries.where(
            (column) => !const {
              'smallint',
              'integer',
              'bigint',
              'boolean',
              'timestamp with time zone',
              'timestamp without time zone',
            }.contains(column.value),
          );
          for (final column in contentColumns) {
            expect(
              permittedContent[table],
              contains(column.key),
              reason: '$table.${column.key} can carry content',
            );
          }
        }

        final worker = await fixture.openWorker();
        final claim = await worker.claim();
        expect(claim.status, 'claimed');
        final result = await _writeOne(worker, claim.fence);
        final original = await fixture.operation();
        final originalEffects = await fixture.effects();
        final entityId = (result['ids']! as List<String>).single;
        expect(originalEffects.map((effect) => effect.entityId), [entityId]);
        // A UUID or a binary column provides opaque storage. String handles
        // must reject free text through a database constraint, just as hashes
        // must reject strings outside the lowercase hex digest format.
        final operationFields = [
          'args_hash',
          if (!const {'uuid', 'bytea'}.contains(operation['undo_handle']))
            'undo_handle',
        ];
        for (final field in operationFields) {
          await _expectPrivateTextRejected(
            field: 'agent_operation.$field',
            update: (literal) => fixture.query(
              'UPDATE public.agent_operation SET $field = $literal '
              'WHERE grant_id = @grant::uuid',
              {'grant': fixture.grantId},
            ),
          );
        }
        for (final field in ['entity_kind', 'entity_id', 'outcome']) {
          await _expectPrivateTextRejected(
            field: 'agent_operation_effect.$field',
            update: (literal) => fixture.query(
              'UPDATE public.agent_operation_effect SET $field = $literal '
              'WHERE entity_id::text = @entityId',
              {'entityId': entityId},
            ),
          );
        }
        expect(await fixture.operation(), original);
        expect(await fixture.effects(), originalEffects);
      },
    );

    test(
      'the writer persists IDs and counts without raw arguments or private text',
      () async {
        final worker = await fixture.openWorker();
        final claim = await worker.claim(
          jsonArgs: jsonEncode({'note': _note, 'email': _email}),
        );
        expect(claim.status, 'claimed');
        final result = await _writeOne(worker, claim.fence);
        final tainted = {
          ...result,
          'ids': [...result['ids']! as List<String>, _note, _email],
          'note': _note,
          'recipient': {'email': _email},
        };
        var rejected = false;
        try {
          await worker.complete(claim.fence, tainted);
        } on Object catch (error) {
          expect(error, anyOf(isA<Exception>(), isA<ArgumentError>()));
          rejected = true;
        }
        final stored = await fixture.operation();
        expect(stored.state, rejected ? isNot('done') : equals('done'));
        expect(stored.result, rejected ? isNull : equals(result));
        final rows = await fixture.query('''
SELECT to_jsonb(o)::text FROM public.agent_operation AS o
UNION ALL
SELECT to_jsonb(e)::text FROM public.agent_operation_effect AS e
''');
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(
            row.single,
            allOf(isNot(contains(_note)), isNot(contains(_email))),
            reason: 'Audit rows must not carry request payloads',
          );
        }
        expect(await fixture.phantoms(), result['ids']);
        expect(
          (await fixture.effects()).map((effect) => effect.entityId),
          result['ids'],
        );
      },
    );

    for (final (label, payload) in [('a note', _note), ('an email', _email)]) {
      test('a chunk cannot write $label into its effect outcome', () async {
        final worker = await fixture.openWorker();
        final claim = await worker.claim();
        expect(claim.status, 'claimed');
        final clean = await _writeOne(worker, claim.fence);
        final cleanId = (clean['ids']! as List<String>).single;
        final cleanEffects = await fixture.effects();
        expect(cleanEffects.map((effect) => effect.entityId), [cleanId]);

        String? attemptedId;
        var rejected = false;
        try {
          await worker.commit(claim.fence, 1, () async {
            final effect = await worker.createPhantom();
            attemptedId = effect.entityId;
            return [
              (
                entityKind: effect.entityKind,
                entityId: effect.entityId,
                outcome: payload,
              ),
            ];
          });
        } on Object catch (error) {
          expect(error, anyOf(isA<Exception>(), isA<ArgumentError>()));
          rejected = true;
        }

        expect(
          attemptedId,
          isNotNull,
          reason: 'Submit a tainted effect to the writer',
        );
        final effects = await fixture.effects();
        final expectedIds = [cleanId, if (!rejected) attemptedId!];
        expect(await fixture.phantoms(), unorderedEquals(expectedIds));
        expect(
          effects.map((effect) => effect.entityId),
          unorderedEquals(expectedIds),
        );
        expect(effects, containsAll(cleanEffects));
        final audit = await fixture.query(
          'SELECT to_jsonb(e)::text FROM public.agent_operation_effect AS e',
        );
        expect(audit, hasLength(expectedIds.length));
        for (final row in audit) {
          expect(row.single, isNot(contains(payload)));
        }
      });
    }
  });

  group('Effect transaction', () {
    test(
      'a settlement error rolls back the domain mutation and its audit effect',
      () async {
        final worker = await fixture.openWorker();
        final claim = await worker.claim();
        expect(claim.status, 'claimed');
        final error = StateError('Budget settlement rejected the chunk');
        var mutationRan = false;
        var settlementRan = false;

        await expectLater(
          worker.commit(
            claim.fence,
            0,
            () async {
              final row = await worker.createPhantom();
              mutationRan = true;
              return [row];
            },
            settleBudget: () async {
              expect(
                mutationRan,
                isTrue,
                reason: 'The domain insert preceded settlement',
              );
              settlementRan = true;
              throw error;
            },
          ),
          throwsA(same(error)),
        );

        expect(mutationRan, isTrue);
        expect(settlementRan, isTrue);
        expect(await fixture.phantoms(), isEmpty);
        expect(await fixture.effects(), isEmpty);
        expect((await fixture.operation()).result, isNull);
      },
    );
  });
}

Future<void> _expectPrivateTextRejected({
  required String field,
  required Future<Result> Function(String) update,
}) async {
  for (final payload in [_note, _email, 'secret']) {
    // Let Postgres coerce the literal, including for enum and UUID columns.
    final literal = "'${payload.replaceAll("'", "''")}'";
    await expectLater(
      update(literal),
      throwsA(
        isA<ServerException>().having(
          (error) => error.code,
          'SQLSTATE',
          isIn(['23514', '22001', '22P02']),
        ),
      ),
      reason: '$field must reject private text at the database boundary',
    );
  }
}

Future<Map<String, Object?>> _finishOne(
  OperationWorker worker, {
  String jsonArgs = defaultOperationArgs,
}) async {
  final claim = await worker.claim(jsonArgs: jsonArgs);
  expect(claim.status, 'claimed');
  return _writeAndFinish(worker, claim.fence);
}

Future<Map<String, Object?>> _writeAndFinish(
  OperationWorker worker,
  int fence,
) async {
  final result = await _writeOne(worker, fence);
  await worker.complete(fence, result);
  return result;
}

Future<Map<String, Object?>> _writeOne(
  OperationWorker worker,
  int fence,
) async {
  final ids = <String>[];
  await worker.commit(fence, 0, () async {
    final effect = await worker.createPhantom();
    ids.add(effect.entityId);
    return [effect];
  });
  expect(
    ids,
    hasLength(1),
    reason: 'A new operation must perform its mutation',
  );
  return {'ids': ids, 'count': 1};
}
