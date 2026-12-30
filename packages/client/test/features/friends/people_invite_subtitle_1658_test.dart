// Refs #1658 — Trusted «New» rows must show the full invite subtitle in RU
// (and on narrow phones) inside the People master list pane.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/people_new_subtitle.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/fake_block_case.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/root_title_expectations.dart';
import '../../support/typography_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart' show FakeContactsRepository;

const _inviteeId = 'Uqa16580001';
const _inviteeName = 'Александра Константинопольская';

final _fixedNow = DateTime.utc(2026, 12, 25, 12, 4);

void main() {
  setUp(() {
    RelativeTimestampTicker.debugClock = () => _fixedNow;
  });

  tearDown(() {
    RelativeTimestampTicker.debugClock = null;
  });

  group('Refs #1658 invite subtitle on Trusted New rows', () {
    for (final (:locale, :viewport, :label) in [
      (
        locale: const Locale('ru'),
        viewport: const Size(1440, 900),
        label: '1440×900 RU split',
      ),
      (
        locale: const Locale('ru'),
        viewport: const Size(1280, 800),
        label: '1280×800 RU split',
      ),
      (
        locale: const Locale('ru'),
        viewport: const Size(1100, 800),
        label: '1100×800 RU split',
      ),
      (
        locale: const Locale('ru'),
        viewport: kPhoneSurface,
        label: '375×667 RU phone',
      ),
      (
        locale: const Locale('en'),
        viewport: const Size(320, 568),
        label: '320×568 EN phone',
      ),
      (
        locale: const Locale('ru'),
        viewport: const Size(320, 568),
        label: '320×568 RU phone',
      ),
    ]) {
      testWidgets('full subtitle at $label', (tester) async {
        if (viewport == kPhoneSurface) {
          await usePhoneSurface(tester);
        } else {
          useTitleTestViewport(tester, viewport, 1);
        }
        await tester.runAsync(loadBundledBodyFont);
        final l10n = lookupL10n(locale);
        final expected = peopleNewSectionSubtitle(
          l10n: l10n,
          reason: PersonNewReason.invite,
          newSince: _fixedNow.subtract(const Duration(minutes: 4)),
          now: _fixedNow,
        );

        final sent = <WireSent>[];
        await withRemoteWire(
          const {},
          sent,
          (remote) async {
            final logger = Logger.detached('People1658');
            final auth = buildTestAuthCase(_SignedIn(), EmptyAuthRemote());
            final realtime = buildTestRealtimeSync();
            final effects = FakeUiEffectPort();
            final screen = ScreenCubit.local(effects);
            final invitations = InvitationRepository(remote);
            final names = ContactNameStore();
            final contacts = ContactsCase(
              FakeContactsRepository(),
              auth,
              names,
              realtime.case_,
              env: const Env(),
              logger: logger,
            );
            final friendsCase = FriendsCase(
              _Capabilities(),
              invitations,
              _Likes(),
              FriendsRemoteRepository(remoteApiService: remote, log: logger),
              _Presence(),
              contacts,
              auth,
              realtime.case_,
              FakeBlockCase(),
            );
            final friends = FriendsCubit(friendsCase, effects);
            GetIt.I.pushNewScope(
              init: (scope) => scope
                ..registerSingleton<AuthCase>(auth)
                ..registerSingleton<UiEffectPort>(effects)
                ..registerSingleton<InvitationRepository>(invitations)
                ..registerSingleton<FriendsCase>(friendsCase)
                ..registerSingleton<FriendsCubit>(friends),
            );
            addTearDown(() async {
              await GetIt.I.popScope();
              await friends.close();
              await screen.close();
              await contacts.dispose();
              await names.dispose();
              await realtime.port.dispose();
            });
            registerEmptyPeopleTags();
            try {
              await tester.pumpWidget(
                MaterialApp(
                  theme: TenturaTheme.light(),
                  locale: locale,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: (_, child) => TenturaResponsiveScope(
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<ScreenCubit>.value(value: screen),
                        BlocProvider<ProfileCubit>.value(value: _Viewer()),
                        BlocProvider(create: (_) => PresenceCubit(_Presence())),
                      ],
                      child: child!,
                    ),
                  ),
                  home: const FriendsScreen(),
                ),
              );
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull);
              expect(
                sent.map((r) => r.operationName),
                containsAll(['FriendsFetch', 'PeopleListMetaFetch']),
              );

              final card = find.byWidgetPredicate(
                (w) => w is NetworkPersonCard && w.profile.id == _inviteeId,
              );
              expect(card, findsOneWidget);
              _expectParagraphNotTruncated(tester, expected, within: card);
              if (viewport.width <= 375) {
                _expectInviteSubtitleTrailing(
                  tester,
                  card,
                  inviteeName: _inviteeName,
                  subtitle: expected,
                  viewportWidth: viewport.width,
                );
              }
              expect(tester.takeException(), isNull);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pump();
            }
          },
          responseFor: (request) async => switch (request.operationName) {
            'FriendsFetch' => {
              'vote_user': [_friendWire(_inviteeId, _inviteeName)],
            },
            'PeopleListMetaFetch' => {
              'peopleListMeta': [
                {
                  '__typename': 'v2_PersonListMeta',
                  'id': _inviteeId,
                  'newSince': _fixedNow
                      .subtract(const Duration(minutes: 4))
                      .toIso8601String(),
                  'newReason': 'invite',
                  'lastInteractionAt': null,
                },
              ],
            },
            'InvitationTtl' => {
              '__typename': 'query_root',
              'invitationTtlHours': 48,
            },
            'InvitationsFetchByUserId' => {
              '__typename': 'query_root',
              'pending': <Object>[],
              'accepted': <Object>[],
              'pending_count': {
                '__typename': 'invitation_aggregate',
                'aggregate': {
                  '__typename': 'invitation_aggregate_fields',
                  'count': 0,
                },
              },
            },
            _ => throw StateError(
              'Unexpected operation ${request.operationName}',
            ),
          },
        );
      });
    }
  });
}

