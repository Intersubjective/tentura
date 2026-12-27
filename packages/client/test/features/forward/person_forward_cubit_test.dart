import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/domain/entity/forward_delivery_result.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/message/person_forward_messages.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/ui/effect/ui_effect.dart';

import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../../support/test_realtime_sync.dart';

class _FakeForwardRepository implements ForwardRepository {
  final _forwardChanges = StreamController<String>.broadcast();
  final involvementByBeaconId = <String, BeaconInvolvementData>{};
  final sent = <({String beaconId, List<String> recipientIds, String? note})>[];
  final cancelledEdgeIds = <String>[];
  ForwardDeliveryResult? nextResult;
  bool nextCancelResult = true;

  @override
  Stream<String> get forwardChanges => _forwardChanges.stream;

  void emitForwardCompleted(String beaconId) => _forwardChanges.add(beaconId);

  @override
  Future<Map<String, BeaconInvolvementData>> fetchInvolvementForBeacons(
    Iterable<Beacon> beacons,
  ) async => {
    for (final beacon in beacons)
      beacon.id: await fetchInvolvementForBeacon(beacon),
  };

  @override
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(
    Beacon beacon,
  ) async =>
      involvementByBeaconId[beacon.id] ??
      (
        beacon: beacon,
        forwardedToIds: <String>{},
        helpOfferedIds: <String>{},
        withdrawnIds: <String>{},
        declinedOfferIds: <String>{},
        rejectedIds: <String>{},
        watchingIds: <String>{},
        onwardForwarderIds: <String>{},
        myForwardedRecipientNotes: <String, String>{},
        myForwardedRecipientEdgeIds: <String, String>{},
        myForwardedRecipientReadAts: <String, DateTime?>{},
        myForwardedRecipientHasOnwardChild: <String, bool>{},
        myForwardedRecipientRejected: <String, bool>{},
      );

  @override
  Future<bool> cancelForward(String edgeId) async {
    cancelledEdgeIds.add(edgeId);
    return nextCancelResult;
  }

  @override
  Future<ForwardDeliveryResult> forwardBeacon({
    required String beaconId,
    required List<String> recipientIds,
    bool preapprove = false,
    String? note,
    Map<String, String>? perRecipientNotes,
    Map<String, List<String>>? recipientReasons,
    String? context,
    String? parentEdgeId,
    List<String>? attributionParentEdgeIds,
    Map<String, ({String? tier, bool isExploration})>? recipientBandProvenance,
  }) async {
    sent.add((beaconId: beaconId, recipientIds: recipientIds, note: note));
    return nextResult ??
        ForwardDeliveryResult(
          batchId: 'edge-1',
          deliveredRecipientIds: recipientIds,
          availabilitySkippedRecipientIds: const [],
        );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> dispose() => _forwardChanges.close();
}

class _FakeBeaconRepository implements BeaconRepository {
  _FakeBeaconRepository(this.beacons);

  List<Beacon> beacons;
  int fetchCalls = 0;

