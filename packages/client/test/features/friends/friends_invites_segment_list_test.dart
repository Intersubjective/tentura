@Tags(['repo-files'])
library;

import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/accepted_invite_list_tile.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';

import '../../support/confirm_flow.dart';
import '../../support/fake_block_case.dart';
import '../../support/pending_invite_actions.dart';
import '../../support/person_sheet_test_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart';
import '../../support/count_badge_expectations.dart';
import 'people_without_accounts_test.dart'
    show withEmptyPendingInvitations, withRemovablePendingInvite;

class _MockFriendsCubit extends Mock implements FriendsCubit {
  _MockFriendsCubit({this.ready = false});

  final bool ready;

  @override
  FriendsState get state =>
      FriendsState(friends: const {}, firstLoadDone: ready);

  @override
  Stream<FriendsState> get stream => Stream<FriendsState>.value(state);
}

class _MockProfileCubit extends Mock implements ProfileCubit {
  _MockProfileCubit(this._profile);

  final Profile _profile;

  @override
  ProfileState get state => ProfileState(profile: _profile);

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

class _FakePeopleContextRepository extends Fake
    implements PeopleContextRepositoryPort {}

class _FakeLikeRemoteRepository extends Fake implements LikeRemoteRepository {}

class _FakeFriendsRemoteRepository extends Fake
    implements FriendsRemoteRepository {}

class _FakePresenceRepository extends Fake implements PresenceRepository {}

class _ConfigurableInvitationRepository extends Fake
    implements InvitationRepository {
  _ConfigurableInvitationRepository({
    required this.pending,
    required this.accepted,
    required this.pendingCount,
  });

  final List<InvitationEntity> pending;
  final List<InvitationEntity> accepted;
  final int pendingCount;

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: pendingOffset == 0 ? pending : <InvitationEntity>[],
    accepted: acceptedOffset == 0 ? accepted : <InvitationEntity>[],
    pendingCount: pendingCount,
  );
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value('account-1');
}

final _at = DateTime.utc(2026, 10, 20, 12);

InvitationEntity _peoplePending({
  required String id,
  String? addresseeName,
}) => InvitationEntity(
  id: id,
  createdAt: _at,
  updatedAt: _at,
  addresseeName: addresseeName,
);

InvitationEntity _requestPending({
  required String id,
  required String addresseeName,
  required String beaconTitle,
  String beaconId = 'B000000000001',
}) => InvitationEntity(
  id: id,
  createdAt: _at,
  updatedAt: _at,
  addresseeName: addresseeName,
  beaconId: beaconId,
  beaconTitle: beaconTitle,
);

InvitationEntity _acceptedPeople({
  required String id,
  required String invitedName,
}) => InvitationEntity(
  id: id,
  createdAt: _at,
  updatedAt: _at,
  acceptedAt: _at.add(const Duration(hours: 1)),
  invitedId: 'U000000000001',
  invitedName: invitedName,
  inviteOrigin: 'new_account',
);

Future<void> _registerFriendsHarness(
  InvitationRepository invitations, {
  bool friendsLoaded = false,
}) async {
  final authCase = buildTestAuthCase(
    _SignedInAuthLocal(),
    EmptyAuthRemote(),
  );
  final realtime = buildTestRealtimeSync();
  final contactsCase = ContactsCase(
    FakeContactsRepository(),
    authCase,
    ContactNameStore(),
    realtime.case_,
    env: const Env(),
    logger: Logger('test'),
  );
  GetIt.I
    ..registerSingleton<FriendsCubit>(_MockFriendsCubit(ready: friendsLoaded))
    ..registerSingleton<AuthCase>(authCase)
    ..registerSingleton<InvitationRepository>(invitations)
    ..registerSingleton<FriendsCase>(
      FriendsCase(
        _FakePeopleContextRepository(),
        invitations,
        _FakeLikeRemoteRepository(),
        _FakeFriendsRemoteRepository(),
        _FakePresenceRepository(),
        contactsCase,
        authCase,
        realtime.case_,
        FakeBlockCase(),
      ),
    )
    ..registerSingleton<UiEffectPort>(FakeUiEffectPort());
}

