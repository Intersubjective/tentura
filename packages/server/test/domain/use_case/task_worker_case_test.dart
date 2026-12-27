import 'dart:async';

import 'package:image/image.dart' as img;
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/forward_edge_repository.dart';
import 'package:tentura_server/data/repository/mutating_unit_of_work.dart';
import 'package:tentura_server/data/repository/trust_ledger_repository.dart';
import 'package:tentura_server/data/service/email/email_link_builder.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/post_lock_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/notification_preference_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/port/user_availability_repository_port.dart';
import 'package:tentura_server/domain/port/verified_contact_repository_port.dart';
import 'package:tentura_server/domain/use_case/contact_resolution_sweep_case.dart';
import 'package:tentura_server/domain/use_case/email_digest_case.dart';
import 'package:tentura_server/domain/use_case/beacon_hierarchy_delivery_case.dart';
import 'package:tentura_server/domain/use_case/post_close_operation.dart';
import 'package:tentura_server/domain/use_case/post_expiry_sweep_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/domain/use_case/user_availability_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/contact_resolution_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/open_notification_identity.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';
import '../../support/recording_beacon_hierarchy_outbox.dart';
import '../../support/transaction_statement_recorder.dart';
import '../../support/test_attention_harness.dart';

Uint8List _png(int width, int height) =>
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: height)));

Env _testEnv({Duration? taskOnEmptyDelay}) => Env(
      environment: Environment.test,
      publicOrigin: 'https://t.example',
      unsubscribeSigningSecret: 'secret',
      taskOnEmptyDelay: taskOnEmptyDelay ?? Duration.zero,
    );

class _FakeTaskRepo implements TaskRepositoryPort {
  _FakeTaskRepo({this.pending});

  TaskEntity<TaskCalculateImageHashDetails>? pending;
  final completed = <String>[];
  final failed = <String>[];

  @override
  Future<T?> acquire<T extends TaskEntity>() async {
    final task = pending;
    pending = null;
    return task as T?;
  }

  @override
  Future<void> complete(String id) async => completed.add(id);

