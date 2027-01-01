import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/availability.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/domain/use_case/person_forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/person_forward_screen.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/availability_line.dart';

import 'package:tentura/ui/widget/beacon_card_primitives.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';

import '../../support/mock_stack_router_scope.dart';
import '../../support/notice_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/profile_screen_harness.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';
import 'support/person_forward_dialog_host.dart';

class _RecordingScreenCubit extends ScreenCubit {
  _RecordingScreenCubit() : super(FakeUiEffectPort());

  String? lastCreateForUserId;

  String? lastPostForUserId;

  @override
  void showBeaconCreateFor(String userId) {
    lastCreateForUserId = userId;
  }

  @override
  void showPostCreateFor(String userId) {
    lastPostForUserId = userId;
  }
}

Future<void> _pumpPersonForwardPage(
  WidgetTester tester, {
  required PersonForwardCubit cubit,
  ScreenCubit? screenCubit,
  MockStackRouterScope? router,
  Size size = const Size(400, 900),
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  final screen = screenCubit ?? _RecordingScreenCubit();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: wrapWithMockStackRouter(
        router: router,
        MediaQuery(
          data: MediaQueryData(size: size, textScaler: textScaler),
          child: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<PersonForwardCubit>.value(value: cubit),
                BlocProvider<ScreenCubit>.value(value: screen),
                BlocProvider<ProfileCubit>(
                  create: (_) => LoadedOwnProfile(const Profile(id: 'U-me')),
                ),
              ],
              child: const PersonForwardDialogHost(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Profile _reachablePerson({
  Availability availability = const Availability(),
}) => Profile(
  id: 'U-target',
  displayName: 'Ada',
  score: 1,
  rScore: 1,
  availability: availability,
);

Beacon _openBeacon() => Beacon.empty.copyWith(
  id: 'B-open',
  title: 'Help moving',
  author: const Profile(id: 'U-me'),
);

PersonForwardRow _eligibleRow() => PersonForwardRow(
  beacon: _openBeacon(),
  involvement: CandidateInvolvement.unseen,
);

void main() {
  _personForwardCardTests();
  _personForwardLinkTests();
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);
  const personId = 'U-target';
  final resumeOn = DateTime.utc(2026, 8, 20);
  final beforeResume = DateTime.utc(2026, 8, 14);

  Future<void> pumpPhone(
    WidgetTester tester, {
    required Profile person,
    required DateTime today,
  }) async {
    final cubit = PersonForwardCubit(
      personId: personId,
      debugSkipInitialLoad: true,
      effects: FakeUiEffectPort(),
      clock: () => today,
    );
    addTearDown(cubit.close);
    cubit.emit(
      PersonForwardState(
        personId: personId,
        person: person,
        rows: [_eligibleRow()],
        selectedBeaconId: 'B-open',
        status: const StateIsSuccess(),
      ),
    );
    await _pumpPersonForwardPage(
      tester,
      cubit: cubit,
      locale: locale,
      size: kPhoneSurface,
      textScaler: const TextScaler.linear(1.3),
    );
  }

  testWidgets(
    'an unreachable person shows a neutral inset notice with mutual friends',
    (
      tester,
    ) async {
      await useRussianNoticePhone(tester);
      await pumpPhone(
        tester,
        person: const Profile(id: personId, displayName: 'Ада', myVote: 1),
        today: beforeResume,
      );
      final message = find.text(l10n.beaconForwardPersonUnreachable('Ада'));
      expect(message, findsOneWidget);
      expectNoticeCopyFits(tester, find.byType(Scaffold));
      final notice = expectWrappedNotice(
        tester,
        message: message,
        wrapper: TenturaInsetBox,
        tone: TenturaTone.neutral,
      );
      final button = find.descendant(
        of: notice,
        matching: find.byType(MutualFriendsButton),
      );
      expect(button, findsOneWidget);
      expect(tester.widget<MutualFriendsButton>(button).userId, personId);
    },
  );

  testWidgets(
    'a paused person shows a neutral inset notice until the resume day',
    (
      tester,
    ) async {
      await useRussianNoticePhone(tester);
      final person = _reachablePerson(
        availability: Availability(resumeOn: resumeOn),
      );
      final message = find.text(
        personForwardPausedBanner(
          l10n,
          name: person.shownName,
          resumeOn: resumeOn,
          todayUtc: beforeResume,
        ),
      );
      await pumpPhone(tester, person: person, today: resumeOn);
      expect(find.ancestor(of: message, matching: findNotice()), findsNothing);
      expect(message, findsNothing);

      await pumpPhone(tester, person: person, today: beforeResume);
      expect(message, findsOneWidget);
      expectNoticeCopyFits(tester, find.byType(Scaffold));
      expectWrappedNotice(
        tester,
        message: message,
        wrapper: TenturaInsetBox,
        tone: TenturaTone.neutral,
      );
    },
  );

  group('PersonForwardScreen availability gate', () {
    final newRequestButton = find.widgetWithText(
      TextButton,
      lookupL10n(const Locale('en')).newBeacon,
    );

    testWidgets('direct deep link shows paused banner and disables actions', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        clock: () => DateTime.utc(2026, 8, 14, 12),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(
            availability: Availability(
              resumeOn: DateTime.utc(2026, 8, 20),
            ),
          ),
          rows: [_eligibleRow()],
          selectedBeaconId: 'B-open',
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);

      expect(
        find.textContaining("isn't taking new requests until"),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(newRequestButton).onPressed,
        isNull,
      );
    });

    testWidgets('existing request keeps send enabled when open', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(),
          rows: [_eligibleRow()],
          selectedBeaconId: 'B-open',
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text(l10n.beaconForwardPersonSend), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
    });

    testWidgets('new request path stays enabled for limited person', (
      tester,
    ) async {
      final screenCubit = _RecordingScreenCubit();
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(
            availability: const Availability(isLimited: true),
          ),
          rows: const [],
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(
        tester,
        cubit: cubit,
        screenCubit: screenCubit,
      );
      final l10n = lookupL10n(const Locale('en'));

      expect(find.text(l10n.availabilityLimitedTitle), findsOneWidget);
      final newRequest = tester.widget<TextButton>(newRequestButton);
      expect(newRequest.onPressed, isNotNull);
      expect(find.text(l10n.beaconForwardPersonEmpty('Ada')), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(newRequestButton);
      await tester.pumpAndSettle();
      expect(screenCubit.lastCreateForUserId, 'U-target');
      expect(personForwardDialog, findsNothing);
    });

    for (final (language, label) in [('en', 'New post'), ('ru', 'Новый пост')]) {
      testWidgets(
        'the person dialog offers New post for that recipient ($language)',
        (
          tester,
        ) async {
          final screenCubit = _RecordingScreenCubit();
          addTearDown(screenCubit.close);
          final cubit = PersonForwardCubit(
            personId: personId,
            debugSkipInitialLoad: true,
            effects: FakeUiEffectPort(),
          );
          addTearDown(cubit.close);
          cubit.emit(
            PersonForwardState(
              personId: personId,
              person: _reachablePerson(
                availability: const Availability(isLimited: true),
              ),
              rows: const [],
              status: const StateIsSuccess(),
            ),
          );
          await _pumpPersonForwardPage(
            tester,
            cubit: cubit,
            screenCubit: screenCubit,
            locale: Locale(language),
          );
          final localizedAction = lookupL10n(Locale(language)).postsTabNewPost;
          final action = find.descendant(
            of: personForwardDialog,
            matching: find.text(localizedAction),
          );
          expect(action.hitTestable(), findsOneWidget);
          final shownLabel = tester.widget<Text>(action).data;
          await tester.tap(action);
          await tester.pumpAndSettle();
          expect(screenCubit.lastPostForUserId, personId);
          expect(screenCubit.lastCreateForUserId, isNull);
          expect(shownLabel, label);
          expect(personForwardDialog, findsNothing);
        },
      );
    }

    testWidgets('resume-day equality hides paused banner and enables send', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        clock: () => DateTime.utc(2026, 8, 20, 12),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(
            availability: Availability(
              resumeOn: DateTime.utc(2026, 8, 20),
            ),
          ),
          rows: [_eligibleRow()],
          selectedBeaconId: 'B-open',
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);

      expect(
        find.textContaining("isn't taking new requests until"),
        findsNothing,
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNotNull,
      );
    });

    testWidgets('empty state disables new request while paused', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
        clock: () => DateTime.utc(2026, 8, 14, 12),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(
            availability: Availability(
              resumeOn: DateTime.utc(2026, 8, 20),
            ),
          ),
          rows: const [],
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);

      expect(
        tester.widget<TextButton>(newRequestButton).onPressed,
        isNull,
      );
    });

    testWidgets('unreachable person keeps lifecycle banner without send', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: const Profile(
            id: 'U-target',
            displayName: 'Ada',
            myVote: 1,
          ),
          rows: [_eligibleRow()],
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);
      final l10n = lookupL10n(const Locale('en'));

      expect(
        find.text(l10n.beaconForwardPersonUnreachable('Ada')),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
    });

    testWidgets('already-sent block keeps row subtitle without enabling send', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(),
          rows: [
            _eligibleRow().copyWith(block: PersonForwardBlock.alreadySent),
          ],
          selectedBeaconId: 'B-open',
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);
      final l10n = lookupL10n(const Locale('en'));

      expect(
        find.text(l10n.beaconForwardPersonReasonAlreadySent),
        findsOneWidget,
      );
      // Nothing can be sent: an explanation instead of a disabled form.
      expect(find.byType(FilledButton), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text(l10n.beaconForwardPersonEmpty('Ada')), findsOneWidget);
    });

    testWidgets('already-sent cancellable row shows cancel and edit actions', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(),
          rows: [
            _eligibleRow().copyWith(
              block: PersonForwardBlock.alreadySent,
              forwardEdgeId: 'edge-1',
            ),
          ],
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);
      final l10n = lookupL10n(const Locale('en'));

      expect(find.byTooltip(l10n.forwardCancelAction), findsOneWidget);
      expect(find.byTooltip(l10n.forwardEditAction), findsOneWidget);
    });

    testWidgets('empty note send proceeds without uncovered sheet', (
      tester,
    ) async {
      final cubit = PersonForwardCubit(
        personId: 'U-target',
        debugSkipInitialLoad: true,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      cubit.emit(
        PersonForwardState(
          personId: 'U-target',
          person: _reachablePerson(),
          rows: [_eligibleRow()],
          selectedBeaconId: 'B-open',
          status: const StateIsSuccess(),
        ),
      );

      await _pumpPersonForwardPage(tester, cubit: cubit);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(find.text('Shared note'), findsNothing);
      expect(find.text('Send without a shared note'), findsNothing);
      expect(find.text('No personal note yet'), findsNothing);
    });
  });
}