Future<void> _pumpInvitesSegment(
  WidgetTester tester, {
  required Locale locale,
  required ScreenCubit screenCubit,
  Brightness brightness = Brightness.light,
  TextScaler? textScaler,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: brightness == Brightness.light
          ? TenturaTheme.light()
          : TenturaTheme.dark(),
      builder: textScaler == null
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child!,
            ),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ScreenCubit>.value(value: screenCubit),
            BlocProvider<ProfileCubit>.value(
              value: _MockProfileCubit(
                const Profile(id: 'account-1', displayName: 'Me'),
              ),
            ),
          ],
          child: const FriendsScreen(initialTab: kHomeTabInvitations),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, dynamic> _wireQueryRoot({
  required List<Map<String, dynamic>> pending,
  required List<Map<String, dynamic>> accepted,
  required int pendingCount,
}) => {
  '__typename': 'query_root',
  'pending': pending,
  'accepted': accepted,
  'pending_count': {
    '__typename': 'invitation_aggregate',
    'aggregate': {
      '__typename': 'invitation_aggregate_fields',
      'count': pendingCount,
    },
  },
};

Map<String, dynamic> _wirePendingRow({
  required String id,
  required String? addresseeName,
}) => {
  '__typename': 'invitation',
  'id': id,
  'beacon_id': null,
  'invited_id': null,
  'phantom_id': null,
  'addressee_name': addresseeName,
  'invite_origin': null,
  'accepted_at': null,
  'created_at': '2026-10-30T00:00:00+00:00',
  'updated_at': '2026-10-30T00:00:00+00:00',
  'invited': null,
  'beacon': null,
};

Finder _inside(Finder root, Finder child) =>
    find.descendant(of: root, matching: child, matchRoot: true);

Finder _section(String label) =>
    find.widgetWithText(TenturaSectionHeader, label);

Finder _cardFor(Finder row) =>
    find.ancestor(of: row, matching: find.byType(TenturaTechCard));

Finder _row(String name) => pendingInviteRow(find.text(name));

Finder _copyFor(L10n l10n, String name) =>
    find.bySemanticsLabel(l10n.personCopyLinkFor(name));

Finder _segment(String name) => find.byKey(ValueKey('invites-segment-$name'));

Finder _chip(String name) => _inside(
  _segment(name),
  find.byWidgetPredicate(
    (widget) =>
        widget is ChoiceChip ||
        widget is FilterChip ||
        // A row of the filter pane on a wide window.
        widget is TenturaListRow,
  ),
);

Future<void> _useSurface(WidgetTester tester, Size size) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Finder _ageLine(Locale locale) => locale.languageCode == 'ru'
    ? find.textContaining(
        RegExp(
          r'^(?=.*ссылк)(?=.*создан).*2\s+(?:ч\.?|часа) назад[.!]?$',
          caseSensitive: false,
        ),
      )
    : find.text('Invite link created 2 hours ago');

void _expectPendingRow(WidgetTester tester, String name, Locale locale) {
  final l10n = lookupL10n(locale);
  final row = _row(name);
  expect(row, findsOneWidget);
  expect(_inside(row, _ageLine(locale)), findsOneWidget);
  final designSystemAvatar = _inside(row, find.byType(TenturaAvatar));
  final avatar = designSystemAvatar.evaluate().isNotEmpty
      ? designSystemAvatar
      : _inside(row, find.byType(CircleAvatar));
  expect(avatar, findsOneWidget);
  expect(
    tester.getRect(avatar).right,
    lessThan(tester.getRect(find.text(name)).left),
  );
  expect(_inside(row, _copyFor(l10n, name)), findsOneWidget);
  expect(inviteRowMenu(row), findsOneWidget);
  expect(
    _inside(
      row,
      find.byWidgetPredicate(
        (widget) =>
            widget is Icon &&
            const <IconData>[
              Icons.delete,
              Icons.delete_sharp,
              Icons.delete_rounded,
              Icons.delete_outlined,
              Icons.delete_forever,
              Icons.delete_forever_sharp,
              Icons.delete_forever_rounded,
              Icons.delete_forever_outlined,
              Icons.delete_outline,
              Icons.delete_outline_sharp,
              Icons.delete_outline_rounded,
              Icons.delete_outline_outlined,
              Icons.delete_sweep,
              Icons.delete_sweep_sharp,
              Icons.delete_sweep_rounded,
              Icons.delete_sweep_outlined,
            ].contains(widget.icon),
      ),
    ),
    findsNothing,
    reason: 'Delete is in the overflow menu, not displayed on the row.',
  );
}