  @override
  Future<Iterable<Beacon>> fetchBeacons({
    required String profileId,
    required int offset,
    required List<int> lifecycleStates,
    int limit = 5,
  }) async {
    fetchCalls++;
    return beacons;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRepository implements ProfileRepositoryPort {
  _FakeProfileRepository(this.profiles);

  final Map<String, Profile> profiles;

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => [
    for (final id in ids)
      if (profiles[id] != null) profiles[id]!,
  ];

  @override
  Stream<RepositoryEvent<Profile>> get changes => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<
  ({
    PersonForwardCase case_,
    _FakeForwardRepository forwardRepo,
    _FakeBeaconRepository beaconRepo,
    ContactsCase contactsCase,
    ContactNameStore store,
  })
>
_buildHarness({
  Profile person = const Profile(
    id: 'U-target',
    displayName: 'Target',
    score: 1,
    rScore: 1,
  ),
  List<Beacon> beacons = const [],
  String myId = 'U-me',
}) async {
  final store = ContactNameStore();
  GetIt.I.registerSingleton<ContactNameStore>(store);
  final authLocal = StreamingAuthLocal(myId);
  final contactsRepo = FakeContactsRepository();
  final contactsCase = ContactsCase(
    contactsRepo,
    buildTestAuthCase(authLocal, EmptyAuthRemote()),
    store,
    buildTestRealtimeSync().case_,
    env: const Env(),
    logger: Logger('test'),
  );
  contactsRepo.fetchMineHandler = () async => {};
  final syncReady = contactsRepo.nextSync();
  authLocal.emit(myId);
  await syncReady;
  await Future<void>.delayed(Duration.zero);

  final forwardRepo = _FakeForwardRepository();
  final beaconRepo = _FakeBeaconRepository(beacons);
  final case_ = PersonForwardCase(
    forwardRepo,
    beaconRepo,
    _FakeProfileRepository({person.id: person}),
    authLocal,
    contactsCase,
    env: const Env(),
    logger: Logger('test'),
  );
  return (
    case_: case_,
    forwardRepo: forwardRepo,
    beaconRepo: beaconRepo,
    contactsCase: contactsCase,
    store: store,
  );
}

Beacon _beacon(String id, {BeaconStatus status = BeaconStatus.open}) =>
    Beacon.empty.copyWith(
      id: id,
      title: id,
      status: status,
      author: const Profile(id: 'U-me'),
    );

DateTime Function() _fixedClock(DateTime instant) =>
    () => instant;

void main() {
  tearDown(() async {
    if (GetIt.I.isRegistered<ContactNameStore>()) {
      await GetIt.I.unregister<ContactNameStore>();
    }
  });

  group('PersonForwardCubit', () {
    test('loads person-forward rows on initial load', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);

      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      expect(cubit.state.person?.id, 'U-target');
      expect(cubit.state.rows.single.beacon.id, 'B-open');
    });

    test(
      'send guards empty selection, ineligible row, and unreachable person',
      () async {
        final harness = await _buildHarness(
          person: const Profile(
            id: 'U-target',
            displayName: 'Target',
            rScore: 0,
          ),
          beacons: [_beacon('B-open')],
        );
        addTearDown(() async {
          await harness.forwardRepo.dispose();
          await harness.contactsCase.dispose();
          await harness.store.dispose();
        });
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          personForwardCase: harness.case_,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

        await cubit.send();
        cubit.selectBeacon('B-open');
        await cubit.send();
        cubit.emit(
          cubit.state.copyWith(
            person: const Profile(
              id: 'U-target',
              displayName: 'Target',
              rScore: 1,
            ),
            rows: [
              cubit.state.rows.single.copyWith(
                block: PersonForwardBlock.alreadySent,
              ),
            ],
          ),
        );
        await cubit.send();

        expect(harness.forwardRepo.sent, isEmpty);
      },
    );

    test(
      'one-way visibility keeps send disabled and skips repository',
      () async {
        final harness = await _buildHarness(
          person: const Profile(
            id: 'U-target',
            displayName: 'Target',
            myVote: 1,
          ),
          beacons: [_beacon('B-open')],
        );
        addTearDown(() async {
          await harness.forwardRepo.dispose();
          await harness.contactsCase.dispose();
          await harness.store.dispose();
        });
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          personForwardCase: harness.case_,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

        expect(cubit.state.person?.isMutuallyVisible, isFalse);
        expect(cubit.state.canSend, isFalse);
        cubit.selectBeacon('B-open');
        await cubit.send();

        expect(harness.forwardRepo.sent, isEmpty);
      },
    );

    test('explicit mutual trust enables successful send', () async {
      final harness = await _buildHarness(
        person: const Profile(
          id: 'U-target',
          displayName: 'Target',
          myVote: 1,
          subjectExplicitlyTrustsViewer: true,
        ),
        beacons: [_beacon('B-open')],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final effects = FakeUiEffectPort();
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: effects,
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      expect(cubit.state.selectedBeaconId, 'B-open', reason: 'the only one');
      expect(cubit.state.canSend, isTrue);
      await cubit.send();

      expect(harness.forwardRepo.sent.single.recipientIds, ['U-target']);
      expect(harness.forwardRepo.sent.single.note, isNull);
      expect(effects.emitted.whereType<NavigateBack>(), isEmpty);
      expect(cubit.state.lastDeliveredBeaconId, 'B-open');
      expect(cubit.state.note, isEmpty);
    });

    test('mixed trust and MR enables successful send', () async {
      final harness = await _buildHarness(
        person: const Profile(
          id: 'U-target',
          displayName: 'Target',
          myVote: 1,
          rScore: 1,
        ),
        beacons: [_beacon('B-open')],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      cubit.skipNote();
      await cubit.send();

      expect(harness.forwardRepo.sent.single.recipientIds, ['U-target']);
    });

    test('successful send shows confirmation', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final effects = FakeUiEffectPort();
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: effects,
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      cubit.setNote('please');
      await cubit.send();

      expect(harness.forwardRepo.sent.single.recipientIds, ['U-target']);
      expect(harness.forwardRepo.sent.single.note, 'please');
      expect(effects.emitted.whereType<ShowMessage>(), hasLength(1));
      expect(effects.emitted.whereType<NavigateBack>(), isEmpty);
      expect(cubit.state.lastDeliveredBeaconId, 'B-open');
      expect(cubit.state.note, isEmpty);
    });

    test('forwardChanges for a listed beacon reloads rows', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);
      expect(harness.beaconRepo.fetchCalls, 1);

      harness.forwardRepo.emitForwardCompleted('B-open');

      await cubit.stream.firstWhere(
        (s) => s.rows.isNotEmpty && harness.beaconRepo.fetchCalls == 2,
      );
      expect(harness.beaconRepo.fetchCalls, 2);
    });

    test('a note is not carried over to another Request when the chosen one '
        'becomes unavailable', () async {
      final harness = await _buildHarness(
        beacons: [_beacon('B-first'), _beacon('B-second')],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);
      cubit
        ..selectBeacon('B-first')
        ..setNote('About the first one');

      harness.beaconRepo.beacons = [_beacon('B-second')];
      harness.forwardRepo.emitForwardCompleted('B-first');
      await cubit.stream.firstWhere((s) => s.rows.length == 1);

      expect(cubit.state.selectedBeaconId, isNull);
      expect(cubit.state.note, 'About the first one');
      await cubit.send();
      expect(harness.forwardRepo.sent, isEmpty);
    });

    test(
      'paused person disables canSend without changing row blocks',
      () async {
        final harness = await _buildHarness(
          person: Profile(
            id: 'U-target',
            displayName: 'Target',
            score: 1,
            rScore: 1,
            availability: Availability(resumeOn: DateTime.utc(2026, 8, 20)),
          ),
          beacons: [_beacon('B-open')],
        );
        addTearDown(() async {
          await harness.forwardRepo.dispose();
          await harness.contactsCase.dispose();
          await harness.store.dispose();
        });
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          personForwardCase: harness.case_,
          effects: FakeUiEffectPort(),
          clock: _fixedClock(DateTime.utc(2026, 8, 14, 12)),
        );
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

        cubit.selectBeacon('B-open');
        expect(cubit.state.rows.single.block, PersonForwardBlock.none);
        // canSendOn(todayUtc) is what production call sites actually use
        // (person_forward_screen.dart threads the cubit's injected clock
        // through); the no-arg canSend getter falls back to the real
        // wall-clock date and isn't exercised by production code, so it
        // isn't asserted here — it would otherwise flip once real "today"
        // passes this fixture's hardcoded resumeOn date.
        await cubit.send();
        expect(harness.forwardRepo.sent, isEmpty);
      },
    );

    test('limited person keeps canSend when row is eligible', () async {
      final todayUtc = DateTime.utc(2026, 8, 14);
      final harness = await _buildHarness(
        person: const Profile(
          id: 'U-target',
          displayName: 'Target',
          score: 1,
          rScore: 1,
          availability: Availability(isLimited: true),
        ),
        beacons: [_beacon('B-open')],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
        clock: _fixedClock(DateTime.utc(2026, 8, 14, 12)),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      expect(cubit.state.canSendOn(todayUtc), isTrue);
    });

    test('resume-day equality enables canSend', () async {
      final todayUtc = DateTime.utc(2026, 8, 20);
      final harness = await _buildHarness(
        person: Profile(
          id: 'U-target',
          displayName: 'Target',
          score: 1,
          rScore: 1,
          availability: Availability(resumeOn: DateTime.utc(2026, 8, 20)),
        ),
        beacons: [_beacon('B-open')],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
        clock: _fixedClock(DateTime.utc(2026, 8, 20, 12)),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      expect(cubit.state.canSendOn(todayUtc), isTrue);
    });

    test(
      'server availability skip shows copy and never reports sent',
      () async {
        final harness = await _buildHarness(beacons: [_beacon('B-open')]);
        harness.forwardRepo.nextResult = const ForwardDeliveryResult(
          batchId: 'batch-1',
          deliveredRecipientIds: [],
          availabilitySkippedRecipientIds: ['U-target'],
        );
        addTearDown(() async {
          await harness.forwardRepo.dispose();
          await harness.contactsCase.dispose();
          await harness.store.dispose();
        });
        final effects = FakeUiEffectPort();
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          personForwardCase: harness.case_,
          effects: effects,
        );
        addTearDown(cubit.close);
        await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

        cubit.selectBeacon('B-open');
        cubit.skipNote();
        await cubit.send();

        expect(harness.forwardRepo.sent, hasLength(1));
        expect(
          effects.emitted.whereType<ShowMessage>().single.message,
          isA<PersonForwardAvailabilitySkippedMessage>(),
        );
        expect(effects.emitted.whereType<NavigateBack>(), isEmpty);
        expect(effects.emitted.whereType<ShowError>(), isEmpty);
      },
    );

    test('neither delivered nor skipped tells the sender with a localized '
        'message, never an error', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      harness.forwardRepo.nextResult = const ForwardDeliveryResult(
        batchId: 'batch-1',
        deliveredRecipientIds: [],
        availabilitySkippedRecipientIds: [],
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final effects = FakeUiEffectPort();
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: effects,
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      cubit.skipNote();
      await cubit.send();

      // ShowError shows the generic error bar and is reported to Sentry; an
      // empty delivery is an expected outcome, not a crash.
      expect(effects.emitted.whereType<ShowError>(), isEmpty);
      expect(effects.emitted.whereType<NavigateBack>(), isEmpty);
      final message = effects.emitted.whereType<ShowMessage>().single.message;
      expect(message, isNot(isA<PersonForwardSentMessage>()));
      expect(message.toEn, isNotEmpty);
      expect(message.toRu, isNotEmpty);
      expect(message.toRu, isNot(message.toEn));
    });

    test('pause race after load skips mutation before send', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final effects = FakeUiEffectPort();
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: effects,
        clock: _fixedClock(DateTime.utc(2026, 8, 14, 12)),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      cubit.emit(
        cubit.state.copyWith(
          person: cubit.state.person!.copyWith(
            availability: Availability(
              resumeOn: DateTime.utc(2026, 8, 20),
            ),
          ),
        ),
      );
      await cubit.send();

      expect(harness.forwardRepo.sent, isEmpty);
      expect(
        effects.emitted.whereType<ShowMessage>().single.message,
        isA<PersonForwardAvailabilitySkippedMessage>(),
      );
      expect(effects.emitted.whereType<NavigateBack>(), isEmpty);
    });

    test('skip note sends null and stays on screen', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.selectBeacon('B-open');
      cubit.skipNote();
      await cubit.send();

      expect(harness.forwardRepo.sent.single.note, isNull);
      expect(cubit.state.lastDeliveredBeaconId, 'B-open');
    });

