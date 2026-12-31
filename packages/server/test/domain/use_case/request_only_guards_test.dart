import 'dart:typed_data';

import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/domain/closure/closure_entities.dart';
import 'package:tentura_server/domain/closure/closure_outcome.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_fact_card_entity.dart';
import 'package:tentura_server/domain/entity/beacon_fact_card_outcome.dart';
import 'package:tentura_server/domain/entity/beacon_fact_room_access.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/entity/task_entity.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_system_settlement_port.dart';
import 'package:tentura_server/domain/port/beacon_fact_card_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_hierarchy_command_port.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/beacon_room_notification_context_port.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';
import 'package:tentura_server/domain/port/closure_finalizer_port.dart';
import 'package:tentura_server/domain/port/closure_receipts_port.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/image_object_gc_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/beacon_child_create_case.dart';
import 'package:tentura_server/domain/use_case/beacon_display_case.dart';
import 'package:tentura_server/domain/use_case/beacon_fact_card_case.dart';
import 'package:tentura_server/domain/use_case/capability_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/beacon_lifecycle_effects_test_support.dart';
import '../../support/beacon_not_request_matcher.dart';
import '../../support/beacon_repository_ctor_arg.dart';
import '../../support/fake_beacon_access_guard.dart';
import '../../support/fake_beacon_child_create_port.dart';
import '../../support/fake_beacon_hierarchy_repository.dart';
import '../../support/fake_user_block_repository.dart';
import '../../support/mocks/closure_repository_mock.dart';
import '../../support/mocks/pair_block_query_repository_mock.dart';
import '../../support/noop_commitment_query_case.dart';
import '../../support/recording_commitment_repository.dart';
import '../../support/test_attention_harness.dart';
import '../../support/request_success_confirmation.dart';
import '../../support/room_viewer_facts_from_stubs.dart';
import 'help_offer_case_mocks.mocks.dart';

const _beaconId = 'Bpostguard001';
const _requestId = 'Brequestgrd01';
const _authorId = 'Uauthorguard1';
const _helperId = 'Uhelperguard1';

final _now = DateTime.utc(2026);

BeaconEntity _beacon({
  required BeaconKind kind,
  String id = _beaconId,
  BeaconStatus status = BeaconStatus.open,
}) => BeaconEntity(
  id: id,
  title: kind == BeaconKind.post ? '' : 'Title',
  author: const UserEntity(id: _authorId),
  createdAt: _now,
  updatedAt: _now,
  status: status,
  kind: kind,
);

/// Beacon port that serves one fixed beacon and records any other call
/// (every write goes through `noSuchMethod`, which then throws).
class _FixedBeaconRepo extends Fake implements BeaconRepositoryPort {
  _FixedBeaconRepo(this.beacon);

  final BeaconEntity beacon;
  final unexpectedCalls = <String>[];

  @override
  Future<BeaconEntity> getBeaconById({
    required String beaconId,
    String? filterByUserId,
  }) async => beacon;

  @override
  Future<T> runInBeaconStateTransaction<T>({
    required String beaconId,
    required String userId,
    required Future<T> Function(BeaconEntity locked) fn,
  }) => fn(beacon);

  @override
  Future<int> countRecentByAuthor({
    required String userId,
    required Duration window,
  }) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls.add(invocation.memberName.toString());
    return super.noSuchMethod(invocation);
  }
}

class _EvaluatingClosureRepo extends Fake implements ClosureRepositoryPort {
  final unexpectedCalls = <String>[];

  final _epoch = ClosureEpoch(
    beaconId: _beaconId,
    epoch: 1,
    status: ClosureEpochStatus.evaluating,
    openedAt: _now,
    closesAt: _now.add(const Duration(days: 7)),
    extensionsUsed: 0,
  );

  @override
  Future<void> lockRequest(String beaconId) async {}

  @override
  Future<ClosureEpoch?> liveEpoch(String beaconId) async => _epoch;

  @override
  Future<Map<String, ClosureEpoch>> liveEpochsByBeaconIds(
    Iterable<String> beaconIds,
  ) async => {for (final id in beaconIds) id: _epoch};

