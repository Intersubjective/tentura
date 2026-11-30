@Tags(['pg'])
library;

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/attention_dispatch_repository.dart';
import 'package:tentura_server/data/repository/beacon_hierarchy_outbox_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/user_erasure_repository.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_lifecycle_effects_case.dart';
import 'package:tentura_server/domain/use_case/transactional_attention_case.dart';
import 'package:tentura_server/domain/use_case/user_erasure_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/post_publish_pg_support.dart';
import '../../support/user_erasure_test_stack.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_REQUEST_TIMING_ERASURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_request_timing_erasure',
  );
  final pgSkip = await pgSkipReason(target);
  if (pgSkip != null) {
    test('Postgres unavailable', () {}, skip: pgSkip);
    return;
  }

  group('Account erasure scrubs Request timing', () {
    late DisposablePgWriterSession session;
    late Connection writer;
    late TenturaDb database;
    late BeaconCase beacons;
    late UserErasureCase erasure;

    final future = DateTime.timestamp().add(const Duration(days: 10));
    final deadline = DateTime.utc(future.year, future.month, future.day);
    final end = deadline.add(const Duration(hours: 18));

    setUpAll(() async {
      session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      database = openDisposablePgDatabase(target);
      final env = Env(environment: Environment.test);
      final logger = Logger('RequestTimingAccountErasurePgTest');
      beacons = PostPublishHarness.build(database, env).beacons;
      erasure = buildUserErasureTestStack(
        db: database,
        userRepository: buildDefaultUserRepository(database),
        lifecycleEffects: BeaconLifecycleEffectsCase(
          BeaconHierarchyOutboxRepository(database),
          env: env,
          logger: logger,
        ),
        attention: TransactionalAttentionCase(
          MutatingUnitOfWork(database),
          AttentionDispatchRepository(database, logger),
        ),
        logger: logger,
      ).erasureCase;
    });

    tearDownAll(() async {
      await tearDownDisposablePgWriter(session: session, drift: database);
    });

    Future<String> createAuthor(int slot) async {
      final id = 'Utimingerase00$slot';
      await writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': pgTestPublicKey('timingerase', slot)},
      );
      return id;
    }

    Future<String> publishRequest(
      String author, {
      DateTime? startAt,
      DateTime? endAt,
      DateTime? deadlineDate,
    }) async {
      final request = await beacons.create(
        userId: author,
        title: 'Collect community garden supplies',
        description: 'Help collect and sort supplies for the next workday.',
        startAt: startAt,
        endAt: endAt,
        deadlineDate: deadlineDate,
      );
      expect(request.status, BeaconStatus.open);
      expect(request.startAt, startAt);
      expect(request.endAt, endAt);
      expect(request.deadlineDate, deadlineDate);
      return request.id;
    }

    Future<void> expectAuthorRemoved(String author) async {
      final users = await writer.execute(
        Sql.named('SELECT id FROM public."user" WHERE id = @id'),
        parameters: {'id': author},
      );
      expect(users, isEmpty);
    }

    Future<void> expectRequestScrubbed(String request) async {
      final rows = await writer.execute(
        Sql.named('''
SELECT status, title, description, deadline_date, start_at, end_at
FROM public.beacon WHERE id = @id
'''),
        parameters: {'id': request},
      );
      expect(rows, hasLength(1), reason: 'Request $request must be retained');
      expect(rows.single.toList(), [
        BeaconStatus.deleted.smallintValue,
        UserErasureScrubPlaceholders.title,
        UserErasureScrubPlaceholders.description,
        null,
        null,
        null,
      ]);
    }

    test(
      'erases the author and scrubs a published calendar deadline',
      () async {
        final author = await createAuthor(1);
        final request = await publishRequest(
          author,
          endAt: end,
          deadlineDate: deadline,
        );

        expect(await erasure.deleteById(id: author), isTrue);

        await expectAuthorRemoved(author);
        await expectRequestScrubbed(request);
        final constraint = await writer.execute('''
SELECT convalidated FROM pg_constraint
WHERE conrelid = 'public.beacon'::regclass
  AND conname = 'beacon_deadline_date_shape_ck' AND contype = 'c'
''');
        expect(constraint.single.single, isTrue);
      },
    );

    test(
      'scrubs the calendar deadline of an already deleted Request',
      () async {
        final author = await createAuthor(2);
        final request = await publishRequest(
          author,
          endAt: end,
          deadlineDate: deadline,
        );
        expect(
          await beacons.deleteById(beaconId: request, userId: author),
          isTrue,
        );
        final before = await writer.execute(
          Sql.named('''
SELECT status, deadline_date IS NOT NULL, end_at IS NOT NULL
FROM public.beacon WHERE id = @id
'''),
          parameters: {'id': request},
        );
        expect(before.single.toList(), [
          BeaconStatus.deleted.smallintValue,
          true,
          true,
        ]);

        expect(await erasure.deleteById(id: author), isTrue);

        await expectAuthorRemoved(author);
        await expectRequestScrubbed(request);
      },
    );

    test(
      'erases the author and scrubs deadline, event, and unscheduled Requests',
      () async {
        final author = await createAuthor(3);
        final unscheduled = await publishRequest(author);
        final event = await publishRequest(
          author,
          startAt: deadline,
          endAt: end,
        );
        final withDeadline = await publishRequest(
          author,
          endAt: end,
          deadlineDate: deadline,
        );

        expect(await erasure.deleteById(id: author), isTrue);

        await expectAuthorRemoved(author);
        await expectRequestScrubbed(unscheduled);
        await expectRequestScrubbed(event);
        await expectRequestScrubbed(withDeadline);
      },
    );
  });
}