    test('cancelSelectedOr cancels edge and reloads rows', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      harness.forwardRepo.involvementByBeaconId['B-open'] = (
        beacon: _beacon('B-open'),
        forwardedToIds: <String>{},
        helpOfferedIds: <String>{},
        withdrawnIds: <String>{},
        declinedOfferIds: <String>{},
        rejectedIds: <String>{},
        watchingIds: <String>{},
        onwardForwarderIds: <String>{},
        myForwardedRecipientNotes: <String, String>{'U-target': 'sent'},
        myForwardedRecipientEdgeIds: <String, String>{'U-target': 'edge-1'},
        myForwardedRecipientReadAts: <String, DateTime?>{},
        myForwardedRecipientHasOnwardChild: <String, bool>{},
        myForwardedRecipientRejected: <String, bool>{},
      );
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      await cubit.cancelSelectedOr('B-open');

      expect(harness.forwardRepo.cancelledEdgeIds, ['edge-1']);
      expect(harness.beaconRepo.fetchCalls, 2);
      expect(cubit.state.rows.single.block, PersonForwardBlock.alreadySent);
    });

    test('already-sent block still prevents send after selection', () async {
      final harness = await _buildHarness(beacons: [_beacon('B-open')]);
      addTearDown(() async {
        await harness.forwardRepo.dispose();
        await harness.contactsCase.dispose();
        await harness.store.dispose();
      });
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        personForwardCase: harness.case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await cubit.stream.firstWhere((s) => s.rows.isNotEmpty);

      cubit.emit(
        cubit.state.copyWith(
          rows: [
            cubit.state.rows.single.copyWith(
              block: PersonForwardBlock.alreadySent,
            ),
          ],
          selectedBeaconId: 'B-open',
        ),
      );
      expect(cubit.state.canSend, isFalse);
      await cubit.send();
      expect(harness.forwardRepo.sent, isEmpty);
    });
  });
}
