import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';

import 'package:tentura/domain/capability/person_capability_cues.dart';
import 'package:tentura/domain/capability/tag_projection.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/model/person_action_policy.dart';

import '../../support/fake_person_shared_context_port.dart';
import '../../support/profile_reach_wire.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../block/support/controllable_block_case.dart';
import '../contacts/contacts_case_test.dart';

void main() {
  group('Profile view realtime orchestration', () {
    late _ProfileViewHarness harness;

    setUp(() => harness = _ProfileViewHarness());

    tearDown(() => harness.dispose());

    test(
      'loads the contact overlay and capability cues',
      () async {
        harness
          ..contactStore.set('U-target', 'Private name')
          ..profiles.result = _profile(displayName: 'Public name')
          ..capabilities.cues = const PersonCapabilityCues(
            privateLabels: ['translation'],
          )
          ..start();
        await harness.waitFor(
          () => harness.cubit.state.profile.displayName.isNotEmpty,
        );

        expect(harness.cubit.state.profile.shownName, 'Private name');
        expect(harness.cubit.state.cues.privateLabels, ['translation']);
      },
    );

    test(
      'delivered relationship invalidation silently replaces profile',
      () async {
        harness
          ..profiles.result = _profile()
          ..start();
        await harness.waitFor(() => harness.profiles.fetchCalls == 1);
        final effects = harness.effects.emitted.length;

        harness.profiles.result = _profile(myVote: 1);
        harness.realtimePort.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.relationship,
            aggregateId: 'U-coalesced-batch-representative',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        await harness.waitFor(() => harness.cubit.state.profile.myVote == 1);

        expect(harness.effects.emitted, hasLength(effects));
      },
    );

    test(
      'unrelated profile invalidation is ignored',
      () => _inFakeTime((async, harness) {
        harness.start();
        async.flushMicrotasks();
        expect(harness.profiles.fetchCalls, 1);

        harness.realtimePort.emitChange(
          const RealtimeEntityChange(
            kind: RealtimeEntityKind.profile,
            aggregateId: 'U-other',
            operation: RealtimeOperation.update,
            source: RealtimeChangeSource.serverInvalidation,
          ),
        );
        async.elapse(_pastRefreshDebounce);

        expect(harness.profiles.fetchCalls, 1);
      }),
    );

    test('contact and catch-up changes converge the open profile', () async {
      harness.start();
      await harness.waitFor(() => harness.profiles.fetchCalls == 1);

      harness.contactStore.set('U-target', 'Renamed elsewhere');
      await harness.waitFor(
        () => harness.cubit.state.profile.contactName == 'Renamed elsewhere',
      );
      final afterContact = harness.profiles.fetchCalls;

      harness.profiles.result = _profile(displayName: 'Updated public name');
      harness.realtimePort.emitCatchUp();
      await harness.waitFor(
        () => harness.cubit.state.profile.displayName == 'Updated public name',
      );

      expect(harness.profiles.fetchCalls, greaterThan(afterContact));
    });

    // B056: a refetch after a block used to be the only reaction, and its
    // failure (the server hides a blocked person) kept the full profile with
    // trust and request actions. The block now switches the screen to the
    // blocked state directly; a refetch could only undo that.
    test(
      'block change switches the open profile to the blocked state',
      () => _inFakeTime((async, harness) {
        harness.start();
        async.flushMicrotasks();
        expect(harness.profiles.fetchCalls, 1);
        final afterBootstrap = harness.profiles.fetchCalls;

        harness.blockCase.emitBlock(objectId: 'U-target');
        async.flushMicrotasks();
        expect(harness.cubit.state.isBlockedFallback, isTrue);
        async.elapse(_pastRefreshDebounce);

        expect(harness.cubit.state.blockedProfile?.id, 'U-target');
        expect(harness.profiles.fetchCalls, afterBootstrap);
      }),
    );

    test(
      'unrelated block change does not refetch the open profile',
      () => _inFakeTime((async, harness) {
        harness.start();
        async.flushMicrotasks();
        expect(harness.profiles.fetchCalls, 1);

        harness.blockCase.emitBlock(objectId: 'U-other');
        async.elapse(_pastRefreshDebounce);

        expect(harness.profiles.fetchCalls, 1);
      }),
    );

    test('stale completion cannot replace a newer snapshot', () async {
      harness.start();
      await harness.waitFor(() => harness.profiles.fetchCalls == 1);
      final stale = Completer<Profile>();
      final fresh = Completer<Profile>();
      harness.profiles.pending.addAll([stale, fresh]);

      final staleFetch = harness.cubit.fetch(showLoading: false);
      final freshFetch = harness.cubit.fetch(showLoading: false);
      await harness.waitFor(() => harness.profiles.pending.isEmpty);
      fresh.complete(_profile(displayName: 'Fresh'));
      await freshFetch;
      stale.complete(_profile(displayName: 'Stale'));
      await staleFetch;

      expect(harness.cubit.state.profile.displayName, 'Fresh');
    });

    test(
      'background failure retains usable state without an effect',
      () => _inFakeTime((async, harness) {
        harness
          ..profiles.result = _profile(displayName: 'Stable')
          ..start();
        async.flushMicrotasks();
        expect(harness.cubit.state.profile.displayName, 'Stable');
        harness.profiles.error = StateError('offline');

        harness.realtimePort.emitCatchUp();
        async.elapse(_pastRefreshDebounce);
        expect(harness.profiles.fetchCalls, greaterThanOrEqualTo(2));
        async.elapse(_pastRefreshDebounce);

        expect(harness.cubit.state.profile.displayName, 'Stable');
        expect(harness.cubit.state.loadError, isNull);
        expect(harness.effects.emitted, isEmpty);
      }),
    );

    test(
      'friend mutations refetch authoritative profile and keep overlay',
      () async {
        harness
          ..contactStore.set('U-target', 'Private name')
          ..profiles.result = _profile(displayName: 'Public', myVote: 0)
          ..profiles.refetchResult = _profile(displayName: 'Public', myVote: 1)
          ..start();
        await harness.waitFor(() => harness.profiles.fetchCalls == 1);

        await harness.cubit.addFriend();
        expect(harness.likes.amounts, [1]);
        expect(harness.profiles.fetchCalls, greaterThan(1));
        expect(harness.cubit.state.profile.myVote, 1);
        expect(harness.cubit.state.profile.shownName, 'Private name');
        harness.profiles.refetchResult = _profile(
          displayName: 'Public',
          myVote: 0,
        );
        await harness.cubit.removeFriend();

        expect(harness.likes.amounts, [1, 0]);
        expect(harness.cubit.state.profile.myVote, 0);
      },
    );

    test(
      'untrust reconciles stale forward MeritRank on the reach line',
      () async {
        harness
          ..profiles.result = _profile(
            myVote: 1,
            subjectExplicitlyTrustsViewer: true,
            rScore: 1,
          )
          ..profiles.refetchResult = _profile(
            subjectExplicitlyTrustsViewer: true,
            rScore: 1,
            score: 1,
          )
          ..start(autoFetch: false);
        harness.cubit.emit(
          ProfileViewState(
            profile: _profile(
              myVote: 1,
              subjectExplicitlyTrustsViewer: true,
              rScore: 1,
              score: 1,
            ),
          ),
        );

        await harness.cubit.removeFriend();

        final policy = PersonActionPolicy.from(
          harness.cubit.state.profile,
          isSelf: false,
          isBlocked: false,
        );
        expect(policy.visibilityState, PersonVisibilityState.subjectOnly);
      },
    );

    test(
      'trust set elsewhere replaces an open profile’s pending withdrawal',
      () => _inFakeTime((async, harness) {
        final trusted = _profile(myVote: 1, score: 1, rScore: 1);
        final stale = trusted.copyWith(myVote: 0);
        harness
          ..profiles.result = trusted
          ..profiles.refetchResult = stale
          ..start();
        async.flushMicrotasks();
        unawaited(harness.cubit.removeFriend());
        async.flushMicrotasks();

        harness.profiles.result = stale;
        harness.realtimePort.emitCatchUp();
        async.elapse(_pastRefreshDebounce);
        expect(harness.cubit.state.profile.viewerCanSeeSubject, isFalse);

        // The score has not changed but another session has vouched again.
        harness.profiles.result = trusted;
        harness.realtimePort.emitCatchUp();
        async.elapse(_pastRefreshDebounce);
        expect(
          harness.cubit.state.profile.viewerExplicitlyTrustsSubject,
          isTrue,
        );
        expect(harness.cubit.state.profile.isMutuallyVisible, isTrue);
      }),
    );

    test(
      'an external withdrawal supersedes an unconfirmed unblock restoration',
      () => _inFakeTime((async, harness) {
        harness
          ..profiles.result = _profile(myVote: 1, score: 1)
          ..start();
        async.flushMicrotasks();
        harness.blockCase.emitBlock(objectId: 'U-target');
        async.flushMicrotasks();
        expect(harness.cubit.state.isBlockedFallback, isTrue);

        // An external withdrawal before we observe convergence is represented
        // by the same no-vote snapshot as the lagging unblock read.
        harness.profiles.result = _profile();
        unawaited(harness.cubit.unblockBlockedProfile());
        async.flushMicrotasks();
        expect(
          harness.cubit.state.profile.viewerExplicitlyTrustsSubject,
          isTrue,
        );
        harness.realtimePort.emitCatchUp();
        async.elapse(_pastRefreshDebounce);
        expect(
          harness.cubit.state.profile.viewerExplicitlyTrustsSubject,
          isTrue,
        );

        // Advance well past the recovery window without another server hint.
        async.elapse(const Duration(minutes: 1));
        expect(
          harness.cubit.state.profile.viewerExplicitlyTrustsSubject,
          isFalse,
        );
        expect(harness.cubit.state.profile.viewerCanSeeSubject, isFalse);
      }),
    );

    test(
      'subject-only trust transition enables Send primary in policy',
      () async {
        harness
          ..profiles.result = _profile(rScore: 1)
          ..profiles.refetchResult = _profile(
            myVote: 1,
            rScore: 1,
            subjectExplicitlyTrustsViewer: true,
          )
          ..start(autoFetch: false);
        harness.cubit.emit(
          ProfileViewState(profile: _profile(rScore: 1)),
        );

        await harness.cubit.addFriend();

        final policy = PersonActionPolicy.from(
          harness.cubit.state.profile,
          isSelf: false,
          isBlocked: false,
        );
        expect(policy.visibilityState, PersonVisibilityState.mutual);
        expect(policy.primaryAction, PersonPrimaryAction.sendRequest);
      },
    );

    test(
      'neither trust transition stays viewer-only without Send primary',
      () async {
        harness
          ..profiles.result = _profile()
          ..profiles.refetchResult = _profile(myVote: 1)
          ..start(autoFetch: false);
        harness.cubit.emit(ProfileViewState(profile: _profile()));

        await harness.cubit.addFriend();

        final policy = PersonActionPolicy.from(
          harness.cubit.state.profile,
          isSelf: false,
          isBlocked: false,
        );
        expect(policy.visibilityState, PersonVisibilityState.viewerOnly);
        expect(policy.primaryAction, PersonPrimaryAction.none);
        expect(policy.canDirectSendRequest, isFalse);
      },
    );
  });

  group('Trust vote transport failures', () {
    for (final startedWithTrust in [false, true]) {
      test(
        startedWithTrust
            ? 'failed withdrawal leaves the trusted profile intact and reports the error'
            : 'failed addition leaves the untrusted profile intact and reports the error',
        () async {
          const deadline = Duration(seconds: 5);
          final subject = _profile(myVote: startedWithTrust ? 1 : 0);
          final sent = <WireSent>[];
          final voteRequested = Completer<WireSent>();
          final rejectVote = Completer<void>();
          await withRemoteWire(
            {'UserFetchById': profileReachWire(subject)},
            sent,
            errorFor: (request) async {
              if (request.operationName != 'UserVote') return null;
              voteRequested.complete(request);
              await rejectVote.future;
              throw http.ClientException('connection dropped during vote');
            },
            useSeedAuth: true,
            (remote) async {
              final profiles = ProfileRepository(remote);
              final likes = LikeRemoteRepository(
                remoteApiService: remote,
                log: Logger('trust vote transport'),
              );
              final harness = _ProfileViewHarness(
                profileRepository: profiles,
                likeRepository: likes,
              )..start(autoFetch: false);
              try {
                final cubit = harness.cubit;
                await cubit.fetch().timeout(deadline);
                expect(cubit.state.loadError, isNull);
                final original = cubit.state.profile;
                expect(original.id, subject.id);
                expect(
                  original.viewerExplicitlyTrustsSubject,
                  startedWithTrust,
                );

                final mutation = startedWithTrust
                    ? cubit.removeFriend()
                    : cubit.addFriend();
                try {
                  final request = await voteRequested.future.timeout(deadline);
                  expect(request.variables, {
                    'objectId': subject.id,
                    'amount': startedWithTrust ? 0 : 1,
                  });
                  expect(harness.effects.emitted, isEmpty);
                } finally {
                  rejectVote.complete();
                  await mutation.timeout(deadline);
                }

                expect(harness.effects.emitted, [
                  isA<ShowError>().having(
                    (effect) => effect.error,
                    'transport failure',
                    isA<ConnectionUplinkException>(),
                  ),
                ]);
                expect(cubit.state.profile, original);
                expect(cubit.state.loadError, isNull);
                expect(cubit.state.isLoading, isFalse);
              } finally {
                await harness.dispose();
                await likes.dispose();
                await profiles.dispose();
              }
            },
          );
        },
      );
    }
  });
}