class _RecordingRouter extends MockStackRouterScope {
  final pushes = <PageRouteInfo>[];

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushes.add(route);
    return null;
  }
}

class _AuthoredRequests extends Fake implements BeaconRepository {
  _AuthoredRequests(this.beacons);

  final List<Beacon> beacons;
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
}

class _TargetProfiles extends Fake implements ProfileRepositoryPort {
  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => [
    if (ids.contains('U-target')) _reachablePerson(),
  ];

  @override
  Stream<RepositoryEvent<Profile>> get changes => const Stream.empty();
}

Beacon _request(String id, String title) =>
    _openBeacon().copyWith(id: id, title: title, status: BeaconStatus.open);

Map<String, dynamic> _involvement(String id, {bool cancelled = false}) {
  final sent = id == 'B-cancellable' && !cancelled;
  return {
    '__typename': 'v2_BeaconInvolvement',
    'beaconId': id,
    'forwardedToIds': [if (sent) 'U-target'],
    'helpOfferedIds': <String>[],
    'withdrawnIds': <String>[],
    'declinedOfferIds': <String>[],
    'rejectedIds': [if (id == 'B-declined') 'U-target'],
    'watchingIds': <String>[],
    'onwardForwarderIds': <String>[],
    'myForwardedRecipients': [
      if (sent)
        {
          '__typename': 'v2_MyForwardRecipient',
          'edgeId': 'edge-1',
          'recipientId': 'U-target',
          'note': '',
          'readAt': null,
          'hasOnwardChild': false,
          'recipientRejected': false,
        },
    ],
  };
}