  @override
  Future<ClosureEpoch?> latestEpoch(String beaconId) async => _epoch;

  @override
  Future<int> cancelledEpochCount(String beaconId) async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls.add(invocation.memberName.toString());
    return super.noSuchMethod(invocation);
  }
}

class _NoSettlement extends Fake implements AttentionSystemSettlementPort {}

class _NoReceipts extends Fake implements ClosureReceiptsPort {}

class _NoFinalizer extends Fake implements ClosureFinalizerPort {}

class _FakeImageRepo extends Fake implements ImageRepositoryPort {}

/// Counts attachment I/O: a rejected Post must not store or schedule anything.
class _RecordingImageRepo extends Fake implements ImageRepositoryPort {
  final putCalls = <String>[];

  @override
  Future<String> put({
    required String authorId,
    required Stream<Uint8List> bytes,
  }) async {
    putCalls.add(authorId);
    return 'Iimage000001';
  }
}

class _RecordingTaskRepo extends Fake implements TaskRepositoryPort {
  final scheduled = <TaskEntity>[];

  @override
  Future<String> schedule(TaskEntity task) async {
    scheduled.add(task);
    return 'Ttask0000001';
  }
}

/// A writable Post room: published, open, unexpired, with a root message,
/// and the author may use it. Records the fact writes that reach it.
class _WritablePostFactsRepo extends Fake
    implements BeaconFactCardRepositoryPort {
  final writes = <String>[];
  final pinnedVisibilities = <int>[];
  final unexpectedCalls = <String>[];

  @override
  Future<BeaconFactRoomAccess> loadRoomAccess({
    required String beaconId,
    required String userId,
  }) async => BeaconFactRoomAccess(
    beaconStatus: BeaconStatus.open.smallintValue,
    canUseRoom: true,
    canReadContent: true,
    exists: true,
    kind: BeaconKind.post.value,
    isDraft: false,
    isExpiredPost: false,
  );

  @override
  Future<BeaconFactCardEntity> pinFact({
    required String beaconId,
    required String factText,
    required int visibility,
    required String pinnedBy,
    String? sourceMessageId,
  }) async {
    writes.add('pinFact');
    pinnedVisibilities.add(visibility);
    return BeaconFactCardEntity(
      id: 'Ffact0000001',
      beaconId: beaconId,
      factText: factText,
      visibility: visibility,
      pinnedBy: pinnedBy,
      createdAt: _now,
    );
  }

  @override
  Future<FactEditOutcome> editText({
    required String factCardId,
    required String beaconId,
    required String actorUserId,
    required String newText,
    required int baseRevisionSeq,
    required Duration rateWindow,
    required int rateMax,
    required Duration quietWindow,
    String? attachmentsJson,
  }) async {
    writes.add('editText');
    return FactEditApplied(newSeq: baseRevisionSeq + 1);
  }

  @override
  Future<FactEditOutcome> restoreRevision({
    required String factCardId,
    required String beaconId,
    required String actorUserId,
    required int fromSeq,
    required int baseRevisionSeq,
    required Duration rateWindow,
    required int rateMax,
    required Duration quietWindow,
  }) async {
    writes.add('restoreRevision');
    return FactEditApplied(newSeq: baseRevisionSeq + 1);
  }

  @override
  Future<bool> remove({
    required String factCardId,
    required String beaconId,
    required String actorUserId,
  }) async {
    writes.add('remove');
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls.add(invocation.memberName.toString());
    return super.noSuchMethod(invocation);
  }
}

class _UnusedRoom extends Fake implements BeaconRoomRepositoryPort {}

class _FakeImageObjectGc extends Fake implements ImageObjectGcPort {}

class _FakeTaskRepo extends Fake implements TaskRepositoryPort {}

class _FakeNotificationContext extends Fake
    implements BeaconRoomNotificationContextPort {}

class _OpenParentCommands extends Fake implements BeaconHierarchyCommandPort {
  final unexpectedCalls = <String>[];