  @override
  Future<void> fail(String id) async => failed.add(id);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _FakeImageRepo implements ImageRepositoryPort {
  Uint8List bytes = _png(8, 8);
  String? updatedId;
  String? updatedBlurHash;
  int? updatedHeight;
  int? updatedWidth;

  @override
  Future<Uint8List> get({required String id}) async => bytes;

  @override
  Future<void> update({
    required String id,
    required String blurHash,
    required int height,
    required int width,
  }) async {
    updatedId = id;
    updatedBlurHash = blurHash;
    updatedHeight = height;
    updatedWidth = width;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _CountingOutbox implements NotificationOutboxRepositoryPort {
  int accountsWithPendingCalls = 0;
  int deleteSettledCalls = 0;

  @override
  Future<List<String>> accountsWithPendingEmail() async {
    accountsWithPendingCalls++;
    return const [];
  }

  @override
  Future<int> deleteSettledOlderThan(Duration age) async {
    deleteSettledCalls++;
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _NoopPrefs implements NotificationPreferenceRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _NoopContacts implements VerifiedContactRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _NoopEmail implements EmailSenderPort {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _CountingAvailabilityRepo implements UserAvailabilityRepositoryPort {
  int cleanupCalls = 0;

  @override
  Future<void> cleanupExpired(DateTime todayUtc) async {
    cleanupCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

BeaconHierarchyDeliveryCase _hierarchyDeliveryCase(
  RecordingBeaconHierarchyOutbox outbox,
) {
  final harness = TestAttentionHarness();
  return BeaconHierarchyDeliveryCase(
    outbox,
    harness.transactional,
    harness.intents,
    env: _testEnv(),
    logger: Logger('test'),
  );
}

UserAvailabilityCase _availabilityCase(_CountingAvailabilityRepo repo) =>
    UserAvailabilityCase(
      repo,
      env: _testEnv(),
      logger: Logger('test'),
    );

EmailDigestCase _digestCase(_CountingOutbox outbox) => EmailDigestCase(
      _NoopPrefs(),
      outbox,
      _NoopContacts(),
      _NoopEmail(),
      EmailLinkBuilder(_testEnv()),
      _testEnv(),
      Logger('test'),
      identity: const OpenNotificationIdentity(),
    );

TaskWorkerCase _worker({
  required TaskRepositoryPort tasks,
  required ImageRepositoryPort images,
  required EmailDigestCase digest,
  required NotificationOutboxRepositoryPort outbox,
  UserAvailabilityCase? userAvailabilityCase,
  BeaconHierarchyDeliveryCase? beaconHierarchyDelivery,
  ContactResolutionSweepCase? contactResolutionSweep,
  PostExpirySweepCase? postExpirySweep,
  Env? env,
}) =>
    TaskWorkerCase(
      images,
      tasks,
      digest,
      outbox,
      userAvailabilityCase: userAvailabilityCase,
      beaconHierarchyDelivery: beaconHierarchyDelivery,
      contactResolutionSweep: contactResolutionSweep,
      postExpirySweep: postExpirySweep,
      env: env ?? _testEnv(),
      logger: Logger('test'),
    );

Future<void> _runBriefly(TaskWorkerCase worker) async {
  unawaited(worker.run());
  await Future<void>.delayed(const Duration(milliseconds: 30));
  await worker.dispose();
}

void main() {
  group('TaskWorkerCase.processImage', () {
    test('square image uses max components on both axes', () {
      final result = TaskWorkerCase.processImage(_png(10, 10));
      expect(result.width, 10);
      expect(result.height, 10);
      expect(result.hash, isNotEmpty);
    });

    test('portrait image uses min x and max y components', () {
      final square = TaskWorkerCase.processImage(_png(10, 10));
      final portrait = TaskWorkerCase.processImage(_png(6, 12));
      expect(portrait.width, 6);
      expect(portrait.height, 12);
      expect(portrait.hash, isNot(isEmpty));
      expect(portrait.hash, isNot(square.hash));
    });

    test('landscape image uses max x and min y components', () {
      final square = TaskWorkerCase.processImage(_png(10, 10));
      final landscape = TaskWorkerCase.processImage(_png(12, 6));
      expect(landscape.width, 12);
      expect(landscape.height, 6);
      expect(landscape.hash, isNot(square.hash));
    });

    test('invalid bytes throw when image cannot be decoded', () {
      expect(
        () => TaskWorkerCase.processImage(Uint8List(64)),
        throwsA(isA<Object>()),
      );
    });
  });

  group('TaskWorkerCase.run smoke', () {
    test('processes calculate-image-hash task and updates image metadata', () async {
      final tasks = _FakeTaskRepo(
        pending: const TaskEntity<TaskCalculateImageHashDetails>(
          id: 'task-1',
          details: TaskCalculateImageHashDetails(imageId: 'img-1'),
        ),
      );
      final images = _FakeImageRepo();
      final outbox = _CountingOutbox();
      final worker = _worker(
        tasks: tasks,
        images: images,
        digest: _digestCase(outbox),
        outbox: outbox,
      );

      await _runBriefly(worker);

      expect(tasks.completed, ['task-1']);
      expect(tasks.failed, isEmpty);
      expect(images.updatedId, 'img-1');
      expect(images.updatedBlurHash, isNotEmpty);
      expect(images.updatedHeight, 8);
      expect(images.updatedWidth, 8);
    }, tags: ['timing']);

    test('marks task failed when image bytes cannot be decoded', () async {
      final tasks = _FakeTaskRepo(
        pending: const TaskEntity<TaskCalculateImageHashDetails>(
          id: 'task-bad',
          details: TaskCalculateImageHashDetails(imageId: 'img-bad'),
        ),
      );
      final images = _FakeImageRepo()..bytes = Uint8List.fromList([0, 1, 2]);
      final outbox = _CountingOutbox();
      final worker = _worker(
        tasks: tasks,
        images: images,
        digest: _digestCase(outbox),
        outbox: outbox,
      );

      await _runBriefly(worker);

      expect(tasks.failed, ['task-bad']);
      expect(tasks.completed, isEmpty);
      expect(images.updatedId, isNull);
    }, tags: ['timing']);

    test('throttles digest and retention sweeps within their windows', () async {
      final outbox = _CountingOutbox();
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(outbox),
        outbox: outbox,
      );

      await _runBriefly(worker);

      expect(outbox.accountsWithPendingCalls, 1);
      expect(outbox.deleteSettledCalls, 1);
    }, tags: ['timing']);

    test('throttles availability cleanup to once per worker burst', () async {
      final availabilityRepo = _CountingAvailabilityRepo();
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(_CountingOutbox()),
        outbox: _CountingOutbox(),
        userAvailabilityCase: _availabilityCase(availabilityRepo),
      );

      await _runBriefly(worker);

      expect(availabilityRepo.cleanupCalls, 1);
    }, tags: ['timing']);

    test('invokes hierarchy delivery sweep at attention-delivery cadence', () async {
      final hierarchyOutbox = RecordingBeaconHierarchyOutbox();
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(_CountingOutbox()),
        outbox: _CountingOutbox(),
        beaconHierarchyDelivery: _hierarchyDeliveryCase(hierarchyOutbox),
      );

      await _runBriefly(worker);

      expect(hierarchyOutbox.claimDueCalls, 1);
    }, tags: ['timing']);

    test('dispose stops the worker loop', () async {
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(_CountingOutbox()),
        outbox: _CountingOutbox(),
      );

      final runFuture = worker.run();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await worker.dispose();
      await expectLater(runFuture, completes);
    });
  });

  group('TaskWorkerCase contact resolution sweep cadence', () {
    /// Worker over an empty contact backlog; returns the claim queries seen.
    Future<int> claimsWithin({required Duration interval}) async {
      final claims = <String>[];
      final recorder = TransactionStatementRecorder(
        select: (sql, arguments) {
          if (isContactClaim(sql)) {
            claims.add(sql);
          }
          return [];
        },
      );
      final database = TenturaDb.forTest(database: recorder);
      addTearDown(database.close);
      final env = Env(
        environment: Environment.test,
        printEnv: false,
        taskOnEmptyDelay: Duration.zero,
        contactResolutionSweepInterval: interval,
      );
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(_CountingOutbox()),
        outbox: _CountingOutbox(),
        contactResolutionSweep: buildContactResolutionSweep(
          unitOfWork: MutatingUnitOfWork(database),
          forwardEdgeRepository: ForwardEdgeRepository(database),
          trustLedger: TrustLedgerRepository(database),
          env: env,
          logger: Logger('test'),
        ),
        env: env,
      );

      unawaited(worker.run());
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await worker.dispose();
      return claims.length;
    }

    test('sweeps again after the configured interval, not once an hour',
        () async {
      expect(
        await claimsWithin(interval: const Duration(milliseconds: 10)),
        greaterThanOrEqualTo(3),
      );
    }, tags: ['timing']);

    test('a long configured interval keeps the sweep to one run per burst',
        () async {
      expect(await claimsWithin(interval: const Duration(hours: 1)), 1);
    }, tags: ['timing']);
  });

  group('TaskWorkerCase quiet forwards', () {
    test('the running worker ends a quiet whose 14 days are over and hints its '
        'viewer, though nobody does anything', () async {
      final target = DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_TASK_WORKER_QUIET_TEST_DB',
        defaultNamePrefix: 'tentura_test_worker_quiet',
      );
      if (await pgSkipReason(target) case final reason?) {
        markTestSkipped(reason);
        return;
      }
      final app = await QuietForwardsHarness.start(target);
      addTearDown(app.stop);
      await app.reset();
      for (var i = 0; i < 3; i++) {
        await app.remove(await app.forward());
      }
      await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
      // The first round on a new database also publishes the trust graph, which
      // is announced to everybody. Nothing is due for the quiet yet.
      await app.runScheduledWork();
      expect((await app.state()).quiets, hasLength(1));
      await app.pass(const Duration(days: 14), itemsStayNew: true);
      final due = await storedQuietForwards(app.db);
      final hints = await app.listen();
      addTearDown(hints.stop);

      final sent = await hints.during(() async {
        final worker = await getIt.getAsync<TaskWorkerCase>();
        unawaited(worker.run());
        final giveUp = DateTime.now().add(const Duration(seconds: 20));
        while ('${await storedQuietForwards(app.db)}' == '$due' &&
            DateTime.now().isBefore(giveUp)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await worker.dispose();
      });

      expect((await app.state()).quiets, isEmpty);
      expect(sent.map(hintedAccounts), [
        [quietViewer],
      ]);
    }, tags: ['pg']);
  });

  group('TaskWorkerCase post expiry sweep cadence', () {
    test('runs the expiry sweep on the first tick, then again only after '
        '30 seconds', () async {
      final beacons = _CountingBeaconRepo();
      final env = _testEnv(taskOnEmptyDelay: const Duration(milliseconds: 50));
      final worker = _worker(
        tasks: _FakeTaskRepo(),
        images: _FakeImageRepo(),
        digest: _digestCase(_CountingOutbox()),
        outbox: _CountingOutbox(),
        postExpirySweep: PostExpirySweepCase(
          unitOfWork: _PassThroughUnitOfWork(),
          beaconRepository: beacons,
          postLock: _NoopPostLock(),
          postClose: PostCloseOperation(beacons),
          env: env,
          logger: Logger('test'),
        ),
        env: env,
      );

      final clock = Stopwatch()..start();
      Future<void> waitUntil(int seconds) => Future<void>.delayed(
        Duration(seconds: seconds) - clock.elapsed,
      );

      unawaited(worker.run());
      await waitUntil(1);
      expect(beacons.sweepRuns, 1, reason: 'the first tick sweeps at once');

      // Ticks keep coming every 50 ms; only the throttle spaces the sweeps.
      await waitUntil(25);
      expect(beacons.sweepRuns, 1, reason: 'still inside the 30 s throttle');

      await waitUntil(35);
      await worker.dispose();
      expect(beacons.sweepRuns, 2, reason: 'the throttle elapsed at ~30 s');
    }, timeout: const Timeout(Duration(seconds: 90)), tags: ['timing']);
  });
}

class _CountingBeaconRepo implements BeaconRepositoryPort {
  /// How many times the sweep asked for its candidate Posts.
  int sweepRuns = 0;

  @override
  Future<List<String>> postExpiryDueIds({int limit = 100}) async {
    sweepRuns++;
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

class _PassThroughUnitOfWork implements MutatingUnitOfWorkPort {
  @override
  Future<T> run<T>({
    required Future<T> Function() action,
    String? actorUserId,
  }) => action();
}

class _NoopPostLock implements PostLockPort {
  @override
  Future<void> lockForPostDelivery(
    String beaconId, {
    required String senderId,
  }) async => throw StateError('Expiry must take the hierarchy lock');

  @override
  Future<void> lockForPostMutation(String beaconId) async {}
}