Future<void> _withLoadedRows(
  WidgetTester tester,
  List<Beacon> beacons,
  Future<void> Function(
    PersonForwardCubit cubit,
    _AuthoredRequests requests,
    List<WireSent> calls,
  )
  check,
) async {
  final calls = <WireSent>[];
  final requests = _AuthoredRequests(beacons);
  await tester.runAsync(
    () => withRemoteWire(
      {},
      calls,
      (remote) async {
        final store = ContactNameStore();
        GetIt.I.registerSingleton<ContactNameStore>(store);
        final auth = StreamingAuthLocal('U-me');
        final contactsRepo = FakeContactsRepository()
          ..fetchMineHandler = () async => {};
        final sync = buildTestRealtimeSync();
        final contacts = ContactsCase(
          contactsRepo,
          buildTestAuthCase(auth, EmptyAuthRemote()),
          store,
          sync.case_,
          env: const Env(),
          logger: Logger('PersonForwardScreenTest'),
        );
        final forwards = ForwardRepository(remote, requests, sync.port);
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          debugSkipInitialLoad: true,
          personForwardCase: PersonForwardCase(
            forwards,
            requests,
            _TargetProfiles(),
            auth,
            contacts,
            env: const Env(),
            logger: Logger('PersonForwardScreenTest'),
          ),
          effects: FakeUiEffectPort(),
        );
        try {
          final ready = contactsRepo.nextSync();
          auth.emit('U-me');
          await ready.timeout(const Duration(seconds: 10));
          await cubit.load().timeout(const Duration(seconds: 10));
          expect(cubit.state.rows, hasLength(beacons.length));
          await check(cubit, requests, calls);
        } finally {
          await cubit.close();
          await forwards.dispose();
          await contacts.dispose();
          await sync.port.dispose();
          await GetIt.I.unregister<ContactNameStore>();
          await store.dispose();
        }
      },
      responseFor: (call) async => switch (call.operationName) {
        'BeaconInvolvementsData' => {
          '__typename': 'query_root',
          'beaconInvolvements': [
            for (final id in (call.variables['ids'] as List).cast<String>())
              if (id != 'B-unavailable')
                _involvement(
                  id,
                  cancelled: calls.any(
                    (call) => call.operationName == 'ForwardCancel',
                  ),
                ),
          ],
        },
        'ForwardCancel' => {
          '__typename': 'mutation_root',
          'beaconForwardCancel': true,
        },
        _ => throw StateError('Unexpected operation ${call.operationName}'),
      },
    ),
  );
}