  @override
  Future<BeaconChildCommandRecord?> findCommand({
    required String actorUserId,
    required String clientCommandId,
  }) async => null;

  @override
  Future<void> lockBeaconRows(List<String> beaconIds) async {}

  @override
  Future<void> lockChildCommandRow({
    required String actorUserId,
    required String clientCommandId,
  }) async {}

  @override
  Future<void> lockPromotionRows({
    String? childBeaconId,
    String? sourceMessageId,
  }) async {}

  @override
  Future<bool> effectiveAdmission({
    required String beaconId,
    required String viewerId,
  }) async => true;

  @override
  Future<BeaconParentValidationRow?> loadParentValidationRow(
    String parentBeaconId,
  ) async => BeaconParentValidationRow(
    id: parentBeaconId,
    ownerId: _authorId,
    status: BeaconStatus.open,
    isPublished: true,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls.add(invocation.memberName.toString());
    return super.noSuchMethod(invocation);
  }
}

void main() {
  final env = Env(environment: Environment.test);

  late _FixedBeaconRepo beaconRepo;
  late MockHelpOfferRepositoryPort helpOfferRepo;
  late MockInboxRepositoryPort inboxRepo;
  late MockPersonCapabilityEventRepositoryPort capabilityRepo;
  late MockBeaconRoomRepositoryPort roomRepo;
  late MockCoordinationRepositoryPort coordinationRepo;
  late RecordingCommitmentRepository commitmentRepo;
  late TestAttentionHarness attention;

  setUp(() {
    beaconRepo = _FixedBeaconRepo(_beacon(kind: BeaconKind.post));
    helpOfferRepo = MockHelpOfferRepositoryPort();
    inboxRepo = MockInboxRepositoryPort();
    capabilityRepo = MockPersonCapabilityEventRepositoryPort();
    roomRepo = MockBeaconRoomRepositoryPort();
    coordinationRepo = MockCoordinationRepositoryPort();
    commitmentRepo = RecordingCommitmentRepository();
    attention = TestAttentionHarness();
  });

  group('HelpOfferCase rejects a Post', () {
    late HelpOfferCase helpOfferCase;

    setUp(() {
      helpOfferCase = HelpOfferCase(
        helpOfferRepo,
        beaconRepo,
        commitmentRepo,
        inboxRepo,
        CapabilityCase(
          capabilityRepo,
          env: env,
          logger: Logger('RequestOnlyGuardsTest'),
        ),
        FakeBeaconAccessGuard(),
        roomRepository: roomRepo,
        attentionIntents: attention.intents,
        attention: attention.transactional,
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );
    });

    test('offerHelp', () async {
      await expectLater(
        helpOfferCase.offerHelp(beaconId: _beaconId, userId: _helperId),
        throwsBeaconNotRequest,
      );

      verifyZeroInteractions(helpOfferRepo);
      verifyZeroInteractions(inboxRepo);
      expect(commitmentRepo.recordCalls, isEmpty);
      expect(attention.recorded, isEmpty);
    });

    test('setRoleLabel', () async {
      when(
        helpOfferRepo.hasActiveHelpOffer(
          beaconId: anyNamed('beaconId'),
          userId: anyNamed('userId'),
        ),
      ).thenAnswer((_) async => true);

      await expectLater(
        helpOfferCase.setRoleLabel(
          beaconId: _beaconId,
          actorUserId: _authorId,
          offerUserId: _helperId,
          roleLabel: 'Driver',
        ),
        throwsBeaconNotRequest,
      );

      verifyNever(
        helpOfferRepo.setRoleLabel(
          beaconId: anyNamed('beaconId'),
          offerUserId: anyNamed('offerUserId'),
          actorUserId: anyNamed('actorUserId'),
          roleLabel: anyNamed('roleLabel'),
        ),
      );
    });

    test('withdraw', () async {
      await expectLater(
        helpOfferCase.withdraw(
          beaconId: _beaconId,
          userId: _helperId,
          withdrawReason: 'other',
        ),
        throwsBeaconNotRequest,
      );

      verifyZeroInteractions(helpOfferRepo);
      expect(commitmentRepo.recordCalls, isEmpty);
      expect(attention.recorded, isEmpty);
    });
  });

  group('CoordinationCase rejects a Post', () {
    late CoordinationCase coordinationCase;

    setUp(() {
      coordinationCase = CoordinationCase(
        beaconRepo,
        helpOfferRepo,
        coordinationRepo,
        roomRepo,
        FakeUserBlockRepository(),
        commitmentRepo,
        noopCommitmentQueryCase(logger: Logger('RequestOnlyGuardsTest')),
        FakeBeaconHierarchyRepository(),
        attentionIntents: attention.intents,
        attention: attention.transactional,
        guard: FakeBeaconAccessGuard(),
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );
    });

    void expectNoCoordinationWrites() {
      verifyZeroInteractions(coordinationRepo);
      verifyNever(
        roomRepo.inviteOfferUserToBeaconRoom(
          beaconId: anyNamed('beaconId'),
          offerUserId: anyNamed('offerUserId'),
          authorUserId: anyNamed('authorUserId'),
        ),
      );
      verifyNever(
        roomRepo.revokeOfferUserBeaconRoomAccess(
          beaconId: anyNamed('beaconId'),
          offerUserId: anyNamed('offerUserId'),
          authorUserId: anyNamed('authorUserId'),
        ),
      );
      expect(commitmentRepo.recordCalls, isEmpty);
      expect(beaconRepo.unexpectedCalls, isEmpty);
      expect(attention.recorded, isEmpty);
    }

    test('helpOffersWithCoordination', () async {
      await expectLater(
        coordinationCase.helpOffersWithCoordination(
          beaconId: _beaconId,
          viewerId: _authorId,
        ),
        throwsBeaconNotRequest,
      );

      verifyZeroInteractions(coordinationRepo);
    });

    test('acceptHelpOffer (admission preparation)', () async {
      await expectLater(
        coordinationCase.acceptHelpOffer(
          beaconId: _beaconId,
          offerUserId: _helperId,
          actorUserId: _authorId,
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });

    test('declineHelpOffer (admission preparation)', () async {
      await expectLater(
        coordinationCase.declineHelpOffer(
          beaconId: _beaconId,
          offerUserId: _helperId,
          actorUserId: _authorId,
          reason: 'not a fit',
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });

    test('removeFromRoom (admission preparation)', () async {
      await expectLater(
        coordinationCase.removeFromRoom(
          beaconId: _beaconId,
          offerUserId: _helperId,
          actorUserId: _authorId,
          reason: 'not a fit',
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });

    test('releaseCommitment', () async {
      await expectLater(
        coordinationCase.releaseCommitment(
          beaconId: _beaconId,
          offerUserId: _helperId,
          authorUserId: _authorId,
          reason: 'done',
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });

    test('setCoordinationResponse', () async {
      await expectLater(
        coordinationCase.setCoordinationResponse(
          beaconId: _beaconId,
          offerUserId: _helperId,
          authorUserId: _authorId,
          responseType: 0,
          inviteToRoom: false,
          removeFromRoom: false,
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });

    test('setBeaconStatus', () async {
      await expectLater(
        coordinationCase.setBeaconStatus(
          beaconId: _beaconId,
          authorUserId: _authorId,
          status: BeaconStatus.enoughHelp.smallintValue,
        ),
        throwsBeaconNotRequest,
      );

      expectNoCoordinationWrites();
    });
  });

  // Contract: every public ClosureCase method that loads the beacon rejects a
  // Post — the author-checking paths (extend, closeNow, saveOutcome,
  // saveAuthorSplit, saveStory) and the paths that read the beacon on their
  // own (close, reopen, setMark, state). The vote-only methods (toggleSupport,
  // done, skip) never load the beacon, so a Post is stopped upstream of them.
  group('ClosureCase rejects a Post', () {
    late _EvaluatingClosureRepo closureRepo;
    late ClosureCase closureCase;

    setUp(() {
      closureRepo = _EvaluatingClosureRepo();
      closureCase = ClosureCase(
        unitOfWork: PassThroughMutatingUnitOfWork(),
        closureRepository: closureRepo,
        beaconRepository: beaconRepo,
        commitmentRepository: commitmentRepo,
        helpOfferRepository: helpOfferRepo,
        hierarchyRepository: FakeBeaconHierarchyRepository(),
        lifecycleEffects: buildLifecycleEffectsCase(),
        attentionSystemSettlement: _NoSettlement(),
        receipts: _NoReceipts(),
        finalizer: _NoFinalizer(),
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );
    });

    void expectNoClosureWrites() {
      expect(closureRepo.unexpectedCalls, isEmpty);
      expect(beaconRepo.unexpectedCalls, isEmpty);
      expect(commitmentRepo.recordCalls, isEmpty);
      verifyZeroInteractions(helpOfferRepo);
    }

    test('close', () async {
      await expectLater(
        closureCase.close(authorId: _authorId, beaconId: _beaconId),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('close with explicit success confirmation makes no writes', () async {
      await expectLater(
        closeRequest(
          closureCase,
          authorId: _authorId,
          beaconId: _beaconId,
          successConfirmed: true,
        ),
        throwsBeaconNotRequest,
      );
      expectNoClosureWrites();
    });

    test('extend', () async {
      await expectLater(
        closureCase.extend(authorId: _authorId, beaconId: _beaconId),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('reopen', () async {
      await expectLater(
        closureCase.reopen(authorId: _authorId, beaconId: _beaconId),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('closeNow', () async {
      await expectLater(
        closureCase.closeNow(authorId: _authorId, beaconId: _beaconId),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('saveOutcome', () async {
      await expectLater(
        closureCase.saveOutcome(
          authorId: _authorId,
          beaconId: _beaconId,
          expectedEpoch: 1,
          helperId: _helperId,
          outcome: ClosureOutcome.done,
        ),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('saveAuthorSplit', () async {
      await expectLater(
        closureCase.saveAuthorSplit(
          authorId: _authorId,
          beaconId: _beaconId,
          expectedEpoch: 1,
          split: null,
        ),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('saveStory', () async {
      await expectLater(
        closureCase.saveStory(
          authorId: _authorId,
          beaconId: _beaconId,
          expectedEpoch: 1,
          body: 'How it went',
        ),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('setMark', () async {
      await expectLater(
        closureCase.setMark(
          userId: _authorId,
          beaconId: _beaconId,
          expectedEpoch: 1,
          targetId: _helperId,
          on: true,
        ),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });

    test('state', () async {
      await expectLater(
        closureCase.state(viewerId: _authorId, beaconId: _beaconId),
        throwsBeaconNotRequest,
      );

      expectNoClosureWrites();
    });
  });

  group('BeaconCase rejects a Post', () {
    late BeaconCase beaconCase;

    setUp(() {
      beaconCase = BeaconCase(
        beaconRepo,
        _FakeImageRepo(),
        _FakeImageObjectGc(),
        _FakeTaskRepo(),
        noopCommitmentQueryCase(logger: Logger('RequestOnlyGuardsTest')),
        FakeBeaconAccessGuard(),
        FakeBeaconHierarchyRepository(),
        FakeBeaconChildCreatePort(),
        buildLifecycleEffectsCase(),
        closureRepository: const ClosureRepositoryMock(),
        attentionIntents: attention.intents,
        attention: attention.transactional,
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );
    });

    test('beaconCancel', () async {
      await expectLater(
        beaconCase.beaconCancel(beaconId: _beaconId, userId: _authorId),
        throwsBeaconNotRequest,
      );

      expect(beaconRepo.unexpectedCalls, isEmpty);
      expect(attention.recorded, isEmpty);
    });

    test('forkRequest', () async {
      await expectLater(
        beaconCase.forkRequest(sourceId: _beaconId, userId: _authorId),
        throwsBeaconNotRequest,
      );

      expect(beaconRepo.unexpectedCalls, isEmpty);
    });
  });

  // The parent's validation row says published/open/admitted; only the beacon
  // port knows the parent is a Post.
  group('BeaconChildCreateCase rejects a Post parent', () {
    test('createChild', () async {
      final commands = _OpenParentCommands();
      final childCreateCase = BeaconChildCreateCase(
        beaconRepo,
        FakeBeaconHierarchyRepository(),
        commands,
        FakeBeaconAccessGuard(),
        _FakeNotificationContext(),
        attentionIntents: attention.intents,
        attention: attention.transactional,
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );

      await expectLater(
        childCreateCase.createChild(
          actorUserId: _authorId,
          parentBeaconId: _beaconId,
          clientCommandId: 'cmd-1',
          title: 'Child',
          description: 'Child description',
          draft: true,
        ),
        // Only budding (createChildUnderPost) creates a child under a Post.
        throwsA(isA<PostChildRequiresBudException>()),
      );

      expect(commands.unexpectedCalls, isEmpty);
      expect(beaconRepo.unexpectedCalls, isEmpty);
    });
  });

  group('BeaconFactCardCase lets a writable Post room past the '
      'Request-only guard', () {
    late _WritablePostFactsRepo facts;
    late _RecordingImageRepo images;
    late _RecordingTaskRepo tasks;
    late BeaconFactCardCase factCardCase;

    setUp(() {
      facts = _WritablePostFactsRepo();
      images = _RecordingImageRepo();
      tasks = _RecordingTaskRepo();
      factCardCase = buildWithBeaconRepository<BeaconFactCardCase>(
        BeaconFactCardCase.new,
        positional: [
          facts,
          _UnusedRoom(),
          images,
          tasks,
          FakeBeaconHierarchyRepository(),
          FakeBeaconAccessGuard(),
        ],
        named: {
          #env: env,
          #logger: Logger('RequestOnlyGuardsTest'),
        },
        beaconRepository: beaconRepo,
      );
    });

    test('pin reaches the fact store, as a discussion-only fact', () async {
      final pinned = await factCardCase.pin(
        beaconId: _beaconId,
        factText: 'Fact',
        visibility: BeaconFactCardVisibilityBits.public,
        userId: _authorId,
      );

      expect(pinned['id'], 'Ffact0000001');
      expect(facts.writes, ['pinFact']);
      expect(facts.pinnedVisibilities, [BeaconFactCardVisibilityBits.room]);
    });

    test('correct reaches the fact store', () async {
      final seq = await factCardCase.correct(
        factCardId: 'Ffact0000001',
        beaconId: _beaconId,
        actorUserId: _authorId,
        newText: 'Fact',
        baseRevisionSeq: 1,
      );

      expect(seq, 2);
      expect(facts.writes, ['editText']);
    });

    test('uploadAttachment stores and hashes the image', () async {
      final json = await factCardCase.uploadAttachment(
        beaconId: _beaconId,
        actorUserId: _authorId,
        attachmentBytes: Stream.value(
          Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
        ),
        attachmentMimeType: 'image/png',
      );

      expect(json, contains('Iimage000001'));
      expect(images.putCalls, [_authorId]);
      expect(tasks.scheduled, hasLength(1));
    });

    test('restore reaches the fact store', () async {
      final seq = await factCardCase.restore(
        factCardId: 'Ffact0000001',
        beaconId: _beaconId,
        actorUserId: _authorId,
        fromSeq: 1,
        baseRevisionSeq: 2,
      );

      expect(seq, 3);
      expect(facts.writes, ['restoreRevision']);
    });

    test('remove reaches the fact store', () async {
      final removed = await factCardCase.remove(
        factCardId: 'Ffact0000001',
        beaconId: _beaconId,
        actorUserId: _authorId,
      );

      expect(removed, isTrue);
      expect(facts.writes, ['remove']);
    });

    test(
      'setVisibility is still refused: a Post has no visibility switch',
      () async {
        await expectLater(
          factCardCase.setVisibility(
            factCardId: 'Ffact0000001',
            beaconId: _beaconId,
            actorUserId: _authorId,
            visibility: 0,
          ),
          throwsBeaconNotRequest,
        );

        expect(facts.writes, isEmpty);
        expect(facts.unexpectedCalls, isEmpty);
      },
    );
  });

  group('BeaconDisplayCase.displayStatuses', () {
    late MockBeaconRepositoryPort mockBeaconRepo;
    late BeaconDisplayCase displayCase;

    setUp(() {
      mockBeaconRepo = MockBeaconRepositoryPort();
      displayCase = BeaconDisplayCase(
        helpOfferRepo,
        coordinationRepo,
        _EvaluatingClosureRepo(),
        roomRepo,
        noopCommitmentQueryCase(logger: Logger('RequestOnlyGuardsTest')),
        PairBlockQueryRepositoryMock(),
        env: env,
        logger: Logger('RequestOnlyGuardsTest'),
      );
      when(
        roomRepo.listParticipants(any),
      ).thenAnswer((_) async => const <BeaconParticipantRecord>[]);
      when(mockBeaconRepo.getBeaconById(beaconId: _beaconId)).thenAnswer(
        (_) async => _beacon(kind: BeaconKind.post),
      );
      when(mockBeaconRepo.getBeaconById(beaconId: _requestId)).thenAnswer(
        (_) async => _beacon(kind: BeaconKind.request, id: _requestId),
      );
      when(helpOfferRepo.fetchByBeaconId(any)).thenAnswer((_) async => []);
      when(
        coordinationRepo.coordinationResponseTypeByOfferUserId(any),
      ).thenAnswer((_) async => <String, int>{});
      when(
        roomRepo.isBeaconSteward(
          beaconId: anyNamed('beaconId'),
          userId: anyNamed('userId'),
        ),
      ).thenAnswer((_) async => false);
      when(
        roomRepo.findParticipant(
          beaconId: anyNamed('beaconId'),
          userId: anyNamed('userId'),
        ),
      ).thenAnswer((_) async => null);
      // The case reads every fact in one batch per list; answer the batched
      // reads from the per-Request stubs above.
      when(
        roomRepo.roomViewerFacts(any, viewerUserId: anyNamed('viewerUserId')),
      ).thenAnswer((invocation) async {
        final viewerId = invocation.namedArguments[#viewerUserId] as String;
        return {
          for (final id in invocation.positionalArguments.single as Iterable)
            id as String: await roomViewerFactsFromStubs(
              beacon: await mockBeaconRepo.getBeaconById(beaconId: id),
              viewerId: viewerId,
              isSteward: () =>
                  roomRepo.isBeaconSteward(beaconId: id, userId: viewerId),
              participant: () =>
                  roomRepo.findParticipant(beaconId: id, userId: viewerId),
            ),
        };
      });
      when(roomRepo.listParticipantsByBeaconIds(any)).thenAnswer(
        (invocation) async => {
          for (final id in invocation.positionalArguments.single as Iterable)
            id as String: await roomRepo.listParticipants(id),
        },
      );
      when(helpOfferRepo.fetchByBeaconIds(any)).thenAnswer(
        (invocation) async => {
          for (final id in invocation.positionalArguments.single as Iterable)
            id as String: await helpOfferRepo.fetchByBeaconId(id),
        },
      );
      when(
        coordinationRepo.coordinationResponseTypesByBeaconIds(any),
      ).thenAnswer(
        (invocation) async => {
          for (final id in invocation.positionalArguments.single as Iterable)
            id as String: await coordinationRepo
                .coordinationResponseTypeByOfferUserId(id),
        },
      );
    });

    test('returns no entry for a Post', () async {
      final result = await displayCase.displayStatuses(
        beaconIds: const [_beaconId],
        viewerId: _authorId,
      );

      expect(result, isEmpty);
      verifyNever(helpOfferRepo.fetchByBeaconId(any));
    });

    test('keeps the entry of a Request listed next to a Post', () async {
      final result = await displayCase.displayStatuses(
        beaconIds: const [_beaconId, _requestId],
        viewerId: _authorId,
      );

      expect(result.map((s) => s.beaconId), [_requestId]);
    });
  });
}
