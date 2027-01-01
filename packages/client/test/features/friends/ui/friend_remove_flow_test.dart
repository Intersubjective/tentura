import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_app_bar.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../../support/confirm_flow.dart';
import '../../../support/fake_block_case.dart';
import '../../../support/test_realtime_sync.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../auth/auth_test_helpers.dart';
import '../../contacts/contacts_case_test.dart' show FakeContactsRepository;

const _friend = Profile(id: 'U2', displayName: 'Vadim', myVote: 1);

class _TrustWrites extends Fake implements LikeRemoteRepository {
  final writes = <(String, int)>[];
  final pending = Completer<void>();
  final updates = StreamController<RepositoryEvent<Likable>>.broadcast();
  Profile? listed = _friend;

  @override
  Stream<RepositoryEvent<Likable>> get changes => updates.stream;

  @override
  Future<T> setLike<T extends Likable>(
    T entity, {
    required int amount,
    bool confirmTrustLoss = false,
  }) async {
    final person = entity as Profile;
    writes.add((person.id, amount));
    await pending.future;
    final updated = person.copyWith(myVote: amount);
    listed = amount == 0 ? null : updated;
    updates.add(RepositoryEventUpdate(updated));
    return updated as T;
  }
}

class _People extends Fake implements FriendsRemoteRepository {
  _People(this.trust);
  final _TrustWrites trust;

  @override
  Future<Iterable<Profile>> fetch() async => [?trust.listed];

  @override
  Future<Map<String, PersonListMeta>> fetchPeopleListMeta() async => {};
}

class _Capabilities extends Fake implements PeopleContextRepositoryPort {
  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) async => {};
}

class _Invitations extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream.empty();
}

class _Presence extends Fake implements PresenceRepository {
  @override
  Stream<Map<String, UserPresenceStatus>> get presenceChanges =>
      const Stream.empty();

  @override
  void watch(String sourceKey, Set<String> userIds) {}

  @override
  void unwatch(String sourceKey) {}
}

class _Viewer extends Cubit<ProfileState> implements ProfileCubit {
  _Viewer() : super(const ProfileState(profile: Profile(id: 'U1')));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// The profile menu supplies its own removal callback; exercise that caller
// with a real FriendsCubit and a controllable trust repository behind it.
class _Removal extends Fake implements ProfileViewCubit {
  _Removal(this.friends);
  final FriendsCubit friends;

  @override
  ProfileViewState get state => const ProfileViewState(profile: _friend);

  @override
  bool get isClosed => friends.isClosed;

  @override
  Future<void> removeFriend({bool confirmTrustLoss = false}) =>
      friends.removeFriend(_friend, confirmTrustLoss: confirmTrustLoss);
}

class _DialogObserver extends NavigatorObserver {
  final results = <Object?>[];
  int dismissed = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is DialogRoute) {
      dismissed++;
      unawaited(route.popped.then<void>(results.add));
    }
  }
}