Finder _row(String title, Type wrapper) =>
    find.ancestor(of: find.text(title), matching: find.byType(wrapper));

Finder _inside(Finder row, Finder matching) =>
    find.descendant(of: row, matching: matching);

void _personForwardCardTests() {
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);
  const open = 'Перевезти вещи';
  const sent = 'Собрать шкаф';
  const second = 'Найти ключи';
  const declined = 'Отнести книги';
  const cancellable = 'Полить цветы';
  const unavailable = 'Починить лампу';

  group('Request cards in the forward-to-person list', () {
    testWidgets(
      'open and sent Requests start unselected and show their identities',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          debugSkipInitialLoad: true,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        cubit.emit(
          PersonForwardState(
            personId: 'U-target',
            person: _reachablePerson(),
            rows: [
              _eligibleRow().copyWith(beacon: _request('B-open', '')),
              _eligibleRow().copyWith(
                beacon: _request('B-sent', sent),
                block: PersonForwardBlock.alreadySent,
              ),
            ],
            status: const StateIsSuccess(),
          ),
        );
        final router = _RecordingRouter();
        await _pumpPersonForwardPage(
          tester,
          cubit: cubit,
          router: router,
          locale: locale,
          size: kPhoneSurface,
        );
        expect(cubit.state.selectedBeaconId, isNull);
        expect(find.byIcon(Icons.radio_button_unchecked), findsExactly(2));
        expect(
          find.text('${l10n.beaconViewAuthorLineYou} · '),
          findsExactly(2),
          reason: 'each row names the author',
        );
        expect(find.byIcon(Icons.radio_button_checked), findsNothing);
        expect(find.byTooltip(l10n.forwardEditAction), findsNothing);
        expect(find.byTooltip(l10n.forwardCancelAction), findsNothing);
        for (final label in [
          l10n.beaconUntitled,
          l10n.beaconLifecycleOpen,
          sent,
          l10n.beaconForwardPersonReasonAlreadySent,
        ]) {
          expect(find.text(label), findsOneWidget);
          expect(
            tester
                .renderObject<RenderParagraph>(find.text(label))
                .didExceedMaxLines,
            isFalse,
          );
        }
        expect(
          find.widgetWithText(TextButton, l10n.buttonCancel),
          findsOneWidget,
          reason: 'a phone offers Cancel beside Send, not only the cross',
        );
        await tester.tap(find.text(sent));
        await tester.pump();
        expect(router.pushes, [
          isA<ForwardBeaconRoute>().having(
            (route) => route.args!.beaconId,
            'beaconId',
            'B-sent',
          ),
        ]);
        expect(cubit.state.selectedBeaconId, isNull);
        expect(tester.takeException(), isNull);

        final cards = _inside(
          find.byType(ListView),
          find.byType(BeaconCardShell),
        );
        expect(cards, findsExactly(2));
        expect(
          _inside(find.byType(ListView), find.byType(BeaconIdentityTile)),
          findsExactly(2),
        );
        for (final (title, id) in [
          (l10n.beaconUntitled, 'B-open'),
          (sent, 'B-sent'),
        ]) {
          final row = _row(title, BeaconCardShell);
          expect(tester.widget<BeaconCardShell>(row).selected, isFalse);
          final identity = _inside(row, find.byType(BeaconIdentityTile));
          expect(tester.widget<BeaconIdentityTile>(identity).beacon.id, id);
        }
      },
    );

    testWidgets(
      'tapping a card body or radio moves the checked and announced selection',
      (
        tester,
      ) async {
        await _withLoadedRows(
          tester,
          [_request('B-open', open), _request('B-second', second)],
          (cubit, _, _) async {
            await _pumpPersonForwardPage(tester, cubit: cubit);
            final checked = find.byIcon(Icons.radio_button_checked);
            final unchecked = find.byIcon(Icons.radio_button_unchecked);
            Finder controls(String title) =>
                _inside(_row(title, BeaconCardShell), unchecked);
            for (final (target, id, selected, other) in [
              (find.text(open), 'B-open', open, second),
              (controls(second), 'B-second', second, open),
            ]) {
              await tester.tap(target);
              await tester.pumpAndSettle();
              expect(cubit.state.selectedBeaconId, id);
              expect(
                _inside(_row(selected, BeaconCardShell), checked),
                findsOneWidget,
              );
              expect(controls(other), findsOneWidget);
              for (final (title, isSelected) in [
                (selected, true),
                (other, false),
              ]) {
                final card = _row(title, BeaconCardShell);
                expect(card, findsOneWidget);
                expect(
                  tester.widget<BeaconCardShell>(card).selected,
                  isSelected,
                );
                final bodySemantics = _inside(
                  card,
                  _row(title, Semantics),
                );
                expect(bodySemantics, findsWidgets);
                expect(
                  tester
                      .widgetList<Semantics>(bodySemantics)
                      .any(
                        (widget) =>
                            tester
                                .getSemantics(find.byWidget(widget))
                                .flagsCollection
                                .isSelected ==
                            Tristate.isTrue,
                      ),
                  isSelected,
                  reason: 'Selection semantics for $title',
                );
              }
            }
          },
        );
      },
    );

    testWidgets(
      'only cancellable sends offer actions and only unavailable Requests offer Retry',
      (
        tester,
      ) async {
        await _withLoadedRows(
          tester,
          [
            _request('B-open', open),
            _request('B-cancellable', cancellable),
            _request('B-declined', declined),
            _request('B-unavailable', unavailable),
          ],
          (cubit, requests, calls) async {
            final router = _RecordingRouter();
            await tester.binding.setSurfaceSize(const Size(800, 900));
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await _pumpPersonForwardPage(
              tester,
              cubit: cubit,
              router: router,
              locale: locale,
            );
            final edit = find.byTooltip(l10n.forwardEditAction);
            final cancel = find.byTooltip(l10n.forwardCancelAction);
            final retry = find.widgetWithText(
              TextButton,
              l10n.beaconForwardPersonRetry,
            );
            Finder row(String title) => _row(title, BeaconCardShell);
            for (final action in [edit, cancel]) {
              expect(action, findsOneWidget);
              expect(_inside(row(cancellable), action), findsOneWidget);
            }
            expect(retry, findsOneWidget);
            expect(_inside(row(unavailable), retry), findsOneWidget);
            expect(
              _inside(row(unavailable), find.byType(IconButton)),
              findsNothing,
            );
            final declinedRadio = _inside(
              row(declined),
              find.widgetWithIcon(IconButton, Icons.radio_button_unchecked),
            );
            expect(tester.widget<IconButton>(declinedRadio).onPressed, isNull);
            expect(
              _inside(
                row(declined),
                find.text(l10n.beaconForwardPersonReasonDeclined),
              ),
              findsOneWidget,
            );
            // The only Request to send is picked from the start.
            expect(cubit.state.selectedBeaconId, 'B-open');
            await tester.tap(find.text(declined));
            await tester.pump();
            expect(router.pushes, isEmpty);
            expect(cubit.state.selectedBeaconId, 'B-open');
            await tester.tap(edit);
            await tester.pump();
            expect(router.pushes, [
              isA<ForwardBeaconRoute>().having(
                (route) => route.args!.beaconId,
                'beaconId',
                'B-cancellable',
              ),
            ]);

            Future<void> tapAndReload(Finder button) async {
              final reloaded = cubit.stream.firstWhere(
                (state) => !state.isLoading,
              );
              await tester.tap(button);
              await reloaded.timeout(const Duration(seconds: 10));
              await tester.pumpAndSettle();
            }

            await tapAndReload(cancel);
            expect(
              calls
                  .where((call) => call.operationName == 'ForwardCancel')
                  .map((call) => call.variables['id']),
              ['edge-1'],
            );
            expect(edit, findsNothing);
            expect(cancel, findsNothing);
            final fetches = requests.fetchCalls;
            await tapAndReload(retry);
            expect(requests.fetchCalls, fetches + 1);

            for (final (title, muted) in [(declined, true), (open, false)]) {
              final shell = _row(title, BeaconCardShell);
              expect(shell, findsOneWidget, reason: 'Missing card for $title');
              expect(tester.widget<BeaconCardShell>(shell).muted, muted);
            }
          },
        );
      },
    );

    testWidgets(
      'an unreachable recipient mutes eligible cards',
      (
        tester,
      ) async {
        final cubit = PersonForwardCubit(
          personId: 'U-target',
          debugSkipInitialLoad: true,
          effects: FakeUiEffectPort(),
        );
        addTearDown(cubit.close);
        cubit.emit(
          PersonForwardState(
            personId: 'U-target',
            person: const Profile(id: 'U-target', displayName: 'Ada'),
            rows: [
              _eligibleRow().copyWith(beacon: _request('B-open', open)),
              _eligibleRow().copyWith(
                beacon: _request('B-sent', sent),
                block: PersonForwardBlock.alreadySent,
              ),
            ],
            status: const StateIsSuccess(),
          ),
        );
        await _pumpPersonForwardPage(tester, cubit: cubit);

        expect(
          tester.widget<BeaconCardShell>(_row(open, BeaconCardShell)).muted,
          isTrue,
        );
      },
    );
  });
}