Profile _profile({
  String displayName = 'Target',
  int myVote = 0,
  double score = 0,
  double rScore = 0,
  bool subjectExplicitlyTrustsViewer = false,
}) => Profile(
  id: 'U-target',
  displayName: displayName,
  myVote: myVote,
  score: score,
  rScore: rScore,
  subjectExplicitlyTrustsViewer: subjectExplicitlyTrustsViewer,
);

/// ProfileViewCubit's refresh debounce (100 ms) plus 1 ms: past it, a
/// debounced refetch that was going to run has run.
const _pastRefreshDebounce = Duration(milliseconds: 101);

/// Runs [body] against a harness built inside [fakeAsync], so the cubit's
/// debounce timer runs on controlled time instead of the wall clock.
void _inFakeTime(
  void Function(FakeAsync async, _ProfileViewHarness harness) body,
) {
  fakeAsync((async) {
    final harness = _ProfileViewHarness();
    body(async, harness);
    unawaited(harness.dispose());
    async.flushMicrotasks();
  });
}

final class _ProfileViewHarness {
  _ProfileViewHarness({
    ProfileRepositoryPort? profileRepository,
    LikeRemoteRepository? likeRepository,
  }) {
    profiles = _FakeProfileRepository();
    likes = _FakeLikeRepository(profiles);
    final realtime = buildTestRealtimeSync();
    realtimePort = realtime.port;
    realtimeCase = realtime.case_;
    authCase = buildTestAuthCase(authLocal, EmptyAuthRemote());
    contactsCase = ContactsCase(
      contactsRepository,
      authCase,
      contactStore,
      realtimeCase,
      env: const Env(),
      logger: Logger('test'),
    );
    case_ = ProfileViewCase(
      profileRepository ?? profiles,
      likeRepository ?? likes,
      capabilities,
      contactsCase,
      realtimeCase,
      FakePersonSharedContextPort(),
      env: const Env(),
      logger: Logger('test'),
    );
  }