void main() {
  group('Invitations', () {
    late FakeUiEffectPort navigation;
    late ScreenCubit screenCubit;

    setUp(() {
      navigation = FakeUiEffectPort();
      screenCubit = ScreenCubit.local(navigation);
    });

    tearDown(() async {
      await screenCubit.close();
      await GetIt.I.reset();
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'Unread marker: desktop Pending invitations keeps its neutral collection count in ${brightness.name}',
        (tester) async {
          await _useSurface(tester, const Size(1440, 900));
          await _registerFriendsHarness(
            _ConfigurableInvitationRepository(
              pending: [_peoplePending(id: 'Ipeople001', addresseeName: 'Ann')],
              accepted: const [],
              pendingCount: 1,
            ),
            friendsLoaded: true,
          );
          await _pumpInvitesSegment(
            tester,
            locale: const Locale('ru'),
            screenCubit: screenCubit,
            brightness: brightness,
          );
          final pending = _segment('pending');
          final badge = _inside(pending, countBadgeWithLabel('1'));
          final tt = tester.element(pending).tt;
          expectCountBadge(
            tester,
            badge: badge,
            count: '1',
            background: tt.neutralCounter,
            foreground: tt.onNeutralCounter,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'Two single-select filter chips switch between the invitation lists',
      (
        tester,
      ) async {
        await _useSurface(tester, const Size(390, 844));
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        await _registerFriendsHarness(
          _ConfigurableInvitationRepository(
            pending: [
              _peoplePending(id: 'Ipeople001', addresseeName: 'Ann'),
              _peoplePending(id: 'Ipeople002', addresseeName: 'Ben'),
              _peoplePending(id: 'Ipeople003', addresseeName: 'Cal'),
            ],
            accepted: [_acceptedPeople(id: 'Iaccepted1', invitedName: 'Theo')],
            pendingCount: 3,
          ),
        );
        await _pumpInvitesSegment(
          tester,
          locale: locale,
          screenCubit: screenCubit,
        );

        expect(find.byType(TenturaUnderlineTabs), findsNothing);
        final pending = _chip('pending');
        final accepted = _chip('accepted');
        expect(pending, findsOneWidget);
        expect(accepted, findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) => widget is ChoiceChip || widget is FilterChip,
          ),
          findsNWidgets(2),
        );
        expect(
          _inside(pending, find.text(l10n.friendsInvitesSegmentPending)),
          findsOneWidget,
        );
        expect(
          _inside(accepted, find.text(l10n.friendsInvitesSegmentAccepted)),
          findsOneWidget,
        );
        expect(_inside(pending, find.byType(TenturaCountBadge)), findsNothing);
        expect(
          _inside(pending, find.textContaining(RegExp(r'\d'))),
          findsNothing,
        );
        // Measure the painted surface, not the larger Material tap target.
        for (final chip in [pending, accepted]) {
          expect(
            tester.getSize(_inside(chip, find.byType(Material))).height,
            32,
          );
        }
        expect(tester.getCenter(pending).dy, tester.getCenter(accepted).dy);
        expect(
          tester.getRect(pending).right,
          lessThanOrEqualTo(tester.getRect(accepted).left),
        );
        final subtitle = find.byKey(const Key('Friends.InvitesSubtitle'));
        expect(
          _inside(subtitle, find.text(l10n.invitationsSectionSubtitle)),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(subtitle).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(pending).dy),
        );

        bool selected(Finder chip) =>
            tester.getSemantics(chip).flagsCollection.isSelected ==
            Tristate.isTrue;
        final joined = find.textContaining('Theo');
        expect((selected(pending), selected(accepted)), (true, false));
        expect(find.text('Ann'), findsOneWidget);
        expect(joined, findsNothing);
        await tapAndSettle(tester, _segment('accepted').hitTestable());
        expect((selected(pending), selected(accepted)), (false, true));
        expect(find.text('Ann'), findsNothing);
        expect(joined, findsOneWidget);
        await tapAndSettle(tester, _segment('pending').hitTestable());
        expect((selected(pending), selected(accepted)), (true, false));
        expect(find.text('Ann'), findsOneWidget);
        expect(joined, findsNothing);
      },
    );

    testWidgets(
      'A pending row opens its share link, while Copy writes the same link without opening it',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final clipboard = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (
            call,
          ) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        const id = 'Ipeople001';
        const name = 'Clara';
        final link = inviteShareUri(id).toString();
        await _registerFriendsHarness(
          _ConfigurableInvitationRepository(
            pending: [_peoplePending(id: id, addresseeName: name)],
            accepted: const [],
            pendingCount: 1,
          ),
        );
        await _pumpInvitesSegment(
          tester,
          locale: locale,
          screenCubit: screenCubit,
        );

        final title = find.text(name).hitTestable();
        expect(title, findsOneWidget);
        await tapAndSettle(tester, title);
        final dialog = find.byType(ShareCodeDialog);
        expect(_inside(dialog, find.text(link)), findsOneWidget);
        Navigator.of(tester.element(dialog)).pop();
        await tester.pumpAndSettle();
        expect(clipboard, isEmpty);

        final copy = _inside(_row(name), _copyFor(l10n, name)).hitTestable();
        expect(copy, findsOneWidget);
        await tapAndSettle(tester, copy);
        expect(clipboard, [link]);
        expect(dialog, findsNothing);
      },
    );

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'A personal invite shows a localized age and avatar and opens the person sheet (${locale.languageCode})',
        (
          tester,
        ) async {
          await withRemovablePendingInvite(
            tester,
            locale: locale,
            personalInviteAge: const Duration(hours: 2),
            exercise: (title, _, _) async {
              await tester.ensureVisible(title);
              await tapAndSettle(tester, title.hitTestable());
              final sheet = find.byType(PhantomContextPanel);
              expect(sheet, findsOneWidget);
              expect(_inside(sheet, find.text('Anna K.')), findsWidgets);
              expect(find.byType(ShareCodeDialog), findsNothing);
              Navigator.of(tester.element(sheet)).pop();
              await settlePersonSheet(tester);
              _expectPendingRow(tester, 'Anna K.', locale);
            },
          );
        },
      );
    }

    testWidgets(
      'The personal invite menu only offers Delete and removes the link only on confirmation',
      (
        tester,
      ) async {
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        await withRemovablePendingInvite(
          tester,
          locale: locale,
          exercise: (title, id, sent) async {
            final menu = inviteRowMenu(pendingInviteRow(title));
            expect(menu, findsOneWidget);
            await tester.ensureVisible(menu);
            await tapAndSettle(tester, menu.hitTestable());
            final menuItems = overflowMenuRows;
            expect(menuItems, findsOneWidget);
            final delete = _inside(menuItems, find.text(l10n.buttonDelete));
            expect(delete, findsOneWidget);
            await tapAndSettle(tester, delete);
            final dialog = find.byType(TenturaConfirmDialog);
            expect(dialog, findsOneWidget);
            expect(
              _inside(dialog, find.text(l10n.confirmInvitationRemovalTitle)),
              findsOneWidget,
            );
            final colors = captureDestructiveColors(
              tester,
              l10n.buttonRemoveInvite,
            );
            expect(colors.actual, colors.expected);
            final writes = sent.where(
              (call) => call.operationName == 'InvitationDeleteById',
            );
            await tapAndSettle(
              tester,
              _inside(dialog, find.text(l10n.buttonKeepInvite)),
            );
            expect(dialog, findsNothing);
            expect(title, findsOneWidget);
            expect(writes, isEmpty);

            await chooseInviteMenuAction(
              tester,
              pendingInviteRow(title),
              find.text(l10n.buttonDelete),
            );
            await tapAndSettle(
              tester,
              _inside(dialog, find.text(l10n.buttonRemoveInvite)),
            );
            for (var i = 0; i < 50 && title.evaluate().isNotEmpty; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              await tester.pump(const Duration(milliseconds: 20));
            }
            expect(writes.map((call) => call.variables), [
              {'id': id},
            ]);
            expect(title, findsNothing);
            expect(find.text('Clara'), findsOneWidget);
            expect(dialog, findsNothing);
            expect(tester.takeException(), isNull);
          },
        );
      },
    );

    for (final (size, brightness, locale, scale) in [
      (const Size(375, 667), Brightness.light, const Locale('ru'), 1.3),
      for (final size in [const Size(390, 844), const Size(1440, 900)])
        for (final brightness in Brightness.values)
          (size, brightness, const Locale('en'), 1.0),
    ]) {
      testWidgets(
        'Invitation cards and controls fit at ${size.width.toInt()}×${size.height.toInt()} '
        'in ${brightness.name}, ${locale.languageCode}, at $scale× text',
        (tester) async {
          await _useSurface(tester, size);
          final oldClock = RelativeTimestampTicker.debugClock;
          RelativeTimestampTicker.debugClock = () =>
              _at.add(const Duration(hours: 2));
          addTearDown(() => RelativeTimestampTicker.debugClock = oldClock);
          await _registerFriendsHarness(
            _ConfigurableInvitationRepository(
              pending: [
                _peoplePending(id: 'Ipeople001', addresseeName: 'Clara'),
                _requestPending(
                  id: 'Irequest01',
                  addresseeName: 'Anton',
                  beaconTitle: 'Alpha',
                ),
              ],
              accepted: [
                _acceptedPeople(id: 'Iaccepted1', invitedName: 'Theo'),
              ],
              pendingCount: 2,
            ),
          );
          await _pumpInvitesSegment(
            tester,
            locale: locale,
            screenCubit: screenCubit,
            brightness: brightness,
            textScaler: TextScaler.linear(scale),
          );
          expect(tester.takeException(), isNull);
          expect(_chip('pending'), findsOneWidget);
          expect(_chip('accepted'), findsOneWidget);
          _expectPendingRow(tester, 'Clara', locale);
          expect(_cardFor(_row('Clara')), findsOneWidget);
          final requestTitle = find.text('Anton');
          final invitationList = find.byKey(
            const PageStorageKey('people-pending'),
          );
          final scrollable = _inside(invitationList, find.byType(Scrollable));
          await tester.scrollUntilVisible(
            requestTitle,
            100,
            scrollable: scrollable,
          );
          await tester.pumpAndSettle();
          _expectPendingRow(tester, 'Anton', locale);
          expect(_cardFor(_row('Anton')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tapAndSettle(tester, _segment('accepted').hitTestable());
          expect(find.byType(AcceptedInviteListTile), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'People-only Pending shows its card and overflow without a Request heading '
        '(${locale.languageCode}, 375×667)',
        (tester) async {
          await usePhoneSurface(tester);
          final l10n = lookupL10n(locale);
          const name = 'Clara';
          await _registerFriendsHarness(
            _ConfigurableInvitationRepository(
              pending: [_peoplePending(id: 'Ipeople001', addresseeName: name)],
              accepted: const [],
              pendingCount: 1,
            ),
          );

          await _pumpInvitesSegment(
            tester,
            locale: locale,
            screenCubit: screenCubit,
          );

          expect(find.text(name), findsOneWidget);
          expect(_section(l10n.friendsInvitesBeaconSection), findsNothing);
          expect(find.text(l10n.friendsInvitesBeaconSection), findsNothing);
          expect(_section(l10n.friendsInvitesPeopleSection), findsOneWidget);
          expect(_cardFor(_row(name)), findsOneWidget);
          expect(inviteRowMenu(_row(name)), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'Request-only Pending shows its card without a People heading',
      (tester) async {
        await usePhoneSurface(tester);
        const locale = Locale('en');
        final l10n = lookupL10n(locale);
        const name = 'Anton';
        await _registerFriendsHarness(
          _ConfigurableInvitationRepository(
            pending: [
              _requestPending(
                id: 'Irequest01',
                addresseeName: name,
                beaconTitle: 'Alpha',
              ),
            ],
            accepted: const [],
            pendingCount: 1,
          ),
        );

        await _pumpInvitesSegment(
          tester,
          locale: locale,
          screenCubit: screenCubit,
        );

        expect(find.text(name), findsOneWidget);
        final pendingList = find.byKey(const PageStorageKey('people-pending'));
        expect(pendingList, findsOneWidget);
        expect(
          _inside(pendingList, find.text(l10n.friendsInvitesPeopleSection)),
          findsNothing,
        );
        expect(_section(l10n.friendsInvitesPeopleSection), findsNothing);
        expect(_section(l10n.friendsInvitesBeaconSection), findsOneWidget);
        expect(_cardFor(_row(name)), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'Pending groups people and Requests in cards with sorted Request titles '
        '(${locale.languageCode})',
        (tester) async {
          await _useSurface(tester, const Size(1440, 900));
          final l10n = lookupL10n(locale);
          await _registerFriendsHarness(
            _ConfigurableInvitationRepository(
              pending: [
                _peoplePending(id: 'Ipeople001', addresseeName: 'Ann'),
                _requestPending(
                  id: 'Irequest02',
                  addresseeName: 'Bea',
                  beaconTitle: 'Beta',
                  beaconId: 'B000000000002',
                ),
                _requestPending(
                  id: 'Irequest01',
                  addresseeName: 'Bob',
                  beaconTitle: 'Alpha',
                ),
              ],
              accepted: const [],
              pendingCount: 3,
            ),
          );

          await _pumpInvitesSegment(
            tester,
            locale: locale,
            screenCubit: screenCubit,
          );

          expect(find.text('Ann'), findsOneWidget);
          expect(find.text('Bob'), findsOneWidget);
          expect(find.text('Bea'), findsOneWidget);
          expect(find.byType(TenturaSectionHeader), findsNWidgets(2));
          expect(_section(l10n.friendsInvitesPeopleSection), findsOneWidget);
          expect(_section(l10n.friendsInvitesBeaconSection), findsOneWidget);
          final peopleCard = _cardFor(_row('Ann'));
          final requestCard = _cardFor(_row('Bob'));
          expect(peopleCard, findsOneWidget);
          expect(requestCard, findsOneWidget);
          expect(
            tester.element(requestCard),
            isNot(tester.element(peopleCard)),
          );
          expect(_inside(requestCard, _row('Bea')), findsOneWidget);
          final alpha = _inside(requestCard, find.text('Alpha'));
          final beta = _inside(requestCard, find.text('Beta'));
          expect(alpha, findsOneWidget);
          expect(beta, findsOneWidget);
          expect(
            tester.getTopLeft(alpha).dy,
            lessThan(tester.getTopLeft(beta).dy),
          );
          for (final heading in [alpha, beta]) {
            final context = tester.element(heading);
            expect(
              tester.widget<Text>(heading).style ??
                  DefaultTextStyle.of(context).style,
              Theme.of(context).textTheme.labelLarge,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'Pending with no invites explains sent invitations and opens Add person '
        '(${locale.languageCode}, 375×667)',
        (tester) async {
          final l10n = lookupL10n(locale);
          final sentHere = locale.languageCode == 'ru'
              ? RegExp(
                  '^(?=.*приглашени)(?=.*отправ)(?=.*здесь).+',
                  caseSensitive: false,
                )
              : RegExp(
                  '^(?=.*invit(?:e|ation)s?)(?=.*(?:send|sent))(?=.*here).+',
                  caseSensitive: false,
                );
          await withEmptyPendingInvitations(
            tester,
            locale: locale,
            exercise: (empty, sent) async {
              Finder inside(Finder widget) =>
                  find.descendant(of: empty, matching: widget);
              expect(
                inside(find.text(l10n.friendsInvitesPendingEmptyTitle)),
                findsOneWidget,
              );
              final body = inside(find.textContaining(sentHere));
              final bodyCount = body.evaluate().length;
              final button = inside(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is ButtonStyleButton && widget.onPressed != null,
                ),
              ).hitTestable();
              expect(button, findsOneWidget);
              final addLabels = find
                  .descendant(
                    of: button,
                    matching: find.text(l10n.personCreateEntry),
                  )
                  .evaluate()
                  .length;

              await tester.tap(button);
              await settlePersonSheet(tester);

              expect(
                sent.map((call) => call.operationName),
                isNot(contains('InvitationCreate')),
              );
              expect(find.byType(ShareCodeDialog), findsNothing);
              expect(find.text(l10n.personCreateTitle), findsOneWidget);
              expect(
                find.widgetWithText(TextField, l10n.personCreateName),
                findsOneWidget,
              );
              expect(
                (bodyCount, addLabels),
                (1, 1),
                reason:
                    'Pending explains where sent invitations appear and labels its action Add person.',
              );
            },
          );
        },
      );
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'Accepted people rows open the profile without pending-link actions '
        '(${locale.languageCode}, 375×667)',
        (tester) async {
          await usePhoneSurface(tester);
          final l10n = lookupL10n(locale);
          const joinedName = 'Theo';
          await _registerFriendsHarness(
            _ConfigurableInvitationRepository(
              pending: const [],
              accepted: [
                _acceptedPeople(id: 'Iaccepted1', invitedName: joinedName),
              ],
              pendingCount: 0,
            ),
          );

          await _pumpInvitesSegment(
            tester,
            locale: locale,
            screenCubit: screenCubit,
          );

          await tapAndSettle(tester, _segment('accepted').hitTestable());

          expect(
            find.text(l10n.friendsInviteAcceptedNewAccount(joinedName)),
            findsOneWidget,
          );
          final row = find.byType(AcceptedInviteListTile);
          expect(row, findsOneWidget);
          expect(_inside(row, find.byType(IconButton)), findsNothing);
          expect(_inside(row, find.byIcon(Icons.content_copy)), findsNothing);
          expect(inviteRowMenu(row), findsNothing);
          expect(_inside(row, _copyFor(l10n, joinedName)), findsNothing);
          expect(_inside(row, find.text(l10n.personCopyLink)), findsNothing);
          await tapAndSettle(
            tester,
            find
                .text(l10n.friendsInviteAcceptedNewAccount(joinedName))
                .hitTestable(),
          );
          expect(
            navigation.emitted.whereType<NavigatePush>().map(
              (effect) => effect.path,
            ),
            [
              '$kPathProfileView/U000000000001',
            ],
          );
          expect(_section(l10n.friendsInvitesPeopleSection), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final locale in [const Locale('en'), const Locale('ru')]) {
      testWidgets(
        'Edit name saves the trimmed recipient and updates the pending row (${locale.languageCode})',
        (tester) async {
          await usePhoneSurface(tester);
          final l10n = lookupL10n(locale);
          const id = 'Iabc123def456';
          final inEnglish = locale.languageCode == 'en';
          final originalName = inEnglish
              ? l10n.friendsInvitePendingUntitled
              : 'Клара';
          final savedName = inEnglish ? 'Bob' : 'Соседка 🚐';
          final sent = <WireSent>[];
          var storedName = inEnglish ? null : originalName;

          Finder inviteRow(String name) => _row(name).hitTestable();

          Future<void> waitForName(String name) async {
            final title = find.text(name).hitTestable();
            for (var i = 0; i < 80 && title.evaluate().isEmpty; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
            expect(title, findsOneWidget);
          }

          await tester.runAsync(
            () => withRemoteWire(
              const {},
              sent,
              (remote) async {
                final repository = InvitationRepository(remote);
                addTearDown(repository.dispose);
                await _registerFriendsHarness(repository);
                await _pumpInvitesSegment(
                  tester,
                  locale: locale,
                  screenCubit: screenCubit,
                );
                await waitForName(originalName);

                final prompt = find.byType(TenturaTextPromptDialog<String>);
                final edit = inEnglish
                    ? find.text('Edit name')
                    : find.textContaining(RegExp('^${l10n.buttonEdit}'));
                final menu = inviteRowMenu(inviteRow(originalName));
                expect(menu, findsOneWidget);
                await tapAndSettle(tester, menu.hitTestable());
                expect(find.text(l10n.buttonDelete), findsOneWidget);
                expect(edit, findsOneWidget);
                await tapAndSettle(tester, edit.hitTestable());
                expect(
                  find.text(l10n.invitationAddresseeEditTitle),
                  findsOneWidget,
                );
                await tester.enterText(find.byType(TextField), 'Не сохранять');
                await tester.tap(find.text(l10n.buttonCancel));
                await tester.pumpAndSettle();
                expect(inviteRow(originalName), findsOneWidget);
                expect(
                  sent.where(
                    (request) => request.operationName == 'InvitationUpdate',
                  ),
                  isEmpty,
                );

                await chooseInviteMenuAction(
                  tester,
                  inviteRow(originalName),
                  edit,
                );
                final openedPromptCount = prompt.evaluate().length;
                await tester.enterText(
                  find.byType(TextField),
                  '  $savedName  ',
                );
                await tester.tap(find.text(l10n.buttonSave));
                await tester.pumpAndSettle();
                await waitForName(savedName);

                final updates = sent.where(
                  (request) => request.operationName == 'InvitationUpdate',
                );
                expect(updates, hasLength(1));
                expect(updates.single.variables, {
                  'id': id,
                  'addresseeName': savedName,
                });
                expect(find.text(originalName), findsNothing);
                expect(find.byType(TextField), findsNothing);
                expect(tester.takeException(), isNull);
                await tester.pumpWidget(const SizedBox.shrink());
                expect(
                  openedPromptCount,
                  1,
                  reason: 'Edit used the shared text prompt',
                );
              },
              responseFor: (request) async {
                if (request.operationName == 'InvitationUpdate') {
                  storedName = savedName;
                  return {
                    '__typename': 'mutation_root',
                    'invitationUpdate': {
                      '__typename': 'v2_Invitation',
                      'id': id,
                      'beacon_id': null,
                      'invited_id': null,
                      'addressee_name': storedName,
                      'created_at': '2026-10-30T00:00:00+00:00',
                      'updated_at': '2026-10-30T01:00:00+00:00',
                    },
                  };
                }
                return switch (request.operationName) {
                  'InvitationTtl' => {
                    '__typename': 'query_root',
                    'invitationTtlHours': 48,
                  },
                  'InvitationsFetchByUserId' => _wireQueryRoot(
                    pending: [
                      if (request.variables['pending_offset'] == 0)
                        _wirePendingRow(id: id, addresseeName: storedName),
                    ],
                    accepted: const [],
                    pendingCount: 1,
                  ),
                  _ => throw StateError(
                    'Unexpected invitation operation ${request.operationName}',
                  ),
                };
              },
            ),
          );
        },
      );
    }

    testWidgets(
      'A people invite received from the server opens its Edit name prompt',
      (tester) async {
        await usePhoneSurface(tester);
        const name = 'Clara';
        final l10nRu = lookupL10n(const Locale('ru'));
        await tester.runAsync(() async {
          await withRemoteWire(
            {
              'InvitationTtl': {
                '__typename': 'query_root',
                'invitationTtlHours': 48,
              },
              'InvitationsFetchByUserId': _wireQueryRoot(
                pending: [
                  _wirePendingRow(id: 'Iabc123def456', addresseeName: name),
                ],
                accepted: const [],
                pendingCount: 1,
              ),
            },
            <WireSent>[],
            (remote) async {
              await _registerFriendsHarness(InvitationRepository(remote));
              await _pumpInvitesSegment(
                tester,
                locale: const Locale('ru'),
                screenCubit: screenCubit,
              );
              for (var i = 0; i < 80; i++) {
                await tester.pump(const Duration(milliseconds: 50));
                if (find.text(name).evaluate().isNotEmpty) break;
              }
              expect(find.text(name), findsOneWidget);
              await chooseInviteMenuAction(
                tester,
                _row(name),
                find.textContaining(RegExp('^${l10nRu.buttonEdit}')),
              );
              expect(
                find.text(l10nRu.invitationAddresseeEditTitle),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
            },
          );
        });
      },
    );
  });
}
