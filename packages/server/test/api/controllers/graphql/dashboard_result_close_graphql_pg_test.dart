@Tags(['pg'])
library;

import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart'
    show UnauthorizedException;
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/request_success_confirmation.dart';
import '../../../support/session_database_di_harness.dart';

const _author = 'Ucloseauthor1';
const _outsider = 'Ucloseviewer1';
const _helpers = ['Uclosehelper1', 'Uclosehelper2', 'Uclosehelper3'];
const _lifecycle = BeaconActivityEventTypeBits.beaconLifecycleChanged;

enum _Choice {
  omitted(''),
  no(', successConfirmed: false'),
  explicitNull(', successConfirmed: null'),
  yes(', successConfirmed: true');

  const _Choice(this.argument);

  final String argument;
  bool get confirmed => this == yes;
}

const _choices = [_Choice.omitted, _Choice.no, _Choice.yes];

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_RESULT_CLOSE_GRAPHQL_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_result_close_graphql',
  );
  final skip = await pgSkipReason(target);
  group('Request success confirmation on the V2 close endpoint', () {
    late Connection writer;
    late Handler handler;

    Future<Result> sql(String statement, [Map<String, Object?>? args]) =>
        writer.executeWithOwnerScopes(
          [_author, _outsider, ..._helpers],
          Sql.named(statement),
          parameters: args,
        );

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      writer = session.writer;
      for (final (index, id) in [_author, _outsider, ..._helpers].indexed) {
        await sql(
          '''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
''',
          {'id': id, 'key': pgTestPublicKey('result-close', index + 1)},
        );
      }
      final db = target.databaseEnv;
      final env = Env(
        environment: Environment.dev,
        serverUri: Uri.parse('http://127.0.0.1:2080'),
        publicOrigin: 'http://127.0.0.1:2080',
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
      );
      await configureSessionDatabaseTestGraph(env);
      handler = GraphqlController(env).handler;
    });

    Future<String> seed({int helpers = 0}) async {
      final id = generateId('B');
      await sql(
        '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, published_at)
VALUES (@id, @author, 'Garden work', 'Plant the community garden.', 0, @status, now())
''',
        {
          'id': id,
          'author': _author,
          'status': BeaconStatus.open.smallintValue,
        },
      );
      for (final helper in _helpers.take(helpers)) {
        await sql(
          '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @helper)
''',
          {'id': id, 'author': _author, 'helper': helper},
        );
        await getIt<HelpOfferCase>().offerHelp(beaconId: id, userId: helper);
        await getIt<CoordinationCase>().acceptHelpOffer(
          beaconId: id,
          offerUserId: helper,
          actorUserId: _author,
        );
      }
      return id;
    }

    Future<Map<String, Object?>> post(
      String query, {
      String? as = _author,
    }) async {
      final response = await handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v2/graphql'),
          headers: {'content-type': 'application/json'},
          context: {if (as != null) kContextJwtKey: JwtEntity(sub: as)},
          body: jsonEncode({'query': query}),
        ),
      );
      expect(response.statusCode, 200);
      return jsonDecode(await response.readAsString()) as Map<String, Object?>;
    }

    Future<Map<String, Object?>> close(
      String id,
      _Choice choice, {
      String? as = _author,
    }) => post(
      'mutation { beaconClose(beaconId: "$id"${choice.argument}) }',
      as: as,
    );

    Future<void> expectClosedCall(String id, _Choice choice) async {
      expect(await close(id, choice), {
        'data': {'beaconClose': true},
      }, reason: choice.name);
    }

    Future<List<Object?>> snapshot(String id) async => (await sql(
      '''
SELECT to_jsonb(b)::text,
  ARRAY(SELECT to_jsonb(c)::text FROM public.beacon_closure c
        WHERE c.beacon_id = b.id ORDER BY epoch),
  ARRAY(SELECT to_jsonb(s)::text FROM public.beacon_closure_success s
        WHERE s.beacon_id = b.id)
FROM public.beacon b WHERE b.id = @id
''',
      {'id': id},
    )).single.toList();

    Future<void> expectState(
      String id,
      BeaconStatus status, {
      ClosureEpochStatus? epoch,
      FinalizeReason? reason,
      bool confirmed = false,
    }) async {
      final state = (await sql(
        '''
SELECT status FROM public.beacon WHERE id = @id
''',
        {'id': id},
      )).single.single;
      expect(state, status.smallintValue);
      final epochs = await sql(
        '''
SELECT epoch, status, finalize_reason FROM public.beacon_closure WHERE beacon_id = @id
''',
        {'id': id},
      );
      if (epoch == null) {
        expect(epochs, isEmpty);
      } else {
        expect(epochs, hasLength(1));
        expect(epochs.single.toList().take(2), [1, epoch.dbValue]);
        if (reason != null) expect(epochs.single[2], reason.dbValue);
      }
      expect(
        await readConfirmation(
          getIt<ClosureRepositoryPort>() as ClosureSuccessPort,
          id,
        ),
        (
          pending: confirmed && status == BeaconStatus.reviewOpen,
          published: confirmed && status == BeaconStatus.closed,
        ),
      );
    }

    test(
      'direct close accepts omitted, false, null, and true with the legacy Boolean response',
      () async {
        for (final choice in _Choice.values) {
          final id = await seed();
          await expectClosedCall(id, choice);
          await expectState(
            id,
            BeaconStatus.closed,
            confirmed: choice.confirmed,
          );
        }
      },
    );

    for (final (helpers, status, epoch) in const [
      (2, BeaconStatus.closed, ClosureEpochStatus.finalized),
      (3, BeaconStatus.reviewOpen, ClosureEpochStatus.evaluating),
    ]) {
      test(
        'close with $helpers admitted helpers returns true and keeps the choice in ${status.name}',
        () async {
          for (final choice in _choices) {
            final id = await seed(helpers: helpers);
            await expectClosedCall(id, choice);
            await expectState(
              id,
              status,
              epoch: epoch,
              confirmed: choice.confirmed,
            );
          }
        },
      );
    }

    for (final expired in [false, true]) {
      test(
        '${expired ? 'expiry' : 'Finish now'} publishes only the choice made at initial close',
        () async {
          for (final choice in _choices) {
            final id = await seed(helpers: 3);
            await expectClosedCall(id, choice);
            await expectState(
              id,
              BeaconStatus.reviewOpen,
              epoch: ClosureEpochStatus.evaluating,
              confirmed: choice.confirmed,
            );
            if (expired) {
              await sql(
                '''
UPDATE public.beacon_closure SET opened_at = now() - interval '8 days',
  closes_at = now() - interval '1 day' WHERE beacon_id = @id AND epoch = 1
''',
                {'id': id},
              );
              await getIt<ClosureFinalizeSweepCase>().runDue();
            } else {
              // Outcomes and the elapsed voting grace period make Finish now
              // available without manufacturing voter commits.
              for (final helper in _helpers) {
                expect(
                  await post(
                    'mutation { closureSaveOutcome(beaconId: "$id", '
                    'expectedEpoch: 1, helperId: "$helper", outcome: cantJudge) }',
                  ),
                  {
                    'data': {'closureSaveOutcome': true},
                  },
                );
              }
              await sql(
                '''
UPDATE public.beacon_closure SET opened_at = now() - interval '3 days'
WHERE beacon_id = @id AND epoch = 1
''',
                {'id': id},
              );
              expect(
                await post(
                  'mutation { beaconCloseNow(beaconId: "$id", expectedEpoch: 1) }',
                ),
                {
                  'data': {'beaconCloseNow': true},
                },
              );
            }
            await expectState(
              id,
              BeaconStatus.closed,
              epoch: ClosureEpochStatus.finalized,
              reason: expired
                  ? FinalizeReason.expired
                  : FinalizeReason.authorCloseNow,
              confirmed: choice.confirmed,
            );
          }
        },
      );
    }

    test(
      'only the author can confirm success and denied calls leave no writes',
      () async {
        final id = await seed(helpers: 1);
        final before = await snapshot(id);
        for (final actor in [_helpers.first, _outsider]) {
          expect(
            _error(await close(id, _Choice.yes, as: actor))['extensions'],
            containsPair('code', '1800'),
          );
          expect(await snapshot(id), before);
        }
        final legacy = _error(await close(id, _Choice.omitted, as: null));
        expect(
          legacy['extensions'],
          const UnauthorizedException().toMap['extensions'],
        );
        expect(await snapshot(id), before);
        final optedIn = _error(await close(id, _Choice.yes, as: null));
        expect(optedIn['extensions'], legacy['extensions']);
        expect(optedIn['message'], legacy['message']);
        expect(await snapshot(id), before);
      },
    );

    for (final (helpers, status, epoch) in const [
      (0, BeaconStatus.closed, null),
      (2, BeaconStatus.closed, ClosureEpochStatus.finalized),
      (3, BeaconStatus.reviewOpen, ClosureEpochStatus.evaluating),
    ]) {
      test(
        'a second close cannot revise success or create an epoch in ${status.name} with $helpers helpers',
        () async {
          for (final (first, again) in const [
            (_Choice.no, _Choice.yes),
            (_Choice.yes, _Choice.no),
          ]) {
            final id = await seed(helpers: helpers);
            await expectClosedCall(id, first);
            await expectState(
              id,
              status,
              epoch: epoch,
              confirmed: first.confirmed,
            );
            final before = await snapshot(id);
            if (status == BeaconStatus.closed) {
              await expectClosedCall(id, again);
            } else {
              expect(
                _error(await close(id, again))['extensions'],
                containsPair('code', '1804'),
              );
            }
            expect(await snapshot(id), before);
          }
        },
      );
    }

    test(
      'a rejected close transaction leaves no status change, epoch or success row',
      () async {
        final ids = [
          for (final helpers in [0, 2, 3]) await seed(helpers: helpers),
        ];
        // Fail at commit, after the close has done its writes. The sequence
        // proves each call reached the fault: nextval is not rolled back.
        await writer.execute(
          'CREATE SEQUENCE public.test_close_commit_attempt',
        );
        await writer.execute(r'''
CREATE FUNCTION public.test_reject_close_commit() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  PERFORM nextval('public.test_close_commit_attempt');
  RAISE EXCEPTION 'test rejected closure commit';
END;
$$
''');
        await writer.execute('''
CREATE CONSTRAINT TRIGGER test_reject_close_commit
AFTER UPDATE ON public.beacon DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status)
EXECUTE FUNCTION public.test_reject_close_commit()
''');
        addTearDown(() async {
          await writer.execute(
            'DROP TRIGGER test_reject_close_commit ON public.beacon',
          );
          await writer.execute(
            'DROP FUNCTION public.test_reject_close_commit()',
          );
          await writer.execute(
            'DROP SEQUENCE public.test_close_commit_attempt',
          );
        });

        for (final (index, id) in ids.indexed) {
          final before = await snapshot(id);
          final oldEffects = await _effectCounts(sql, id);
          _error(await close(id, _Choice.yes));
          expect(await snapshot(id), before);
          expect(await _effectCounts(sql, id), oldEffects);
          expect(
            (await writer.execute(
              'SELECT last_value, is_called FROM public.test_close_commit_attempt',
            )).single.toList(),
            [index + 1, true],
            reason:
                'each close must reach the database commit, not fail at validation',
          );
        }
      },
    );

    test(
      'success confirmation adds no lifecycle event, hierarchy event or receipt',
      () async {
        for (final (helpers, status) in const [
          (0, BeaconStatus.closed),
          (2, BeaconStatus.closed),
          (3, BeaconStatus.reviewOpen),
        ]) {
          Map<String, int>? legacy;
          for (final choice in _choices) {
            final id = await seed(helpers: helpers);
            final before = await _effectCounts(sql, id);
            await expectClosedCall(id, choice);
            final after = await _effectCounts(sql, id);
            final added = {
              for (final key in before.keys) key: after[key]! - before[key]!,
            };
            expect(added['lifecycle'], 1);
            final transition = await sql(
              '''
SELECT diff->>'toStatus' FROM public.beacon_activity_event
WHERE beacon_id = @id AND type = $_lifecycle
  AND diff->>'toStatus' = @status
''',
              {'id': id, 'status': '${status.smallintValue}'},
            );
            expect(transition.single.single, '${status.smallintValue}');
            legacy ??= added;
            expect(added, legacy, reason: '$helpers helpers, ${choice.name}');
          }
        }
      },
    );
  }, skip: skip);
}

Map<String, Object?> _error(Map<String, Object?> body) {
  expect(body['data'], isNull, reason: '$body');
  expect(body['errors'], isA<List<Object?>>(), reason: '$body');
  return (body['errors']! as List<Object?>).first! as Map<String, Object?>;
}

Future<Map<String, int>> _effectCounts(
  Future<Result> Function(String, Map<String, Object?>) sql,
  String id,
) async => (await sql(
  '''
SELECT
  (SELECT count(*) FROM public.beacon_activity_event
    WHERE beacon_id = @id AND type = $_lifecycle) AS lifecycle,
  (SELECT count(*) FROM public.beacon_hierarchy_events
    WHERE source_beacon_id = @id) AS hierarchy,
  (SELECT count(*) FROM public.notification_outbox
    WHERE beacon_id = @id) AS receipts
''',
  {'id': id},
)).single.toColumnMap().cast<String, int>();