  final authLocal = StreamingAuthLocal();
  final contactsRepository = FakeContactsRepository();
  final contactStore = ContactNameStore();
  late final _FakeProfileRepository profiles;
  late final _FakeLikeRepository likes;
  final capabilities = _FakeCapabilityRepository();
  final effects = FakeUiEffectPort();
  final blockCase = _ProfileBlockCase();

  late final AuthCase authCase;
  late final TestRealtimeSyncPort realtimePort;
  late final RealtimeSyncCase realtimeCase;
  late final ContactsCase contactsCase;
  late final ProfileViewCase case_;
  ProfileViewCubit? _cubit;

  ProfileViewCubit get cubit => _cubit!;

  void start({bool autoFetch = true}) {
    _cubit = autoFetch
        ? ProfileViewCubit(
            id: 'U-target',
            profileViewCase: case_,
            blockCase: blockCase,
            effects: effects,
          )
        : ProfileViewCubit.test(
            id: 'U-target',
            profileViewCase: case_,
            blockCase: blockCase,
            effects: effects,
            autoFetch: false,
          );
  }

  Future<void> closeCubit() async {
    await _cubit?.close();
    _cubit = null;
  }

  Future<void> waitFor(bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (DateTime.now().isBefore(deadline)) {
      if (condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('Timed out waiting for Profile convergence.');
  }

  Future<void> dispose() async {
    await closeCubit();
    await contactsCase.dispose();
    await realtimePort.dispose();
    await contactStore.dispose();
    await profiles.dispose();
    await likes.dispose();
    await capabilities.dispose();
    await authLocal.dispose();
    await blockCase.dispose();
  }
}

final class _ProfileBlockCase extends ControllableBlockCase {
  @override
  Future<void> unblock({required String objectId}) async {}
}

final class _FakeProfileRepository implements ProfileRepositoryPort {
  final _changes = StreamController<RepositoryEvent<Profile>>.broadcast();
  Profile result = _profile();
  Profile? refetchResult;
  bool authoritativeOnNextFetch = false;
  Object? error;
  int fetchCalls = 0;
  final pending = <Completer<Profile>>[];

  @override
  Stream<RepositoryEvent<Profile>> get changes => _changes.stream;

  @override
  Future<Profile> fetchById(String id) async {
    fetchCalls++;
    if (pending.isNotEmpty) return pending.removeAt(0).future;
    final failure = error;
    if (failure is Exception) throw failure;
    if (failure is Error) throw failure;
    if (authoritativeOnNextFetch) {
      authoritativeOnNextFetch = false;
      return refetchResult ?? result;
    }
    return result;
  }

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => const [];

  @override
  Future<void> update(
    Profile profile, {
    String? displayName,
    String? description,
    bool dropImage = false,
    ImageEntity? image,
    bool updateHandle = false,
    String? handle,
  }) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<void> setAvailabilityLimited({
    required String profileId,
    required bool isLimited,
  }) async {}

  @override
  Future<void> pauseAvailability({
    required String profileId,
    required DateTime resumeOn,
  }) async {}

  @override
  Future<void> resumeAvailability({required String profileId}) async {}

  @override
  Future<void> dispose() => _changes.close();
}

final class _FakeLikeRepository implements LikeRemoteRepository {
  final _changes = StreamController<RepositoryEvent<Likable>>.broadcast();
  final amounts = <int>[];
  final _FakeProfileRepository profiles;

  _FakeLikeRepository(this.profiles);

  @override
  Stream<RepositoryEvent<Likable>> get changes => _changes.stream;

  @override
  Future<T> setLike<T extends Likable>(T entity, {required int amount}) async {
    amounts.add(amount);
    profiles.authoritativeOnNextFetch = true;
    return switch (entity) {
          final Profile profile => profile.copyWith(myVote: amount),
          _ => entity,
        }
        as T;
  }

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _FakeCapabilityRepository implements CapabilityRepositoryPort {
  final _changes = StreamController<void>.broadcast();
  PersonCapabilityCues cues = PersonCapabilityCues.empty;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<PersonCapabilityCues> fetchCues(String subjectId) async => cues;

  @override
  Future<List<TagProjection>> fetchSubjectiveTags(String targetId) async =>
      const [];

  @override
  Future<void> dispose() => _changes.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