void main() {
  for (final fails in [false, true]) {
    testWidgets(
      fails
          ? 'a failed removal closes the prompt and shows an error above the unchanged list'
          : 'only Stop trusting removes the friend and closes the prompt without an error',
      (tester) async {
        await useConfirmPhone(tester);
        final locator = GetIt.I..pushNewScope();
        addTearDown(locator.popScope);
        final dialogs = _DialogObserver();
        final error = Exception('boom');
        final captured = <Object?>[];
        final dismissalsAtWarning = <int>[];
        final log = Logger.detached('Friend removal')..level = Level.WARNING;
        final warnings = log.onRecord.listen((record) {
          if (record.message == error.toString()) {
            dismissalsAtWarning.add(dialogs.dismissed);
          }
        });
        addTearDown(warnings.cancel);
        if (fails) {
          await tester.runAsync(() async {
            await Sentry.init((options) {
              options
                ..dsn = 'https://public@example.invalid/1'
                ..sendClientReports = false
                ..httpClient = MockClient(
                  (_) async =>
                      throw StateError('Test telemetry must not be sent'),
                )
                ..beforeSend = (event, _) {
                  captured.add(event.throwable);
                  return null; // No telemetry is sent by this test.
                };
              options.integrations.toList().forEach(options.removeIntegration);
            });
          });
          addTearDown(Sentry.close);
        }
        locator.registerSingleton<Logger>(log);
        final auth = buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote());
        final realtime = buildTestRealtimeSync();
        final store = ContactNameStore();
        final contacts = ContactsCase(
          FakeContactsRepository(),
          auth,
          store,
          realtime.case_,
          env: const Env(),
          logger: log,
        );
        final trust = _TrustWrites();
        final effects = FakeUiEffectPort();
        final screen = ScreenCubit.local(effects);
        final viewer = _Viewer();
        final presence = PresenceCubit(_Presence());
        final people = FriendsCubit(
          FriendsCase(
            _Capabilities(),
            _Invitations(),
            trust,
            _People(trust),
            _Presence(),
            contacts,
            auth,
            realtime.case_,
            FakeBlockCase(),
          ),
          effects,
        );
        addTearDown(() async {
          await people.close();
          await viewer.close();
          await presence.close();
          await screen.close();
          await contacts.dispose();
          await store.dispose();
          await trust.updates.close();
          await realtime.port.dispose();
        });
        await people.fetch();
        final removal = _Removal(people);
        final l10n = lookupL10n(const Locale('ru'));
        await tester.pumpWidget(
          confirmFlowApp(
            Scaffold(
              body: PaneScaffoldMessenger(
                child: MultiBlocProvider(
                  providers: [
                    BlocProvider<ScreenCubit>.value(value: screen),
                    BlocProvider<ProfileCubit>.value(value: viewer),
                    BlocProvider<PresenceCubit>.value(value: presence),
                  ],
                  child: Builder(
                    builder: (context) => Scaffold(
                      appBar: AppBar(
                        actions: [
                          PopupMenuButton<void>(
                            key: const ValueKey('profile-actions'),
                            itemBuilder: (_) => profileViewPopupMenuEntries(
                              context: context,
                              state: const ProfileViewState(profile: _friend),
                              viewerId: viewer.state.profile.id,
                              l10n: l10n,
                              profileViewCubit: removal,
                              screenCubit: screen,
                              peopleTagsEnabled: false,
                            ),
                          ),
                        ],
                      ),
                      body: FriendsListBody(friendsCubit: people),
                    ),
                  ),
                ),
              ),
            ),
            navigatorObservers: [dialogs],
          ),
        );
        final row = find.text(_friend.shownName);
        final title = l10n.confirmFriendRemoval(_friend.shownName);
        final confirm = find.text(l10n.removeFromMyField);
        final cancel = find.text(l10n.buttonCancel);
        final snack = find.byType(SnackBar);
        Future<void> open() async {
          await tapAndSettle(
            tester,
            find.byKey(const ValueKey('profile-actions')),
          );
          await tapAndSettle(tester, confirm);
        }

        expect(row, findsOneWidget);
        await open();
        expect(find.text(title), findsOneWidget);
        final semantics = tester.ensureSemantics();
        try {
          await tester.pump();
          expect(
            find.semantics.byPredicate((node) {
              final data = node.getSemanticsData();
              return data.flagsCollection.namesRoute &&
                  data.flagsCollection.scopesRoute &&
                  data.label == title;
            }),
            findsOneWidget,
          );
        } finally {
          semantics.dispose();
        }
        final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
        final sharedDialog = find
            .byType(TenturaConfirmDialog)
            .evaluate()
            .length;
        await tapAndSettle(tester, cancel);
        expect(trust.writes, isEmpty);
        expect(row, findsOneWidget);
        expect(find.text(title), findsNothing);

        await open();
        await tapAndSettle(tester, confirm);
        if (fails) {
          trust.pending.completeError(error);
        } else {
          trust.pending.complete();
        }
        await tester.pumpAndSettle();
        expect(trust.writes, [(_friend.id, 0)]);
        expect(find.text(title), findsNothing);
        expect(row, fails ? findsOneWidget : findsNothing);
        expect(snack, fails ? findsOneWidget : findsNothing);
        if (fails) {
          expect(
            find.descendant(
              of: snack,
              matching: find.textContaining('boom', findRichText: true),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: snack,
              matching: find.text(l10n.copyErrorDetails),
            ),
            findsOneWidget,
            reason: 'The error snackbar lets the user copy diagnostic detail',
          );
          expect(captured, [same(error)]);
          final callerSnack = find.descendant(
            of: find.byType(PaneScaffoldMessenger),
            matching: snack,
          );
          expect(
            {
              'shown on caller': callerSnack.evaluate().isNotEmpty,
              'dialog results': dialogs.results,
              'dismissals when reported': dismissalsAtWarning,
            },
            {
              'shown on caller': true,
              'dialog results': [isNot(true), true],
              'dismissals when reported': [2],
            },
            reason: 'Report the error on the caller after confirming',
          );
        }
        expect(confirmLast, isTrue);
        expect(sharedDialog, 1);
      },
    );
  }
}