// Exercise the real load/reload flow without seeding a successful screen state.
class _ForwardLinkProfiles extends _TargetProfiles {
  _ForwardLinkProfiles(this.read);

  final Future<List<Profile>> Function() read;
  final lookups = <Set<String>>[];

  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) {
    lookups.add(ids);
    return read();
  }
}

PersonForwardCubit _forwardLinkCubit(String id, _ForwardLinkProfiles profiles) {
  final auth = StreamingAuthLocal('U-me');
  final names = ContactNameStore();
  final sync = buildTestRealtimeSync();
  final contacts = ContactsCase(
    FakeContactsRepository()..fetchMineHandler = () async => {},
    buildTestAuthCase(auth, EmptyAuthRemote()),
    names,
    sync.case_,
    env: const Env(),
    logger: Logger('PersonForwardLinkTest'),
  );
  final requests = _AuthoredRequests([]);
  final cubit = PersonForwardCubit(
    personId: id,
    effects: FakeUiEffectPort(),
    personForwardCase: PersonForwardCase(
      _NoForwardChanges(),
      requests,
      profiles,
      auth,
      contacts,
      env: const Env(),
      logger: Logger('PersonForwardLinkTest'),
    ),
  );
  addTearDown(() async {
    await cubit.close();
    await contacts.dispose();
    await sync.port.dispose();
    await names.dispose();
    await auth.dispose();
  });
  return cubit;
}

