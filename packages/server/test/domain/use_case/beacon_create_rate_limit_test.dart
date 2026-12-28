import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:test/test.dart';

import '../../support/fake_beacon_hierarchy_repository.dart';
import '../../support/fake_beacon_child_create_port.dart';
import '../../support/beacon_lifecycle_effects_test_support.dart';

import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/image_object_gc_port.dart';
import 'package:tentura_server/domain/port/image_repository_port.dart';
import 'package:tentura_server/domain/port/request_change_log_port.dart';
import 'package:tentura_server/domain/port/task_repository_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/fake_beacon_access_guard.dart';
import '../../support/mocks/closure_repository_mock.dart';
import '../../support/noop_commitment_query_case.dart';
import '../../support/test_attention_harness.dart';

class _StubBeaconRepo extends Fake implements BeaconRepositoryPort {
  int recentCount = 0;
  int createBeaconCalls = 0;
  int updateBeaconCalls = 0;
  int updateDraftBeaconCalls = 0;
  String? lastAddressLabel;

  @override
  Future<int> countRecentByAuthor({
    required String userId,
    required Duration window,
  }) async => recentCount;

  @override
  Future<BeaconEntity> createBeacon({
    required String authorId,
    required String title,
    String? description,
    String? context,
    List<String>? imageIds,
    double? latitude,
    double? longitude,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    Set<String>? tags,
    Set<String>? needs,
    int ticker = 0,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? coverImageId,
    BeaconCoverSource coverSource = BeaconCoverSource.photo,
    BeaconStatus? status,
    String? addressLabel,
    String? lineageParentBeaconId,
    String? lineageRootBeaconId,
    bool? isDiscoverable,
    BeaconKind kind = BeaconKind.request,
    BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
    String? clientOpId,
  }) async {
    createBeaconCalls++;
    lastAddressLabel = addressLabel;
    return BeaconEntity(
      id: 'Bnew',
      title: title,
      author: UserEntity(id: authorId),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      status: status ?? BeaconStatus.open,
      addressLabel: addressLabel,
    );
  }

  @override
  Future<BeaconEntity> getBeaconById({
    required String beaconId,
    String? filterByUserId,
  }) async => BeaconEntity(
    id: beaconId,
    title: 'Existing',
    author: UserEntity(id: filterByUserId ?? 'Uauth'),
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  @override
  Future<T> runInBeaconStateTransaction<T>({
    required String beaconId,
    required String userId,
    required Future<T> Function(BeaconEntity locked) fn,
  }) async => fn(await getBeaconById(beaconId: beaconId));

  @override
  Future<BeaconEntity> updateBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) async {
    updateBeaconCalls++;
    lastAddressLabel = addressLabel;
    return BeaconEntity(
      id: beaconId,
      title: title,
      author: UserEntity(id: userId),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      addressLabel: addressLabel,
    );
  }

  @override
  Future<BeaconEntity> updateDraftBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) async {
    updateDraftBeaconCalls++;
    lastAddressLabel = addressLabel;
    return BeaconEntity(
      id: beaconId,
      title: title,
      author: UserEntity(id: userId),
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      status: BeaconStatus.draft,
      addressLabel: addressLabel,
    );
  }
}

class _FakeImageRepo extends Fake implements ImageRepositoryPort {}

class _FakeImageObjectGc extends Fake implements ImageObjectGcPort {}

class _FakeTaskRepo extends Fake implements TaskRepositoryPort {}

class _RecordingChangeLog implements RequestChangeLogPort {
  final edits = <Map<String, String>>[];

  @override
  Future<void> recordEdit({
    required String beaconId,
    required String actorId,
    required String field,
    required String from,
    required String to,
  }) async => edits.add({
    'beaconId': beaconId,
    'actorId': actorId,
    'field': field,
    'from': from,
    'to': to,
  });

  @override
  Future<void> recordScheduleChange({
    required String beaconId,
    required String actorId,
    required DateTime? startAt,
    required DateTime? endAt,
    required DateTime? deadlineDate,
  }) async => edits.add({
    'beaconId': beaconId,
    'actorId': actorId,
    'field': 'schedule',
  });
}