void _expectInviteSubtitleTrailing(
  WidgetTester tester,
  Finder card, {
  required String inviteeName,
  required String subtitle,
  required double viewportWidth,
}) {
  final subtitleFinder = find.descendant(
    of: card,
    matching: find.text(subtitle, skipOffstage: false),
    skipOffstage: false,
  );
  final subtitleParagraph = tester.renderObject<RenderParagraph>(
    subtitleFinder,
  );
  expect(subtitleParagraph.constraints.maxWidth, greaterThanOrEqualTo(96));

  final nameFinder = find.descendant(
    of: card,
    matching: find.text(inviteeName, skipOffstage: false),
    skipOffstage: false,
  );
  final menu = find.descendant(
    of: card,
    matching: find.byType(PersonMenuButton),
  );
  final menuLeft = tester.getRect(menu).left;
  expect(tester.getRect(nameFinder).right, lessThanOrEqualTo(menuLeft + 0.5));
  expect(
    tester.getRect(subtitleFinder).right,
    lessThanOrEqualTo(menuLeft + 0.5),
  );
  expect(
    tester.getRect(menu).right,
    lessThanOrEqualTo(viewportWidth + 0.5),
  );
}

void _expectParagraphNotTruncated(
  WidgetTester tester,
  String text, {
  required Finder within,
}) {
  final finder = find.descendant(
    of: within,
    matching: find.text(text, skipOffstage: false),
    skipOffstage: false,
  );
  expect(finder, findsOneWidget, reason: '«$text» is on screen');
  final render = tester.renderObject<RenderParagraph>(finder);
  expect(
    render.didExceedMaxLines,
    isFalse,
    reason: '«$text» is rendered in full, not ellipsized',
  );
}

Map<String, Object?> _friendWire(String id, String name) => {
  '__typename': 'vote_user',
  'user': {
    '__typename': 'user',
    'id': id,
    'display_name': name,
    'handle': null,
    'description': '',
    'my_vote': 1,
    'trusts_viewer': true,
    'is_mutual_friend': true,
    'image': null,
    'scores': <Object>[],
    'user_presence': null,
    'user_availability': null,
  },
};

class _SignedIn extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value('Uviewer000001');
}

class _Viewer extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'Uviewer000001', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();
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

class _Capabilities extends Fake implements PeopleContextRepositoryPort {
  @override
  Future<Map<String, FriendContext>> fetchFriendContextsBatch({
    required List<String> subjectIds,
  }) async => const {};
}

class _Likes extends Fake implements LikeRemoteRepository {
  @override
  Stream<RepositoryEvent<Likable>> get changes => const Stream.empty();
}
