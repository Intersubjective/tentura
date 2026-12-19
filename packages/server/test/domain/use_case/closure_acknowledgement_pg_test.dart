@Tags(['pg'])
library;

import 'dart:convert';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/mutation_closure.dart';
import 'package:tentura_server/api/controllers/graphql/query/query_closure.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_system_settlement_repository.dart';
import 'package:tentura_server/data/repository/beacon_repository.dart';
import 'package:tentura_server/data/repository/closure_repository.dart';
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/data/repository/help_offer_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/data/repository/trust_publish_repository.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/closure_receipts_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/trust_publisher_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/beacon_lifecycle_effects_test_support.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/fake_beacon_hierarchy_repository.dart';
import '../../support/pg_test_public_keys.dart';

const _author = 'Uackauthor001';
const _u1 = 'Uackhelper001';
const _u2 = 'Uackhelper002';
const _u3 = 'Uackhelper003';
const _u4 = 'Uackhelper004';
const _forwarder = 'Uackforward01';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CLOSURE_ACKNOWLEDGEMENT_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_closure_ack',
  );
  final skipReason = await pgSkipReason(target);

  group('Closure acknowledgements', () {
    late DisposablePgWriterSession session;
    late TenturaDb db;
    late ClosureCase closure;
    late ClosureFinalizeSweepCase sweep;
    late String beacon;
    var serial = 0;

    Future<void> sql(String statement) => session.writer.execute(statement);

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      db = openDisposablePgDatabase(target);
      final env = Env(environment: Environment.test);
      final logger = Logger('ClosureAcknowledgementPgTest');
      final uow = MutatingUnitOfWork(db);
      final repo = ClosureRepository(db);
      final beacons = BeaconRepository(db);
      final effects = buildLifecycleEffectsCase();
      final settlement = AttentionSystemSettlementRepository(db);
      final finalizer = ClosureFinalizeCase(
        unitOfWork: uow,
        closureRepository: repo,
        beaconRepository: beacons,
        trustLedger: TrustLedgerRepository(db),
        lifecycleEffects: effects,
        attentionSystemSettlement: settlement,
        trustPublisher: TrustPublisherCase(
          TrustPublishRepository(db),
          env: env,
          logger: logger,
        ),
        env: env,
        logger: logger,
      );
      closure = ClosureCase(
        unitOfWork: uow,
        closureRepository: repo,
        beaconRepository: beacons,
        commitmentRepository: CommitmentRepository(db),
        helpOfferRepository: HelpOfferRepository(db),
        hierarchyRepository: FakeBeaconHierarchyRepository(),
        lifecycleEffects: effects,
        attentionSystemSettlement: settlement,
        receipts: const NoopClosureReceipts(),
        finalizer: finalizer,
        env: env,
        logger: logger,
      );
      sweep = ClosureFinalizeSweepCase(
        unitOfWork: uow,
        closureRepository: repo,
        finalizer: finalizer,
        env: env,
        logger: logger,
      );
      await sql(
        "UPDATE public.trust_cutover_state SET status = 'done' WHERE id = 1",
      );
      const users = [_author, _u1, _u2, _u3, _u4, _forwarder];
      for (final (i, id) in users.indexed) {
        await sql('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES ('$id', '$id', '${pgTestPublicKey('ack', i + 1)}')
''');
      }
    });

    tearDownAll(() => tearDownDisposablePgWriter(session: session, drift: db));

    Future<void> outcome(String helper, ClosureOutcome value) =>
        closure.saveOutcome(
          authorId: _author,
          beaconId: beacon,
          expectedEpoch: 1,
          helperId: helper,
          outcome: value,
        );

    // Three members keep close() from immediately settling a small request.
    Future<void> openReview({
      String needs = '',
      List<String>? offerTypes,
      List<String>? secondOfferTypes,
      bool former = false,
      bool forwarded = false,
      bool fourthMember = false,
    }) async {
      beacon = 'Backreview${(++serial).toString().padLeft(3, '0')}';
      await sql('''
INSERT INTO public.beacon
  (id, user_id, title, description, needs, primary_need_slug, published_at)
VALUES ('$beacon', '$_author', 'Repair', '', '$needs',
        NULLIF(split_part('$needs', ',', 1), ''), now() - interval '7 days')
''');
      if (forwarded) {
        await sql('''
INSERT INTO public.beacon_forward_edge (id, beacon_id, sender_id, recipient_id)
VALUES ('Fackforward01', '$beacon', '$_forwarder', '$_u1')
''');
      }
      final offers = HelpOfferRepository(db);
      final commitments = CommitmentRepository(db);
      for (final user in [_u1, _u2, _u3, if (fourthMember) _u4]) {
        if (user == _u1 && offerTypes == null) {
          // Legacy storage predates the JSON writer.
          await sql('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status, help_type)
VALUES ('$beacon', '$user', 0, 'plumbing')
''');
        } else {
          await offers.upsert(
            beaconId: beacon,
            userId: user,
            helpTypes: switch (user) {
              _u1 => offerTypes,
              _u2 => secondOfferTypes,
              _ => null,
            },
          );
        }
        if (!former || user != _u3) {
          await commitments.record(
            beaconId: beacon,
            userId: user,
            actorUserId: _author,
            kind: CommitmentEventKind.acknowledged,
          );
          continue;
        }
        // Backdate the former committer's acceptance: a withdrawal within
        // 24 hours would void membership altogether.
        await sql('''
INSERT INTO public.beacon_commitment_event
  (id, beacon_id, user_id, actor_user_id, kind, created_at)
VALUES ('E$beacon$user', '$beacon', '$user', '$_author',
        ${CommitmentEventKind.acknowledged.smallintValue},
        now() - interval '3 days')
''');
        await offers.withdraw(
          beaconId: beacon,
          userId: _u3,
          withdrawReason: 'unavailable',
        );
        await commitments.record(
          beaconId: beacon,
          userId: _u3,
          actorUserId: _u3,
          kind: CommitmentEventKind.withdrawnByHelper,
        );
      }
      await closure.close(authorId: _author, beaconId: beacon);
      await outcome(_u1, ClosureOutcome.done);
    }

    Future<void> select(String evaluator, String subject, List<String> slugs) =>
        closure.saveAcknowledgements(
          evaluatorId: evaluator,
          subjectId: subject,
          beaconId: beacon,
          expectedEpoch: 1,
          slugs: slugs,
        );

    Future<void> finalize() async {
      await sql('''
UPDATE public.beacon_closure
SET opened_at = now() - interval '8 days', closes_at = now() - interval '1 hour'
WHERE beacon_id = '$beacon' AND epoch = 1
''');
      await sweep.runDue();
      final status = await session.writer.execute('''
SELECT status FROM public.beacon_closure
WHERE beacon_id = '$beacon' AND epoch = 1
''');
      expect(status.single.single, 1, reason: 'review must have finalized');
    }

    Future<List<List<Object?>>> events({bool activeOnly = true}) async {
      final rows = await session.writer.execute('''
SELECT observer_user_id, subject_user_id, tag_slug
FROM public.person_capability_event
WHERE beacon_id = '$beacon' AND source_type = 3
  ${activeOnly ? 'AND deleted_at IS NULL' : ''}
''');
      return rows.map((row) => row.toList()).toList();
    }

    TenturaGraphQL closureGraph() => TenturaGraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', null)
          ..fields.addAll(QueryClosure(closureCase: closure).all),
        mutationType: GraphQLObjectType('Mutation', null)
          ..fields.addAll(MutationClosure(closureCase: closure).all),
      ),
      customTypes: customTypes,
    );

    group('Confirmation attribution', () {
      late TenturaGraphQL graph;

      setUp(() async {
        await openReview(needs: 'legal');
        graph = closureGraph();
      });

      Future<Map<String, dynamic>> save([String? choice]) async {
        try {
          final result = await graph.parseAndExecute(
            '''
mutation {
  closureSaveAcknowledgements(
    beaconId: "$beacon", expectedEpoch: 1, helperId: "$_u1",
    slugs: ["plumbing", "legal"]
    ${choice == null ? '' : 'attribution: "$choice"'}
  )
}
''',
            globalVariables: {
              kGlobalInputQueryJwt: const JwtEntity(sub: _author),
            },
          );
          return Map<String, dynamic>.from(result! as Map);
        } on GraphQLException catch (error) {
          return {'errors': error.errors.map((e) => e.toJson()).toList()};
        }
      }

      const saved = {'closureSaveAcknowledgements': true};
      Future<void> expectFinalized(
        String choice, {
        bool withPeer = false,
      }) async {
        await finalize();
        final rows = await session.writer.execute('''
SELECT observer_user_id, subject_user_id, tag_slug, to_jsonb(e)->>'attribution'
FROM public.person_capability_event e
WHERE beacon_id = '$beacon' AND source_type = 3 AND deleted_at IS NULL
ORDER BY observer_user_id, tag_slug
''');
        expect(rows, [
          [_author, _u1, 'legal', choice],
          [_author, _u1, 'plumbing', choice],
          if (withPeer) [_u2, _u1, 'plumbing', 'named'],
        ]);
      }

      test(
        'the closure case names selections saved without a choice',
        () async {
          await select(_author, _u1, ['plumbing', 'legal']);
          await expectFinalized('named');
        },
      );

      test(
        'omitting the choice names the evaluator on every selected tag',
        () async {
          expect(await save(), saved);
          await expectFinalized('named');
        },
      );

      test('anonymous applies to every selected tag at finalization', () async {
        await select(_u2, _u1, ['plumbing']);
        expect(await save('anonymous'), saved);
        await expectFinalized('anonymous', withPeer: true);
      });

      test(
        'saving unchanged tags again replaces anonymous with named',
        () async {
          expect(await save('anonymous'), saved);
          expect(await save('named'), saved);
          await expectFinalized('named');
        },
      );

      test(
        'invalid choices leave no selection and named is accepted',
        () async {
          expect(await save('hidden'), containsPair('errors', isNotEmpty));
          expect(
            await session.writer.execute('''
SELECT tag_slug FROM public.beacon_closure_acknowledgement
WHERE beacon_id = '$beacon' AND epoch = 1 AND subject_id = '$_u1'
'''),
            isEmpty,
          );
          // Rejecting the argument itself must not satisfy the validation test.
          expect(await save('named'), saved);
        },
      );
    });

    test('author selection of a legacy slug waits for finalization', () async {
      await openReview();
      await select(_author, _u1, ['plumbing']);
      expect(await events(activeOnly: false), isEmpty);
      await finalize();
      expect(await events(), [
        [_author, _u1, 'plumbing'],
      ]);
    });

    test('current and former committers corroborate the same tag', () async {
      await openReview(former: true);
      await select(_u2, _u1, ['plumbing']);
      await select(_u3, _u1, ['plumbing']);
      await finalize();
      expect(
        await events(),
        unorderedEquals([
          [_u2, _u1, 'plumbing'],
          [_u3, _u1, 'plumbing'],
        ]),
      );
    });

    test('forwarding alone gives no right to acknowledge a helper', () async {
      await openReview(forwarded: true);
      await expectLater(
        select(_forwarder, _u1, ['plumbing']),
        throwsA(isA<Exception>()),
      );
      await select(_author, _u1, ['plumbing']);
      await finalize();
      expect(await events(activeOnly: false), [
        [_author, _u1, 'plumbing'],
      ]);
    });

    test('saving again replaces the previous selection', () async {
      await openReview(needs: 'legal');
      await select(_author, _u1, ['plumbing', 'legal']);
      await select(_author, _u1, ['plumbing']);
      await finalize();
      expect(await events(), [
        [_author, _u1, 'plumbing'],
      ]);
    });

    test('notDone, cantJudge and missing outcomes emit nothing', () async {
      await openReview(needs: 'plumbing', fourthMember: true);
      await outcome(_u2, ClosureOutcome.notDone);
      await outcome(_u3, ClosureOutcome.cantJudge);
      for (final subject in [_u1, _u2, _u3, _u4]) {
        await select(_author, subject, ['plumbing']);
      }
      await finalize();
      expect(await events(activeOnly: false), [
        [_author, _u1, 'plumbing'],
      ]);
    });

    test('needs alone qualify but unrelated tags do not', () async {
      await openReview(needs: 'tutoring');
      await select(_author, _u1, ['tutoring']);
      await expectLater(
        select(_author, _u1, ['pets']),
        throwsA(isA<Exception>()),
      );
      await finalize();
      expect(await events(), [
        [_author, _u1, 'tutoring'],
      ]);
    });

    test('a rejected tag leaves all three selection slots available', () async {
      await openReview(needs: 'legal,tutoring');
      await expectLater(
        select(_author, _u1, ['pets']),
        throwsA(isA<Exception>()),
      );
      // Probe saved state before finalization. A different evaluator cannot
      // replace the author's selection: a persisted 'pets' would make this
      // a four-tag union, so the shared limit would reject the save.
      await select(_u2, _u1, ['plumbing', 'legal', 'tutoring']);
      await finalize();
      expect(
        await events(activeOnly: false),
        unorderedEquals([
          [_u2, _u1, 'plumbing'],
          [_u2, _u1, 'legal'],
          [_u2, _u1, 'tutoring'],
        ]),
      );
    });

    test('a JSON offer emits only the selected slug', () async {
      await openReview(offerTypes: ['plumbing', 'legal']);
      await select(_author, _u1, ['legal']);
      await finalize();
      expect(await events(), [
        [_author, _u1, 'legal'],
      ]);
      expect(
        (await events(activeOnly: false)).map((row) => row.last),
        isNot(contains(startsWith('['))),
      );
    });

    group('Fitting automatic acknowledgements to the shared cap', () {
      Future<void> saveOfferTags(List<String> slugs) =>
          closure.saveAcknowledgements(
            evaluatorId: _author,
            subjectId: _u1,
            beaconId: beacon,
            expectedEpoch: 1,
            slugs: slugs,
            fitTagLimit: true,
          );

      Future<List<List<Object?>>> savedTags() async {
        final rows = await session.writer.execute('''
SELECT evaluator_id, tag_slug
FROM public.beacon_closure_acknowledgement
WHERE beacon_id = '$beacon' AND epoch = 1 AND subject_id = '$_u1'
''');
        return rows.map((row) => row.toList()).toList();
      }

      test(
        'a full tag budget still allows corroborating an offered tag',
        () async {
          const offer = ['tools', 'manual_work', 'repair'];
          await openReview(needs: 'pets,equipment', offerTypes: offer);
          await select(_u2, _u1, ['repair', 'pets', 'equipment']);

          await saveOfferTags(offer);

          expect(
            await savedTags(),
            unorderedEquals([
              [_u2, 'repair'],
              [_u2, 'pets'],
              [_u2, 'equipment'],
              [_author, 'repair'],
            ]),
          );
        },
      );

      test('one free slot takes the first new tag in offer order', () async {
        const offer = ['tools', 'repair', 'manual_work'];
        await openReview(needs: 'pets', offerTypes: offer);
        await select(_u2, _u1, ['repair', 'pets']);

        await saveOfferTags(offer);

        expect(
          await savedTags(),
          unorderedEquals([
            [_u2, 'repair'],
            [_u2, 'pets'],
            [_author, 'repair'],
            [_author, 'tools'],
          ]),
        );
      });

      test(
        'a strict save rejects tags beyond the full budget without writing',
        () async {
          const offer = ['tools', 'manual_work', 'physical_help'];
          await openReview(needs: 'repair,pets,equipment', offerTypes: offer);
          await select(_u2, _u1, ['repair', 'pets', 'equipment']);

          await expectLater(
            select(_author, _u1, offer),
            throwsA(isA<PayloadTooLargeException>()),
          );

          expect(
            await savedTags(),
            unorderedEquals([
              [_u2, 'repair'],
              [_u2, 'pets'],
              [_u2, 'equipment'],
            ]),
          );
        },
      );
    });

    test(
      'Finish now accepts an empty fit and publishes the later fitting acknowledgement',
      () async {
        const fullBudget = ['repair', 'pets', 'equipment'];
        const firstOffer = ['tools', 'manual_work', 'physical_help'];
        const secondOffer = ['repair', 'tools', 'manual_work'];
        await openReview(
          needs: fullBudget.join(','),
          offerTypes: firstOffer,
          secondOfferTypes: secondOffer,
        );
        await outcome(_u2, ClosureOutcome.done);
        await outcome(_u3, ClosureOutcome.cantJudge);
        await select(_u3, _u1, fullBudget);
        await select(_u3, _u2, fullBudget);
        // Make Finish now available without waiting for the other voters.
        await sql("""
UPDATE public.beacon_closure SET opened_at = now() - interval '3 days'
WHERE beacon_id = '$beacon' AND epoch = 1
""");

        final graph = closureGraph();
        Future<Object?> execute(String document) => graph.parseAndExecute(
          document,
          globalVariables: {
            kGlobalInputQueryJwt: const JwtEntity(sub: _author),
          },
        );

        Future<Object?> saveOffer(String helper, List<String> tags) =>
            execute('''
mutation {
  closureSaveAcknowledgements(
    beaconId: "$beacon", expectedEpoch: 1, helperId: "$helper",
    slugs: ${jsonEncode(tags)}, fitTagLimit: true
  )
}
''');

        // Run the same requests as Finish now. Record a first-save error so
        // the later responses and persisted results can also be checked.
        Object? firstSave;
        try {
          firstSave = await saveOffer(_u1, firstOffer);
        } on GraphQLException catch (error) {
          firstSave = {'errors': error.errors.map((e) => e.toJson()).toList()};
        }
        expect(await saveOffer(_u2, secondOffer), {
          'closureSaveAcknowledgements': true,
        });
        expect(
          await execute('''
mutation { beaconCloseNow(beaconId: "$beacon", expectedEpoch: 1) }
'''),
          {'beaconCloseNow': true},
        );
        expect(
          await execute('''
query { closureState(beaconId: "$beacon") { status } }
'''),
          {
            'closureState': {'status': 1},
          },
        );
        expect(
          await events(activeOnly: false),
          unorderedEquals([
            for (final tag in fullBudget) [_u3, _u1, tag],
            for (final tag in fullBudget) [_u3, _u2, tag],
            [_author, _u2, 'repair'],
          ]),
        );
        expect(
          firstSave,
          {'closureSaveAcknowledgements': true},
          reason: 'A capacity miss must not stop Finish now before it closes.',
        );
      },
    );

    test('evaluators share a three-tag limit per helper', () async {
      await openReview(needs: 'legal,pets,tutoring');
      await select(_author, _u1, ['plumbing', 'legal', 'pets']);
      await expectLater(
        select(_u2, _u1, ['tutoring']),
        throwsA(isA<Exception>()),
      );
      await select(_u2, _u1, ['legal']);
      await finalize();
      expect(
        await events(),
        unorderedEquals([
          [_author, _u1, 'plumbing'],
          [_author, _u1, 'legal'],
          [_author, _u1, 'pets'],
          [_u2, _u1, 'legal'],
        ]),
      );
    });
  }, skip: skipReason);
}