void main() {
  late _StubBeaconRepo beaconRepo;
  late BeaconCase case_;

  BeaconCase build(Env env, {RequestChangeLogPort? changeLog}) {
    final attention = TestAttentionHarness();
    return BeaconCase(
      beaconRepo,
      _FakeImageRepo(),
      _FakeImageObjectGc(),
      _FakeTaskRepo(),
      noopCommitmentQueryCase(),
      FakeBeaconAccessGuard(),
      FakeBeaconHierarchyRepository(),
      FakeBeaconChildCreatePort(),
      buildLifecycleEffectsCase(),
      closureRepository: const ClosureRepositoryMock(),
      attentionIntents: attention.intents,
      attention: attention.transactional,
      changeLog: changeLog,
      env: env,
      logger: Logger('BeaconCreateRateLimitTest'),
    );
  }

  setUp(() {
    beaconRepo = _StubBeaconRepo();
  });

  test('create throws RateLimitedException at the per-user cap', () async {
    final env = Env(
      environment: Environment.test,
      beaconCreateMaxPerUser: 3,
    );
    case_ = build(env);
    beaconRepo.recentCount = 3;

    await expectLater(
      case_.create(
        userId: 'Uauth',
        title: 'Spam beacon',
        description: 'A description that is long enough.',
      ),
      throwsA(isA<RateLimitedException>()),
    );
    expect(beaconRepo.createBeaconCalls, 0);
  });

  test('create succeeds while under the per-user cap', () async {
    final env = Env(
      environment: Environment.test,
      beaconCreateMaxPerUser: 3,
    );
    case_ = build(env);
    beaconRepo.recentCount = 2;

    final beacon = await case_.create(
      userId: 'Uauth',
      title: 'Legit beacon',
      description: 'A description that is long enough.',
    );

    expect(beacon.id, 'Bnew');
    expect(beaconRepo.createBeaconCalls, 1);
  });

  test(
    'create passes the authoring-time address label to persistence',
    () async {
      final env = Env(
        environment: Environment.test,
        beaconCreateMaxPerUser: 3,
      );
      case_ = build(env);

      final beacon = await case_.create(
        userId: 'Uauth',
        title: 'Pickup request',
        description: 'A description that is long enough.',
        addressLabel: 'Museumplein 6, Amsterdam',
      );

      expect(beacon.addressLabel, 'Museumplein 6, Amsterdam');
      expect(beaconRepo.lastAddressLabel, 'Museumplein 6, Amsterdam');
    },
  );

  test('update passes the address label to persistence', () async {
    final env = Env(
      environment: Environment.test,
      beaconCreateMaxPerUser: 3,
    );
    case_ = build(env);

    final beacon = await case_.update(
      userId: 'Uauth',
      beaconId: 'B1',
      title: 'Pickup request',
      description: 'A description that is long enough.',
      addressLabel: '  Museumplein 6, Amsterdam  ',
    );

    expect(beacon.addressLabel, 'Museumplein 6, Amsterdam');
    expect(beaconRepo.lastAddressLabel, 'Museumplein 6, Amsterdam');
    expect(beaconRepo.updateBeaconCalls, 1);
  });

  // #528: a renamed Request says so in its discussion.
  test('update records a title change for the room', () async {
    final changeLog = _RecordingChangeLog();
    case_ = build(
      Env(environment: Environment.test, beaconCreateMaxPerUser: 3),
      changeLog: changeLog,
    );

    await case_.update(
      userId: 'Uauth',
      beaconId: 'B1',
      title: 'Moving day, Saturday',
      description: 'A description that is long enough.',
    );

    expect(changeLog.edits, [
      {
        'beaconId': 'B1',
        'actorId': 'Uauth',
        'field': 'title',
        'from': 'Existing',
        'to': 'Moving day, Saturday',
      },
    ]);
  });

  test('updateDraft passes the address label to persistence', () async {
    final env = Env(
      environment: Environment.test,
      beaconCreateMaxPerUser: 3,
    );
    case_ = build(env);

    final beacon = await case_.updateDraft(
      userId: 'Uauth',
      beaconId: 'Bdraft',
      title: 'Draft pickup request',
      description: 'A description that is long enough.',
      addressLabel: '  Prinsengracht 263, Amsterdam  ',
    );

    expect(beacon.addressLabel, 'Prinsengracht 263, Amsterdam');
    expect(beaconRepo.lastAddressLabel, 'Prinsengracht 263, Amsterdam');
    expect(beaconRepo.updateDraftBeaconCalls, 1);
  });
}