class _NoForwardChanges extends Fake implements ForwardRepository {
  @override
  Stream<String> get forwardChanges => const Stream.empty();
}

Future<void> _pumpForwardLink(
  WidgetTester tester,
  PersonForwardCubit cubit,
  Locale locale,
) async {
  final viewer = LoadedOwnProfile(const Profile(id: 'U-me'));
  addTearDown(viewer.close);
  await tester.pumpWidget(
    profileTestApp(
      viewer: viewer,
      locale: locale,
      home: wrapWithMockStackRouter(
        BlocProvider<PersonForwardCubit>.value(
          value: cubit,
          child: PersonForwardScreen(personId: cubit.state.personId),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _personForwardLinkTests() {
  group('Forward-to-person links', () {
    for (final (id, locale, scenario) in const [
      ('bad', Locale('en'), 'malformed'),
      ('U-target', Locale('en'), 'erased'),
      ('U-target', Locale('ru'), 'erased (Russian)'),
    ]) {
      testWidgets(
        'a $scenario recipient link offers unavailable copy and Back without forwarding controls',
        (tester) async {
          if (locale.languageCode == 'ru') {
            useProfileViewport(tester, const Size(375, 667), scale: 1.3);
          }
          final profiles = _ForwardLinkProfiles(() async => []);
          final cubit = _forwardLinkCubit(id, profiles);
          await _pumpForwardLink(tester, cubit, locale);
          final error = cubit.state.loadError;
          if (id != 'bad') {
            expect(profiles.lookups, [
              {id},
            ]);
          }
          expectLocalizedUnavailablePanel(tester, locale);
          if (error != null) {
            expect(find.textContaining(error.toString()), findsNothing);
          }
          expect(find.textContaining('ProfileFetchException'), findsNothing);
          expect(find.byType(BeaconIdentityTile), findsNothing);
          expect(find.byType(BeaconCardShell), findsNothing);
          expect(find.byIcon(Icons.radio_button_unchecked), findsNothing);
          final l10n = lookupL10n(locale);
          expect(
            find.text(l10n.newBeacon),
            findsNothing,
          );
          expect(find.text(l10n.beaconForwardPersonSend), findsNothing);
          expect(find.byType(ListView), findsNothing);
        },
      );
    }

    testWidgets(
      'Retry after a timeout reloads the person and shows the forwarding choices',
      (tester) async {
        var timeOut = true;
        final profiles = _ForwardLinkProfiles(() async {
          if (timeOut) throw TimeoutException('the person lookup timed out');
          return [_reachablePerson()];
        });
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        final cubit = _forwardLinkCubit('U-target', profiles);
        await _pumpForwardLink(tester, cubit, locale);
        expect(cubit.state.loadError, isA<TimeoutException>());
        expect(profiles.lookups, [
          {'U-target'},
        ]);
        final retry = find.text(l10n.myWorkRetry).hitTestable();
        expect(retry, findsOneWidget);
        timeOut = false;
        await tester.tap(retry);
        await tester.pumpAndSettle();
        expect(profiles.lookups, [
          {'U-target'},
          {'U-target'},
        ]);
        expect(
          find.text(l10n.beaconForwardToPersonTitle('Ada')),
          findsOneWidget,
        );
        expect(
          find.text(l10n.newBeacon).hitTestable(),
          findsOneWidget,
        );
        expect(find.text(l10n.myWorkRetry), findsNothing);
      },
    );
  });
}
