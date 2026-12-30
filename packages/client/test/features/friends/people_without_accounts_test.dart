@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/friend_context.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/port/constellation_account_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_no_contacts.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/port/people_tags_repository_port.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tag_screen.dart';
import 'package:tentura/features/people_tags/ui/screen/people_tags_screen.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart'
    show ProfileCubit, ProfileState;
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/fake_block_case.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_people_tags_repository.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/mock_stack_router_scope.dart';
import '../../support/people_section_expectations.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/person_row_semantics.dart';
import '../../support/person_sheet_test_harness.dart';
import '../../support/pending_invite_actions.dart';
import '../../support/phone_surface.dart';
import '../../support/production_receipt_transport.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../beacon_view/request_open_round_trips_support.dart'
    show buildWiredBeaconViewCase;
import '../contacts/contacts_case_test.dart' show FakeContactsRepository;
import '../beacon_view/people_section_finders.dart';

const _annaId = 'PHanna0000001';
const _borisId = 'PHboris000001';
const _annaInvite = 'Ianna00000001';
const _rotatedAnnaInvite = 'Irotated00001';
const _borisInvite = 'Iboris0000001';
const _ordinaryInvite = 'Iclara0000001';
const _viewer = 'Uviewer000001';
const _liveViewer = 'U000000000042';
const _requestId = 'B000000000042';
const _placeholderNote = 'Встретились в парке';
const _fieldQuery = 'ConstellationFieldFetch';
const _invitationsQuery = 'InvitationsFetchByUserId';
const _heading = 'Not on Tentura yet';
const _ruHeading = 'Ещё не в Тентуре';
const _neighbours = PersonTag(
  id: 'Tneighbours',
  name: 'Neighbours',
  glyph: 'N',
  color: 0,
  ord: 0,
  count: 1,
);
const _realMember = Profile(id: 'Uleo000000001', displayName: 'Leo');
const _ttl = {'__typename': 'query_root', 'invitationTtlHours': 7 * 24};

final _internalWord = RegExp('phantom|фантом', caseSensitive: false);
final _notInvited = RegExp(
  'not (yet )?invited|no (invite|invitation)|'
  '(invite|invitation) (not (yet )?sent|unsent)|'
  'не приглаш|без приглашения|приглашение (ещ[ёе] )?не отправлено',
  caseSensitive: false,
);

void main() {
  group('Invitation status for a person without an account', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      final l10n = lookupL10n(locale);
      testWidgets(
        'compact Add person offers 44 px controls and copying updates the People row (${locale.languageCode})',
        (tester) async {
          final clipboard = _recordClipboard(tester);
          await _withPeopleScreen(tester, (screen) async {
            screen
              ..storePersonalLinkWrites = true
              ..personalInvite = null;
            final profile = _RequestProfileCubit(
              Profile(id: screen.viewer, displayName: 'Viewer'),
            );
            addTearDown(profile.close);
            await screen.pump(
              locale: locale,
              child: BlocProvider<ProfileCubit>.value(
                value: profile,
                child: const FriendsScreen(),
              ),
            );
            final open = find.byTooltip(l10n.personCreateEntry);
            expect(open.hitTestable(), findsOneWidget);
            await tester.tap(open.hitTestable());
            await settlePersonSheet(tester);
            final sheet = find.byType(TenturaSheetDismissGuard);
            final draft = find.widgetWithText(TextField, l10n.personCreateName);
            await tester.ensureVisible(draft);
            await tester.enterText(draft, 'Anna K.');
            // Measure with the soft keyboard dismissed, as when reviewing the
            // draft and then the invitation.
            FocusManager.instance.primaryFocus?.unfocus();
            await settlePersonSheet(tester);

            Future<void> checkTarget(String label, Finder finder) async {
              final control = _inside(sheet, finder);
              expect(control, findsOneWidget, reason: label);
              await tester.ensureVisible(control);
              await settlePersonSheet(tester);
              expect(control.hitTestable(), findsOneWidget, reason: label);
              expect(
                tester.getSize(control).height,
                greaterThanOrEqualTo(44),
                reason: '$label must be at least 44 logical pixels tall',
              );
            }

            await checkTarget(
              l10n.buttonClose,
              find.byTooltip(l10n.buttonClose),
            );
            await checkTarget(
              _neighbours.name,
              find.widgetWithText(FilterChip, _neighbours.name),
            );
            await checkTarget(
              l10n.peopleTagsNewTag,
              find.widgetWithText(ActionChip, l10n.peopleTagsNewTag),
            );
            await checkTarget(
              l10n.personCreateNote,
              find.widgetWithText(TextButton, l10n.personCreateNote),
            );
            await checkTarget(
              l10n.personCreateImportContacts,
              find.widgetWithText(TextButton, l10n.personCreateImportContacts),
            );
            final save = find.widgetWithText(
              FilledButton,
              l10n.personCreateAddToMap,
            );
            await checkTarget(l10n.personCreateAddToMap, save);
            await tester.tap(save.hitTestable());
            final copy = find.widgetWithText(
              OutlinedButton,
              l10n.personCopyLink,
            );
            await _pumpUntil(
              tester,
              () => copy.hitTestable().evaluate().isNotEmpty,
            );
            expect(
              screen.calls('PhantomCreate').single.variables['name'],
              'Anna K.',
            );
            expect(screen.calls('PhantomInviteEnsure'), isEmpty);
            await checkTarget(
              l10n.personCreateSendInvite,
              find.widgetWithText(FilledButton, l10n.personCreateSendInvite),
            );
            await checkTarget(
              l10n.personCreateNotNow,
              find.widgetWithText(TextButton, l10n.personCreateNotNow),
            );
            await checkTarget(l10n.personCopyLink, copy);

            await tester.tap(copy.hitTestable());
            final done = find.widgetWithText(
              FilledButton,
              l10n.personCreateDone,
            );
            await _pumpUntil(
              tester,
              () => done.hitTestable().evaluate().isNotEmpty,
            );
            expect(
              clipboard.single,
              contains(inviteShareUri(_annaInvite).toString()),
            );
            expect(
              screen.calls('PhantomInviteEnsure').single.variables['id'],
              _annaId,
            );
            await checkTarget(l10n.personCreateDone, done);
            await tester.tap(done.hitTestable());
            await settlePersonSheet(tester);

            // The same People view is still open; no navigation or refresh.
            final section = find.byType(PeopleWithoutAccounts);
            final name = _inside(section, find.text('Anna K.'));
            await _pumpUntil(tester, () => name.evaluate().isNotEmpty);
            expect(name, findsOneWidget);
            final row = find.ancestor(
              of: name,
              matching: find.byType(TenturaListRow),
            );
            expect(tester.takeException(), isNull);
            final sentToday = _inside(
              row,
              find.text(l10n.personPanelInviteAge(0)),
            );
            await _pumpUntil(tester, () => sentToday.evaluate().isNotEmpty);
            expect(sentToday, findsOneWidget);
            expect(
              _inside(row, find.text(l10n.personInviteNotSent)),
              findsNothing,
            );
          });
        },
      );

      testWidgets(
        'opening an uninvited person explicitly shows that no invitation was sent (${locale.languageCode})',
        (tester) async {
          await _withPeopleScreen(
            tester,
            (screen) async {
              screen.people = [_anna(screen.now)];
              await screen.pump(locale: locale, settle: false);
              final name = _inside(
                find.byType(PeopleWithoutAccounts),
                find.text('Anna K.'),
              );
              await _pumpUntil(
                tester,
                () => name.hitTestable().evaluate().isNotEmpty,
              );
              await tester.tap(name.hitTestable());
              await settlePersonSheet(tester);
              final panel = find.byType(PhantomContextPanel);
              expect(_inside(panel, find.text('Anna K.')), findsOneWidget);
              expect(screen.calls('PhantomInviteEnsure'), isEmpty);
              expect(tester.takeException(), isNull);
              expect(
                _inside(
                  panel,
                  find.textContaining(_notInvited, findRichText: true),
                ),
                findsOneWidget,
              );
            },
            withPersonNotes: true,
            preloadField: false,
          );
        },
      );
    }
  });

  group('Add person from People and the Field', () {
    for (final (language, title, action, oldBody, body) in [
      (
        'en',
        'No pending invitations',
        'Add person',
        'Create an invitation to bring in someone you trust.',
        RegExp(
          '^(?=.*invit(?:e|ation)s?)(?=.*(?:you send|you.ve sent|sent by you))(?=.*here).+',
          caseSensitive: false,
        ),
      ),
      (
        'ru',
        'Нет ожидающих приглашений',
        'Добавить человека',
        'Создайте приглашение, чтобы позвать человека, которому вы доверяете.',
        RegExp(
          '^(?=.*приглашени)(?=.*(?:вы отправ|отправленные вами|ваши отправленные))(?=.*здесь).+',
          caseSensitive: false,
        ),
      ),
    ]) {
      testWidgets('Pending explains where sent invitations appear in $language', (
        tester,
      ) async {
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        await _withPeopleScreen(tester, (screen) async {
          final empty = await _pumpEmptyPendingInvitations(
            tester,
            screen,
            locale,
          );
          Finder inside(Finder child) =>
              find.descendant(of: empty, matching: child);
          expect(inside(find.text(title)).hitTestable(), findsOneWidget);

          // Exercise the sole action even before it receives its new label.
          final button = inside(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ButtonStyleButton && widget.onPressed != null,
            ),
          );
          expect(button.hitTestable(), findsOneWidget);
          final hasNewLabel = inside(find.text(action)).evaluate().isNotEmpty;
          final newBody = tester
              .widgetList<Text>(inside(find.textContaining(body)))
              .map((text) => text.data)
              .singleOrNull;
          final hasOldBody = inside(
            find.text(oldBody),
          ).evaluate().isNotEmpty;
          await tester.tap(button);
          await settlePersonSheet(tester);

          expect(find.text(l10n.personCreateTitle), findsOneWidget);
          expect(
            find.widgetWithText(TextField, l10n.personCreateName),
            findsOneWidget,
          );
          expect(find.byType(ShareCodeDialog), findsNothing);
          expect(screen.calls('InvitationCreate'), isEmpty);

          await tester.enterText(
            find.widgetWithText(TextField, l10n.personCreateName),
            'Анна Новая',
          );
          await tester.pump();
          await tester.tap(find.text(l10n.personCreateAddToMap).hitTestable());
          await _pumpUntil(
            tester,
            () => screen.calls('PhantomCreate').isNotEmpty,
          );
          final created = screen.calls('PhantomCreate').single;
          expect(created.variables['name'], 'Анна Новая');
          expect(
            created.variables['position'],
            isNull,
            reason: 'People leaves placement to the Field',
          );
          expect(screen.calls('InvitationCreate'), isEmpty);
          expect(find.byType(ShareCodeDialog), findsNothing);

          expect(
            (hasNewLabel, newBody != null, hasOldBody),
            (true, true, false),
            reason:
                'Pending offers "$action" and explains that sent invitations appear here.',
          );
          final currentCatalog = _catalogFor(language);
          final otherCatalog = _catalogFor(language == 'ru' ? 'en' : 'ru');
          final bodyKey = currentCatalog.entries
              .singleWhere((entry) => entry.value == newBody)
              .key;
          expect(otherCatalog[bodyKey], isA<String>());
        });
      });
    }

    for (final (viaBanner, description) in [
      (true, 'inviting from the Field scrolls People to saved placeholders'),
      (false, 'openPeopleWithoutAccounts scrolls People to saved placeholders'),
    ]) {
      testWidgets(
        'Profile navigation: $description',
        (
          tester,
        ) async {
          await _withPeopleScreen(tester, (screen) async {
            const locale = Locale('ru');
            screen.people = [_anna(screen.now)];
            await screen.refreshField();
            final heading = peopleSectionText(_ruHeading);
            final profile = _RequestProfileCubit(
              Profile(id: screen.viewer, displayName: 'Viewer'),
            );
            addTearDown(profile.close);
            final presence = _FieldPeoplePresence();
            await screen.pump(
              locale: locale,
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<ProfileCubit>.value(value: profile),
                  BlocProvider<PresenceCubit>.value(value: presence),
                ],
                child: const FriendsScreen(),
              ),
            );
            expect(tester.takeException(), isNull);
            expect(find.byType(FriendsScreen), findsOneWidget);
            expect(find.text('Знакомый 0').hitTestable(), findsOneWidget);
            expect(
              heading.hitTestable(),
              findsNothing,
              reason:
                  'The section starts below the fold on a normal People visit',
            );
            await tester.pumpWidget(const SizedBox.shrink());

            final field = ConstellationCubit(
              case_: screen.field,
              viewer: Profile(id: screen.viewer),
            );
            final join = PostJoinNavigationCubit();
            final router = RootRouter(
              Logger.detached('FieldPeopleNavigationTest'),
              _RouteAuth(screen.viewer),
              _RouteSettings(),
              join,
            )..fieldShellOverride = constellationTabShell.page;
            final homePage = HomeRoute.page;
            final fieldPage = ConstellationRoute.page;
            final profilePage = ProfileRoute.page;
            ProfileRoute.page = PageInfo(
              ProfileRoute.name,
              builder: (_) => const SizedBox.shrink(),
            );
            HomeRoute.page = PageInfo(
              HomeRoute.name,
              builder: (_) => AutoTabsRouter(
                routes: [for (final spec in HomeTabSpec.all) spec.shell()],
                duration: Duration.zero,
                builder: (_, child) => child,
              ),
            );
            ConstellationRoute.page = PageInfo(
              ConstellationRoute.name,
              builder: (_) => BlocProvider.value(
                value: field,
                child: const Scaffold(body: ConstellationNoContactsBanner()),
              ),
            );
            tester.binding.platformDispatcher.defaultRouteNameTestValue =
                kPathConstellation;
            final originalNavigator = GetIt.I<AppNavigator>();
            GetIt.I.unregister<AppNavigator>();
            GetIt.I.registerSingleton<AppNavigator>(router);
            try {
              await tester.pumpWidget(
                MaterialApp.router(
                  locale: locale,
                  theme: TenturaTheme.light(),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: (_, child) => TenturaResponsiveScope(
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<ScreenCubit>.value(
                          value: screen.screenCubit,
                        ),
                        BlocProvider<ProfileCubit>.value(value: profile),
                        BlocProvider<PresenceCubit>.value(value: presence),
                      ],
                      child: child!,
                    ),
                  ),
                  routerConfig: router.config(
                    deepLinkBuilder: router.deepLinkBuilder,
                    deepLinkTransformer: router.deepLinkTransformer,
                    includePrefixMatches: false,
                  ),
                ),
              );
              final banner = find.byType(ConstellationNoContactsBanner);
              final buttons = find.descendant(
                of: banner,
                matching: find.byWidgetPredicate(
                  (widget) => widget is ButtonStyleButton,
                ),
              );
              await _pumpUntil(tester, () => buttons.evaluate().isNotEmpty);
              expect(buttons, findsNWidgets(2));
              if (viaBanner) {
                await tester.tap(buttons.first.hitTestable());
              } else {
                await GetIt.I<AppNavigator>()
                    .openPeopleWithoutAccounts()
                    .timeout(const Duration(seconds: 5));
              }
              await settlePersonSheet(tester);

              final l10n = lookupL10n(locale);
              expect(
                find.text(l10n.personCreateTitle, skipOffstage: false),
                findsNothing,
              );
              expect(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is TextField &&
                      widget.decoration?.labelText == l10n.personCreateName,
                  skipOffstage: false,
                ),
                findsNothing,
              );
              expect(find.byType(FriendsScreen), findsOneWidget);
              final viewport = find.ancestor(
                of: heading,
                matching: find.byType(Scrollable),
              );
              expect(
                heading.hitTestable(),
                findsOneWidget,
                reason:
                    'The Field invite opens People at the placeholder section',
              );
              final bounds = tester.getRect(viewport.first);
              final header = tester.getRect(heading);
              expect(header.top, greaterThanOrEqualTo(bounds.top));
              expect(header.bottom, lessThanOrEqualTo(bounds.bottom));
              expect(
                tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
                0,
              );
              final tabs = router.innerRouterOf<TabsRouter>(HomeRoute.name)!;
              expect(tabs.activeIndex, 4);
              expect(tabs.current.name, meTabShell.name);
              expect(tabs.stackRouterOfIndex(4)!.stackData.map((r) => r.name), [
                ProfileRoute.name,
                FriendsRoute.name,
              ]);
            } finally {
              await tester.pumpWidget(const SizedBox.shrink());
              GetIt.I.unregister<AppNavigator>();
              GetIt.I.registerSingleton<AppNavigator>(originalNavigator);
              tester.binding.platformDispatcher
                  .clearDefaultRouteNameTestValue();
              HomeRoute.page = homePage;
              ConstellationRoute.page = fieldPage;
              ProfileRoute.page = profilePage;
              router.dispose();
              await field.close();
            }
          }, friendCount: 30);
        },
      );
    }
  });

  testWidgets(
    'a person in People can be opened from a fresh session by tap and by Enter',
    (
      tester,
    ) async {
      const locale = Locale('ru');
      const copyLabel = 'Скопировать ссылку-приглашение для Anna K.';
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await _withPeopleScreen(
        tester,
        (screen) async {
          expect(screen.calls(_fieldQuery), isEmpty);
          screen.people = [_anna(screen.now)];
          await screen.pump(locale: locale, settle: false);

          final row = find.text('Anna K.');
          await _pumpUntil(tester, () => row.evaluate().isNotEmpty);
          expect(peopleSectionText(_ruHeading), findsOneWidget);
          expect(row.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          final context = tester.element(row);
          expect(MediaQuery.sizeOf(context), const Size(375, 667));
          expect(Localizations.localeOf(context), locale);
          final panel = find.byType(PhantomContextPanel);

          void expectOpenPanel() {
            expect(tester.takeException(), isNull);
            expect(panel, findsOneWidget);
            expect(find.descendant(of: panel, matching: row), findsWidgets);
          }

          tapPersonRowButton('Anna K.', excludeLabel: copyLabel);
          await settlePersonSheet(tester);
          expectOpenPanel();
          await tester.binding.handlePopRoute();
          await settlePersonSheet(tester);
          expect(panel, findsNothing);

          expect(row.hitTestable(), findsOneWidget);
          await tester.tap(row);
          await settlePersonSheet(tester);
          expectOpenPanel();
          await tester.binding.handlePopRoute();
          await settlePersonSheet(tester);
          expect(panel, findsNothing);

          final copy = _placeholderCopyAction(lookupL10n(locale));
          expect(copy.hitTestable(), findsOneWidget);
          await tester.tap(copy);
          await _pumpUntil(tester, () => clipboard.isNotEmpty);
          expect(clipboard, [inviteShareUri(_annaInvite).toString()]);
          expect(panel, findsNothing);
          expect(tester.takeException(), isNull);

          personRowButton('Anna K.', excludeLabel: copyLabel);
          await tabToPersonRow(tester, 'Anna K.', excludeLabel: copyLabel);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await settlePersonSheet(tester);
          expectOpenPanel();
        },
        withPersonNotes: true,
        preloadField: false,
      );
    },
  );

  group('Editing a placeholder note on a compact People screen', () {
    for (final (source, fromInvitations) in [
      ('People list', false),
      ('pending invitation', true),
    ]) {
      testWidgets(
        'the $source placeholder note stays above navigation and the phone keyboard',
        (tester) async {
          await _withPeopleScreen(tester, (screen) async {
            screen
              ..includeInvites = fromInvitations
              ..people = [
                _anna(screen.now, inviteDaysAgo: fromInvitations ? 8 : null),
              ];
            await screen.refreshField();
            await screen.pump(
              locale: personSheetLocale,
              child: personSheetHomeBranch(
                HomeTab.me,
                fromInvitations
                    ? const FriendsScreen(initialTab: kHomeTabInvitations)
                    : const FriendsScreen(),
              ),
            );

            final row = find.text('Anna K.');
            await _pumpUntil(tester, () => row.evaluate().isNotEmpty);
            expect(row.hitTestable(), findsOneWidget);
            await tester.tap(row);
            await settlePersonSheet(tester);
            expect(
              find.byType(PhantomContextPanel),
              findsOneWidget,
              reason: 'Tapping the placeholder row opens its note sheet',
            );
            expect(
              tester.widget<TextField>(personNoteField).controller!.text,
              _placeholderNote,
            );
            expect(personSheetNav, findsOneWidget);
            await scrollPersonSheetTo(tester, personNoteSave);
            expectPersonControlAboveChrome(
              tester,
              personNoteSave,
              label: 'People Save',
            );
            await scrollPersonSheetTo(tester, personNoteField);
            expectPersonControlAboveChrome(
              tester,
              personNoteField,
              label: 'People note editor',
            );

            await focusPersonNoteWithKeyboard(tester);
            expectPersonControlAboveChrome(
              tester,
              personNoteField,
              label: 'Focused People note editor',
              keyboardOpen: true,
            );
            expectPersonControlAboveChrome(
              tester,
              personNoteSave,
              label: 'People Save',
              keyboardOpen: true,
            );
          }, withPersonNotes: true);
        },
      );
    }
  });

  group('Saved placeholder row layout and copy controls', () {
    testWidgets('one card groups the rows, with status before optional tags', (
      tester,
    ) async {
      await _withPeopleScreen(tester, (screen) async {
        await _loadSavedPlaceholders(screen);
        await screen.pump();

        final section = find.byType(PeopleWithoutAccounts);
        final card = _inside(section, find.byType(TenturaTechCard));
        expect(card, findsOneWidget);
        expect(_inside(card, find.byType(Divider)), findsOneWidget);
        expectPeopleSectionHeader(tester, _heading, 2);

        final anna = find.text('Anna K.');
        final boris = find.text('Boris');
        final annaRow = _personRow(tester, anna, otherName: 'Boris');
        final borisRow = _personRow(tester, boris, otherName: 'Anna K.');
        final tag = _inside(annaRow, find.byType(PersonTagChip));
        expect(tag, findsOneWidget);
        expect(_inside(tag, find.text(_neighbours.name)), findsOneWidget);
        expect(_inside(borisRow, find.byType(PersonTagChip)), findsNothing);
        for (final (row, name, label) in [
          (annaRow, anna, screen.l10n.personPanelInviteAge(3)),
          (borisRow, boris, 'Not invited'),
        ]) {
          final status = _inside(row, find.byType(TenturaStatusText));
          expect(status, findsOneWidget);
          expect(_inside(status, find.text(label)), findsOneWidget);
          expect(
            tester.getTopLeft(status).dy,
            greaterThan(tester.getTopLeft(name).dy),
          );
          if (row == annaRow) {
            expect(
              tester.getTopLeft(tag).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(status).dy),
            );
          }
        }
        final rows = _inside(card, find.byType(TenturaListRow));
        expect(rows, findsNWidgets(2));
        for (final name in [anna, boris]) {
          expect(find.ancestor(of: name, matching: rows), findsOneWidget);
        }
      });
    });

    testWidgets('a placeholder leads with a list-size initials avatar', (
      tester,
    ) async {
      await _withPeopleScreen(tester, (screen) async {
        await _loadSavedPlaceholders(screen);
        await screen.pump();

        final name = find.text('Anna K.');
        expect(name, findsOneWidget);
        expect(
          _inside(find.byType(PeopleWithoutAccounts), find.text('AK')),
          findsOneWidget,
        );
        final row = find.ancestor(
          of: name,
          matching: find.byType(TenturaListRow),
        );
        expect(row, findsOneWidget);
        final leading = tester.widget<TenturaListRow>(row).leading;
        expect(leading, isNotNull);
        final avatar = find.byWidget(leading!);
        expect(
          tester.getSize(avatar),
          Size.square(tester.element(row).tt.avatarSize),
        );
        expect(
          _inside(avatar, find.text('AK'), matchRoot: true),
          findsOneWidget,
        );
        expect(
          tester.getTopRight(avatar).dx,
          lessThan(tester.getTopLeft(name).dx),
        );
      });
    });

    testWidgets('placeholder and account names share the row title style', (
      tester,
    ) async {
      await _withPeopleScreen(tester, (screen) async {
        await _loadSavedPlaceholders(screen);
        final profile = _RequestProfileCubit(Profile(id: screen.viewer));
        addTearDown(profile.close);
        await screen.pump(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: profile),
              BlocProvider<PresenceCubit>.value(value: _FieldPeoplePresence()),
            ],
            child: const FriendsScreen(),
          ),
        );

        final placeholder = find.text('Anna K.');
        final account = _inside(
          find.byType(NetworkPersonCard),
          find.text('Знакомый 0'),
        );
        expect(placeholder, findsOneWidget);
        expect(account, findsOneWidget);
        final theme = Theme.of(tester.element(placeholder));
        final placeholderStyle = tester.widget<Text>(placeholder).style;
        expect(placeholderStyle, tester.widget<Text>(account).style);
        expect(
          placeholderStyle,
          TenturaText.titleSmall(theme.colorScheme.onSurface),
        );
        expect(placeholderStyle, isNot(theme.textTheme.titleMedium));
      }, friendCount: 1);
    });

    for (final (locale, label) in [
      (const Locale('en'), 'Copy invitation link for Anna K.'),
      (const Locale('ru'), 'Скопировать ссылку-приглашение для Anna K.'),
    ]) {
      testWidgets(
        'copy uses text at 400 px and a named icon at 399 px (${locale.languageCode})',
        (
          tester,
        ) async {
          await _withPeopleScreen(tester, (screen) async {
            screen.people = [_anna(screen.now)];
            await screen.refreshField();
            final textButton = find.widgetWithText(
              TextButton,
              lookupL10n(locale).personCopyLink,
            );
            await screen.pumpSavedPeople(locale: locale);
            expect(textButton, findsOneWidget);
            expect(_copyIconButton(), findsNothing);

            // Read the translation catalog as data so these red tests do not
            // depend on a generated getter that does not exist yet.
            final template = _catalogFor(
              locale.languageCode,
            )['personCopyLinkFor'];
            expect(
              template,
              label.replaceFirst('Anna K.', '{name}'),
              reason:
                  'The catalog must provide a translatable copy label with a name placeholder.',
            );
            final localizedLabel = (template as String).replaceFirst(
              '{name}',
              'Anna K.',
            );
            final compact = _copyIconButton();
            await screen.resize(const Size(390, 844));
            await screen.pumpSavedPeople(locale: locale);
            expect(compact, findsOneWidget);
            expect(textButton, findsNothing);
            final target = tester.getSize(compact);
            expect(target.width, greaterThanOrEqualTo(48));
            expect(target.height, greaterThanOrEqualTo(48));
            expect(find.bySemanticsLabel(localizedLabel), findsOneWidget);

            // Change the row width independently of the desktop window.
            await screen.resize(const Size(1440, 900));
            await screen.pumpSavedPeople(locale: locale);
            final section = find.byType(PeopleWithoutAccounts);
            final row = _inside(section, find.byType(TenturaListRow));
            final surroundingWidth =
                tester.getSize(section).width - tester.getSize(row).width;
            for (final (width, showsText) in [(400.0, true), (399.0, false)]) {
              await screen.pumpSavedPeople(
                locale: locale,
                width: width + surroundingWidth,
              );
              expect(tester.getSize(row).width, closeTo(width, 0.001));
              expect(textButton, showsText ? findsOneWidget : findsNothing);
              expect(compact, showsText ? findsNothing : findsOneWidget);
            }
          }, surface: const Size(1440, 900));
        },
      );
    }

    testWidgets(
      'copying on a phone does not open the person, but tapping the name does',
      (
        tester,
      ) async {
        final clipboard = _recordClipboard(tester);
        await _withPeopleScreen(
          tester,
          (screen) async {
            await _loadSavedPlaceholders(screen);
            await screen.pump();

            final anna = find.text('Anna K.');
            final row = _personRow(tester, anna, otherName: 'Boris');
            final copy = _inside(row, _placeholderCopyAction(screen.l10n));
            final panel = find.byType(PhantomContextPanel);
            expect(copy, findsOneWidget);
            final usedIcon = tester.widget(copy) is IconButton;
            expect(screen.calls('PhantomInviteEnsure'), isEmpty);
            await tester.ensureVisible(copy);
            await tester.tap(copy);
            await _pumpUntil(tester, () => clipboard.isNotEmpty);
            await tester.pumpAndSettle();
            expect(
              screen.calls('PhantomInviteEnsure').map((call) => call.variables),
              [
                {'id': _annaId},
              ],
            );
            expect(clipboard, [inviteShareUri(_annaInvite).toString()]);
            expect(panel, findsNothing);
            expect(
              _inside(
                find.byType(SnackBar),
                find.text(
                  'The link has been copied to the clipboard',
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );

            await tester.tap(anna);
            await settlePersonSheet(tester);
            expect(panel, findsOneWidget);
            expect(_inside(panel, anna), findsOneWidget);
            expect(screen.calls('PhantomInviteEnsure'), hasLength(1));
            expect(
              usedIcon,
              isTrue,
              reason: 'The phone copy action is an icon button',
            );
          },
          surface: const Size(390, 844),
          withPersonNotes: true,
        );
      },
    );

    for (final (code, joining) in [(1007, true), (500, false)]) {
      testWidgets(
        joining
            ? 'joining feedback is informational and copy becomes available again'
            : 'failed copy shows error feedback and copy becomes available again',
        (tester) async {
          final clipboard = _recordClipboard(tester);
          await _withPeopleScreen(tester, (screen) async {
            GetIt.I.registerSingleton<Logger>(Logger('PeopleCopyFeedbackTest'));
            screen
              ..people = [_anna(screen.now)]
              ..ensureError = code;
            await screen.refreshField();

            final textButton = find.widgetWithText(
              TextButton,
              screen.l10n.personCopyLink,
            );
            final iconButton = _copyIconButton();
            final snack = find.byType(SnackBar);
            final message = joining
                ? 'Anna K. is joining right now'
                : screen.l10n.errorGenericAction;
            final requests = <Map<String, String>>[];
            for (final (size, compact) in [
              (const Size(1440, 900), false),
              (const Size(390, 844), true),
            ]) {
              await screen.resize(size);
              await screen.pumpSavedPeople();
              // Exercise the legacy text control on a phone too so feedback
              // is verified before asserting the new icon variant.
              final copy = _placeholderCopyAction(screen.l10n);
              expect(copy, findsOneWidget);
              await tester.tap(copy);
              await _pumpUntil(tester, () => snack.evaluate().isNotEmpty);
              await tester.pump(const Duration(milliseconds: 300));
              expect(
                _inside(snack, find.text(message, findRichText: true)),
                findsOneWidget,
              );
              final context = tester.element(copy);
              final theme = Theme.of(context);
              expect(
                tester.widget<SnackBar>(snack).backgroundColor,
                joining
                    ? theme.snackBarTheme.backgroundColor
                    : theme.colorScheme.errorContainer,
              );
              requests.add({'id': _annaId});
              expect(
                screen
                    .calls('PhantomInviteEnsure')
                    .map((call) => call.variables),
                requests,
              );
              expect(clipboard, isEmpty);
              if (compact) {
                expect(iconButton, findsOneWidget);
                expect(
                  tester.widget<IconButton>(iconButton).onPressed,
                  isNotNull,
                );
              } else {
                expect(textButton, findsOneWidget);
                expect(
                  tester.widget<TextButton>(textButton).onPressed,
                  isNotNull,
                );
              }
              ScaffoldMessenger.of(context).removeCurrentSnackBar();
              await tester.pumpAndSettle();
            }
          }, surface: const Size(390, 844));
        },
      );
    }

    for (final size in [const Size(390, 844), const Size(1440, 900)]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'the tagged and invited placeholder section fits at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name} mode',
          (
            tester,
          ) async {
            await _withPeopleScreen(tester, (screen) async {
              await _loadSavedPlaceholders(screen);
              await screen.pump(brightness: brightness);
              final section = find.byType(PeopleWithoutAccounts);
              expect(_inside(section, find.text('Anna K.')), findsOneWidget);
              expect(_inside(section, find.text('Boris')), findsOneWidget);
              expect(
                _inside(section, find.text(_neighbours.name)),
                findsOneWidget,
              );
              expect(
                _inside(
                  section,
                  find.text(screen.l10n.personPanelInviteAge(3)),
                ),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
              expect(
                _inside(section, find.byType(TenturaListRow)),
                findsNWidgets(2),
              );
            }, surface: size);
          },
        );
      }
    }

    testWidgets(
      'Russian placeholder status and tags fit a small phone with larger text',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        const viewport = Size(375, 667);
        await _withPeopleScreen(tester, (screen) async {
          await screen.resize(viewport);
          await _loadSavedPlaceholders(screen);
          await screen.pump(
            locale: locale,
            textScaler: const TextScaler.linear(1.3),
          );
          final section = find.byType(PeopleWithoutAccounts);
          final context = tester.element(section);
          expect(MediaQuery.sizeOf(context), viewport);
          expect(
            MediaQuery.textScalerOf(context).scale(10),
            closeTo(13, 0.001),
          );
          expectPeopleSectionHeader(tester, _ruHeading, 2);
          expect(
            _inside(section, find.text('Приглашение не отправлено')),
            findsOneWidget,
          );
          expect(
            _inside(
              section,
              find.text(lookupL10n(locale).personPanelInviteAge(3)),
            ),
            findsOneWidget,
          );
          expect(_inside(section, find.text(_neighbours.name)), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(
            _inside(section, find.byType(TenturaListRow)),
            findsNWidgets(2),
          );
        });
      },
    );
  });

  group('People who are not on Tentura yet', () {
    testWidgets('saved placeholders share one card under a neutral count', (
      tester,
    ) async {
      await _withPeopleScreen(tester, (screen) async {
        screen.people = [
          _anna(screen.now, inviteDaysAgo: 3),
          constellationPhantomWire(_borisId, 'Boris', now: screen.now),
        ];
        await screen.refreshField();
        await screen.pump();

        expect(tester.takeException(), isNull);
        final section = find.byType(PeopleWithoutAccounts);
        expect(section, findsOneWidget);
        final header = expectPeopleSectionHeader(
          tester,
          screen.l10n.peopleWithoutAccounts,
          2,
        );
        final card = expectPeopleSectionCard(tester, [
          find.text('Anna K.'),
          find.text('Boris'),
        ]);
        expect(find.descendant(of: section, matching: header), findsOneWidget);
        expect(find.descendant(of: section, matching: card), findsOneWidget);
        expect(
          find.descendant(of: section, matching: find.byType(TenturaTechCard)),
          findsOneWidget,
        );
        expectPeopleVerticalOrder(tester, [header, card]);
      });
    });

    testWidgets('lists both active people with their own tags and invite status '
        'and hides the section when the Field has none', (tester) async {
      await _withPeopleScreen(tester, (screen) async {
        await screen.pump();
        expect(
          find.text(lookupL10n(const Locale('en')).friendsTitle),
          findsOneWidget,
        );
        expect(peopleSectionText(_heading), findsNothing);

        screen.people = [
          _anna(screen.now, inviteDaysAgo: 3),
          constellationPhantomWire(_borisId, 'Boris', now: screen.now),
        ];
        await screen.refreshField();
        // The snapshot stream can notify after the refresh helper pumps.
        await tester.pumpAndSettle();
        expect(
          [
            peopleSectionText(_heading),
            find.text('Anna K.'),
            find.text('Boris'),
            find.text(_neighbours.name),
            find.textContaining('invite sent 3 days ago'),
            find.textContaining(_notInvited),
          ].map((finder) => finder.evaluate().length),
          everyElement(1),
          reason:
              'The active Field entries should produce a heading, two names, '
              'Anna’s tag, a live invite age and a distinct uninvited status.',
        );
        final annaRow = _personRow(
          tester,
          find.text('Anna K.'),
          otherName: 'Boris',
        );
        final borisRow = _personRow(
          tester,
          find.text('Boris'),
          otherName: 'Anna K.',
        );
        expect(
          find.descendant(of: annaRow, matching: find.text(_neighbours.name)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: annaRow,
            matching: find.textContaining('invite sent 3 days ago'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: borisRow,
            matching: find.textContaining(_notInvited),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: borisRow,
            matching: find.textContaining('invite sent'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: borisRow, matching: find.text(_neighbours.name)),
          findsNothing,
        );
        expect(find.textContaining(_internalWord), findsNothing);
      });
    });

    testWidgets('shows the translated section heading on a narrow phone', (
      tester,
    ) async {
      await _withPeopleScreen(tester, (screen) async {
        screen.people = [_anna(screen.now)];
        await screen.refreshField();
        await screen.pump(locale: const Locale('ru'));

        expect(
          find.text(lookupL10n(const Locale('ru')).friendsTitle),
          findsOneWidget,
        );
        expect(peopleSectionText(_ruHeading).hitTestable(), findsOneWidget);
        expect(find.text('Anna K.'), findsOneWidget);
        expect(find.textContaining(_notInvited), findsOneWidget);
        expect(find.textContaining(_internalWord), findsNothing);
        expect(tester.takeException(), isNull);
      });
    });

    test(
      'the People section heading is available in both language resources',
      () {
        Map<String, dynamic> messages(String language) =>
            jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                as Map<String, dynamic>;

        final en = messages('en');
        final ru = messages('ru');
        final headingKeys = [
          for (final entry in en.entries)
            if (!entry.key.startsWith('@') && entry.value == _heading)
              entry.key,
        ];
        expect(headingKeys, isNotEmpty);
        expect(headingKeys.map((key) => ru[key]), contains(_ruHeading));
        final englishKeys = en.keys.where((key) => !key.startsWith('@'));
        final russianKeys = ru.keys.where((key) => !key.startsWith('@'));
        expect(russianKeys, unorderedEquals(englishKeys));
        expect(
          [
            for (final key in englishKeys) en[key],
            for (final key in russianKeys) ru[key],
          ].whereType<String>().where(_internalWord.hasMatch),
          isEmpty,
        );
      },
    );

    testWidgets('Copy link copies the link for the selected row', (
      tester,
    ) async {
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await _withPeopleScreen(tester, (screen) async {
        screen.people = [
          constellationPhantomWire(_borisId, 'Boris', now: screen.now),
          _anna(screen.now),
        ];
        await screen.refreshField();
        await screen.pumpSavedPeople();

        final anna = find.text('Anna K.');
        expect(anna, findsOneWidget);
        expect(find.text('Boris'), findsOneWidget);
        final copyLabel = find.textContaining(
          RegExp(r'^Copy (invite )?link$', caseSensitive: false),
        );
        expect(copyLabel, findsNWidgets(2));
        final annaCopy = find.descendant(
          of: _personRow(tester, anna, otherName: 'Boris'),
          matching: copyLabel,
        );
        expect(annaCopy, findsOneWidget);
        expect(screen.calls('PhantomInviteEnsure'), isEmpty);
        expect(clipboard, isEmpty);
        await tester.ensureVisible(annaCopy);
        await tester.tap(annaCopy);
        await _pumpUntil(tester, () => clipboard.isNotEmpty);

        expect(
          screen.calls('PhantomInviteEnsure').map((call) => call.variables),
          [
            {'id': _annaId},
          ],
        );
        expect(clipboard, [inviteShareUri(_annaInvite).toString()]);
        expect(Uri.parse(clipboard.single).path, '/invite/$_annaInvite');
      }, surface: const Size(1440, 900));
    });
  });

  testWidgets(
    'My People uses the Russian status for a person without an account',
    (tester) async {
      await _withPeopleScreen(tester, (screen) async {
        screen.people = [_anna(screen.now)];
        await screen.refreshField();
        await screen.pump(locale: const Locale('ru'));
        expect(find.text('Anna K.'), findsOneWidget);
        expect(peopleSectionText(_ruHeading), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    },
  );

  for (final rotate in [false, true]) {
    testWidgets(
      rotate
          ? 'Pending replaces a rotated personal link without increasing the badge'
          : 'Pending lists the first personal link without reopening My People',
      (tester) async {
        final clipboard = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard.add((call.arguments as Map)['text'] as String);
            }
            return null;
          });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );

        await _withPeopleScreen(tester, (screen) async {
          screen
            ..includeInvites = true
            ..personalInvite = rotate ? _annaInvite : null
            ..storePersonalLinkWrites = true
            ..people = [_anna(screen.now, inviteDaysAgo: rotate ? 8 : null)];
          await screen.refreshField();
          await screen.pump(
            child: const FriendsScreen(initialTab: kHomeTabInvitations),
          );
          await _pumpUntil(
            tester,
            () => find.text('Clara').evaluate().isNotEmpty,
          );
          expect(find.text('Clara'), findsOneWidget);
          expect(_invitesTab(screen.l10n, rotate ? 2 : 1), findsOneWidget);
          expect(find.text('Anna K.'), rotate ? findsOneWidget : findsNothing);

          if (rotate) {
            await tester.tap(find.text('Anna K.'));
            await tester.pumpAndSettle();
            final action = find.text(screen.l10n.personPanelNewLink);
            expect(action, findsOneWidget);
            await tester.ensureVisible(action);
            await tester.tap(action);
            await tester.pumpAndSettle();
            await tester.tap(
              find.descendant(
                of: find.bySubtype<AlertDialog>(),
                matching: find.byType(FilledButton),
              ),
            );
          } else {
            await tester.tap(
              find.widgetWithText(Tab, screen.l10n.friendsTitle),
            );
            await tester.pumpAndSettle();
            final action = _placeholderCopyAction(screen.l10n);
            expect(action, findsOneWidget);
            await tester.ensureVisible(action);
            await tester.tap(action);
          }

          final newInvite = rotate ? _rotatedAnnaInvite : _annaInvite;
          await _pumpUntil(tester, () => clipboard.isNotEmpty);
          expect(clipboard, [inviteShareUri(newInvite).toString()]);
          await tester.pumpAndSettle();
          if (rotate) {
            final action = find.text(screen.l10n.personPanelNewLink);
            Navigator.of(tester.element(action)).pop();
            await tester.pumpAndSettle();
            await tester.tap(
              find.widgetWithText(Tab, screen.l10n.friendsTitle),
            );
            await tester.pumpAndSettle();
          }
          await tester.tap(
            find
                .textContaining(screen.l10n.invitationScreenTitle)
                .hitTestable(),
          );
          await tester.pumpAndSettle();
          await _pumpUntil(
            tester,
            () => find.text('Anna K.').evaluate().isNotEmpty,
          );
          expect(find.text('Clara'), findsOneWidget);
          expect(find.text('Anna K.'), findsOneWidget);
          expect(_invitesTab(screen.l10n, 2), findsOneWidget);

          // The visible row's Delete action must act on the replacement link.
          if (rotate) {
            await chooseInviteMenuAction(
              tester,
              pendingInviteRow(find.text('Anna K.')),
              find.text(screen.l10n.buttonDelete),
            );
            await tester.tap(find.text(screen.l10n.buttonRemoveInvite));
            await _pumpUntil(
              tester,
              () => _invitesTab(screen.l10n, 1).evaluate().isNotEmpty,
            );
            expect(
              screen
                  .calls('InvitationDeleteById')
                  .map((call) => call.variables['id']),
              [newInvite],
            );
            expect(find.text('Anna K.'), findsNothing);
            expect(_invitesTab(screen.l10n, 1), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        });
      },
    );
  }

  group('Pending invitations for people without accounts', () {
    test(
      'Pending includes old personal links and excludes old ordinary and accepted links',
      () async {
        final sent = <WireSent>[];
        final now = DateTime.timestamp();
        final fresh = now.subtract(const Duration(days: 1));
        final old = now.subtract(const Duration(days: 8, hours: 1));
        final invites = [
          _inviteJson('Iexpired00001', old, name: 'Expired ordinary invite'),
          _inviteJson(_annaInvite, old, phantomId: _annaId),
          _inviteJson(_ordinaryInvite, fresh, name: 'Clara'),
          _inviteJson('Iclaimed00001', fresh, phantomId: _borisId)
            ..['invited_id'] = 'Ujoined000001'
            ..['accepted_at'] = now.toIso8601String(),
        ];
        late Map<String, ValueNode> whereByAlias;
        WireSent pendingRequest() =>
            sent.singleWhere((call) => call.operationName == _invitationsQuery);
        await withRemoteWire(
          {
            'InvitationTtl': _ttl,
            _invitationsQuery: _invitationQueryResult(
              pending: invites,
              pendingCount: invites.length,
            ),
          },
          sent,
          (remote) async {
            final repository = InvitationRepository(remote);
            addTearDown(repository.dispose);
            final result = await repository.fetchMine();
            expect(
              {
                'pending IDs': result.pending.map((row) => row.id).toList(),
                'pending count': result.pendingCount,
              },
              {
                'pending IDs': [_annaInvite, _ordinaryInvite],
                'pending count': 2,
              },
              reason:
                  'Apply the sent list and aggregate filters to the same '
                  'fresh, expired and accepted invitation records.',
            );

            final call = pendingRequest();
            final cutoff = call.variables.entries.singleWhere(
              (entry) =>
                  entry.value is String &&
                  DateTime.tryParse(entry.value as String) != null,
            );
            final expected = unorderedEquals([
              {
                'invited_id': {'_is_null': true},
              },
              {
                '_or': unorderedEquals([
                  {
                    'created_at': {'_gt': '\$${cutoff.key}'},
                  },
                  {
                    'phantom_id': {'_is_null': false},
                  },
                ]),
              },
            ]);
            expect(
              whereByAlias.map(
                (alias, where) => MapEntry(alias, _andPredicates(where)),
              ),
              {
                'pending': expected,
                'pending_count': expected,
              },
            );
          },
          selectResponse: (query, data) {
            if (!data.containsKey('pending')) return data;
            final operation = parseString(
              query,
            ).definitions.whereType<OperationDefinitionNode>().single;
            whereByAlias = {
              for (final field
                  in operation.selectionSet.selections.whereType<FieldNode>())
                if (field.alias?.value case 'pending' || 'pending_count')
                  field.alias!.value: field.arguments
                      .singleWhere((arg) => arg.name.value == 'where')
                      .value,
            };
            final variables = pendingRequest().variables;
            Iterable<Map<String, dynamic>> matching(String alias) {
              final filter =
                  _value(whereByAlias[alias]!) as Map<String, Object?>;
              return invites.where(
                (row) => _matchesWhere(filter, row, variables),
              );
            }

            return _invitationQueryResult(
              pending: matching('pending').toList(),
              pendingCount: matching('pending_count').length,
            );
          },
        );
      },
    );

    test(
      'the invitation fragment requests the linked person id and the repository delivers it',
      () async {
        final fixture = _PeopleWire()..includeInvites = true;
        final fragmentFields = <String>[];
        await withRemoteWire(
          const {},
          fixture.sent,
          (remote) async {
            final repository = InvitationRepository(remote);
            addTearDown(repository.dispose);
            final result = await repository.fetchMine();
            expect(result.pending.map((row) => row.id), [
              _annaInvite,
              _ordinaryInvite,
            ]);
            expect(result.pending.first.addresseeName, isNull);
            expect(
              {
                'selectsLinkedPerson': fragmentFields.contains('phantom_id'),
                'linkedPersonIds': result.pending
                    .map((row) => row.phantomId)
                    .toList(),
              },
              {
                'selectsLinkedPerson': true,
                'linkedPersonIds': [_annaId, null],
              },
            );
          },
          responseFor: fixture.respond,
          selectResponse: (query, data) {
            if (!data.containsKey('pending')) return data;
            final fragment = parseString(query).definitions
                .whereType<FragmentDefinitionNode>()
                .singleWhere((node) => node.name.value == 'InvitationRow');
            fragmentFields.addAll(
              fragment.selectionSet.selections.whereType<FieldNode>().map(
                (node) => node.name.value,
              ),
            );
            if (fragmentFields.contains('phantom_id')) return data;
            return {
              ...data,
              'pending': [
                for (final row in data['pending'] as List<Map<String, dynamic>>)
                  {...row}..remove('phantom_id'),
              ],
            };
          },
        );
      },
    );

    testWidgets('Pending names personal and ordinary invites without repeating '
        'the tab count or showing an expiry for the personal link', (
      tester,
    ) async {
      await _withInvites(tester, (screen) async {
        final pending = find.byKey(const ValueKey('invites-segment-pending'));
        final pendingCount = find.descendant(
          of: pending,
          matching: find.textContaining(RegExp(r'\b2\b')),
          matchRoot: true,
        );

        expect(_invitesTab(screen.l10n, 2), findsOneWidget);
        expect(find.text('Clara'), findsOneWidget);
        expect(
          (
            named: find.text('Anna K.').evaluate().length,
            untitled: find
                .text(screen.l10n.friendsInvitePendingUntitled)
                .evaluate()
                .length,
            count: pendingCount.evaluate().length,
          ),
          (named: 1, untitled: 0, count: 0),
        );
        expect(
          find.descendant(
            of: _linkedInviteRow(tester),
            matching: find.textContaining(
              RegExp(
                'expir|valid (for|until)|days? left',
                caseSensitive: false,
              ),
            ),
          ),
          findsNothing,
        );
        expect(find.textContaining(_internalWord), findsNothing);
      });
    });

    testWidgets('opening a personal invite shows the person panel while an '
        'ordinary invite opens the share dialog', (tester) async {
      await _withInvites(tester, (screen) async {
        await tester.tap(find.text('Clara'));
        await tester.pumpAndSettle();
        expect(find.byType(ShareCodeDialog), findsOneWidget);
        Navigator.of(tester.element(find.byType(ShareCodeDialog))).pop();
        await tester.pumpAndSettle();

        await tester.tap(_linkedInviteTitle());
        await tester.pumpAndSettle();

        expect(
          (
            status: find
                .text('$_heading · invite sent 8 days ago')
                .evaluate()
                .length,
            shareDialogs: find.byType(ShareCodeDialog).evaluate().length,
          ),
          (status: 1, shareDialogs: 0),
        );
        expect(find.text('Anna K.'), findsWidgets);
        expect(find.textContaining(_internalWord), findsNothing);
      });
    });

    testWidgets('deleting the pending link keeps the person and changes their '
        'status to uninvited', (tester) async {
      await _withInvites(tester, (screen) async {
        await chooseInviteMenuAction(
          tester,
          pendingInviteRow(_linkedInviteTitle()),
          find.text(screen.l10n.buttonDelete),
        );
        final confirm = find.text(screen.l10n.buttonRemoveInvite);
        expect(confirm, findsOneWidget);
        await tester.tap(confirm);

        await _pumpUntil(
          tester,
          () => _invitesTab(screen.l10n, 1).evaluate().isNotEmpty,
        );
        expect(
          screen.calls('InvitationDeleteById').map((call) => call.variables),
          [
            {'id': _annaInvite},
          ],
        );
        expect(screen.calls('PhantomDelete'), isEmpty);
        expect(_linkedInviteTitle(), findsNothing);
        expect(find.text('Clara'), findsOneWidget);

        await tester.tap(find.widgetWithText(Tab, screen.l10n.friendsTitle));
        await tester.pumpAndSettle();
        await _pumpUntil(
          tester,
          () => find.textContaining(_notInvited).evaluate().isNotEmpty,
        );
        expect(peopleSectionText(_heading), findsOneWidget);
        expect(find.text('Anna K.'), findsOneWidget);
        expect(find.textContaining(_notInvited), findsOneWidget);
        expect(find.textContaining('invite sent'), findsNothing);
      });
    });

    testWidgets(
      'revoking a forwarded invite leaves the person linkable and keeps the lapsed row in the Forwards count',
      (tester) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        Future<void> finishAnimation() async {
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
        }

        final server = await tester.runAsync(
          () => ProductionReceiptTransport.start(
            serverFixture: 'test/support/placeholder_invite_transport.dart',
          ),
        );
        if (server == null) return; // runAsync reports startup errors.
        addTearDown(server.close);
        final deletions = <({Object? id, Object? result})>[];
        final operations = <String>[];
        http.Client transport() => MockClient((request) async {
          if (request.url.path.endsWith('/session/access-token')) {
            return http.Response(
              jsonEncode({
                'subject': _liveViewer,
                'access_token': 'test-token',
                'expires_in': 3600,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final operation = body['operationName'] as String;
          final response = await server.graphql(
            _liveViewer,
            body,
            path: request.url.path,
          );
          expect(
            response.statusCode,
            200,
            reason: '$operation ${request.url.path}: ${response.body}',
          );
          operations.add(operation);
          final payload = jsonDecode(response.body) as Map<String, dynamic>;
          final errors = payload['errors'];
          // Preserve the server's admission response so the real client can
          // apply its normal read backoff, rather than throwing in transport.
          if (errors is List<Object?> &&
              errors.isNotEmpty &&
              errors.every(
                (error) => switch (error) {
                  {
                    'extensions': {
                      'code': '1704',
                      'retryAfterMs': final int delay,
                    },
                  }
                      when delay > 0 =>
                    true,
                  _ => false,
                },
              )) {
            return response;
          }
          expect(errors, isNull, reason: '$operation failed');
          if (operation == 'InvitationDeleteById') {
            deletions.add((
              id: (body['variables'] as Map)['id'],
              result: (payload['data'] as Map?)?['invitationDelete'],
            ));
          }
          return response;
        });
        await _withPeopleScreen(
          tester,
          (screen) async {
            final people = PhantomRepository(screen.remote);
            final annaId = await people.create(name: 'Anna K.');
            final borisId = await people.create(name: 'Boris');
            final oldLink = await people.forwardRequest(
              phantomId: annaId,
              beaconId: _requestId,
            );
            await people.forwardRequest(
              phantomId: borisId,
              beaconId: _requestId,
            );
            await screen.refreshField(verifyFixture: false);

            await _showRequestForwards(tester, locale, screen, (count) {
              expect(
                find.text(l10n.placeholderForwardPending),
                findsNWidgets(2),
              );
              expect(count, 2);
            });
            await screen.pump(
              locale: locale,
              child: const FriendsScreen(initialTab: kHomeTabInvitations),
              settle: false,
            );
            final inviteName = find.text('Anna K.');
            await _pumpUntil(
              tester,
              () => inviteName.evaluate().isNotEmpty,
              attempts: 200,
            );
            expect(inviteName, findsOneWidget);
            expect(_invitesTab(l10n, 2), findsOneWidget);
            await tester.tap(inviteName);
            await finishAnimation();
            final panel = find.byType(PhantomContextPanel);
            Finder inPanel(String text) =>
                find.descendant(of: panel, matching: find.text(text));
            final liveStatus =
                '${l10n.constellationPhantomStatus} · ${l10n.personPanelInviteAge(0)}';
            expect(inPanel(liveStatus), findsOneWidget);
            await tester.tap(
              find.descendant(
                of: panel,
                matching: find.byTooltip(l10n.buttonClose),
              ),
            );
            await finishAnimation();

            final inviteRow = pendingInviteRow(inviteName);
            final menu = inviteRowMenu(inviteRow);
            await tester.ensureVisible(menu);
            await _pumpUntil(
              tester,
              () => menu.hitTestable().evaluate().isNotEmpty,
              attempts: 200,
            );
            await chooseInviteMenuAction(
              tester,
              inviteRow,
              find.text(l10n.buttonDelete),
            );
            await tester.tap(find.text(l10n.buttonRemoveInvite));
            await _pumpUntil(
              tester,
              () => _invitesTab(l10n, 1).evaluate().isNotEmpty,
              attempts: 200,
            );
            expect(_invitesTab(l10n, 1), findsOneWidget);
            expect(inviteName, findsNothing);
            expect(deletions, [(id: oldLink.pathSegments.last, result: true)]);
            final deleteIndex = operations.lastIndexOf('InvitationDeleteById');

            await tester.tap(find.widgetWithText(Tab, l10n.friendsTitle));
            await finishAnimation();
            await _pumpUntil(
              tester,
              () => inviteName.evaluate().isNotEmpty,
              attempts: 200,
            );
            expect(inviteName, findsOneWidget);
            await tester.tap(inviteName);
            await _pumpUntil(
              tester,
              () => inPanel(
                l10n.constellationPhantomStatus,
              ).evaluate().isNotEmpty,
              attempts: 200,
            );
            await finishAnimation();
            expect(inPanel('Anna K.'), findsOneWidget);
            expect(inPanel(l10n.constellationPhantomStatus), findsOneWidget);
            expect(inPanel(liveStatus), findsNothing);
            expect(inPanel(oldLink.toString()), findsNothing);
            final createLink = find.descendant(
              of: panel,
              matching: find.widgetWithText(
                OutlinedButton,
                l10n.personCreateCopyInvite,
              ),
            );
            await tester.ensureVisible(createLink);
            expect(
              tester.widget<OutlinedButton>(createLink).onPressed,
              isNotNull,
            );
            expect(tester.takeException(), isNull);
            final close = find.descendant(
              of: panel,
              matching: find.byTooltip(l10n.buttonClose),
            );
            await tester.ensureVisible(close);
            await tester.tap(close);
            await _pumpUntil(
              tester,
              () => panel.evaluate().isEmpty,
              attempts: 200,
            );
            expect(panel, findsNothing);

            await _showRequestForwards(tester, locale, screen, (count) {
              expect(
                operations.skip(deleteIndex + 1),
                containsAll(['ConstellationFieldFetch', 'ForwardReasonsFetch']),
                reason:
                    'Both views re-read the server after the deletion response.',
              );
              Finder statusFor(String name, String status, String otherName) =>
                  find.descendant(
                    of: _personRow(
                      tester,
                      find.text(l10n.placeholderForwardName(name)),
                      otherName: l10n.placeholderForwardName(otherName),
                    ),
                    matching: find.text(status),
                  );
              expect(
                statusFor('Boris', l10n.placeholderForwardPending, 'Anna K.'),
                findsOneWidget,
              );
              expect(
                {
                  'lapsed status on Anna’s forward': statusFor(
                    'Anna K.',
                    l10n.placeholderForwardLapsed,
                    'Boris',
                  ).evaluate().length,
                  'pending rows': find
                      .text(l10n.placeholderForwardPending)
                      .evaluate()
                      .length,
                  'Forwards badge': count,
                },
                {
                  'lapsed status on Anna’s forward': 1,
                  'pending rows': 1,
                  'Forwards badge': 2,
                },
              );
            });
          },
          liveTransport: transport,
          viewer: _liveViewer,
        );
      },
      tags: ['pg'],
    );
  });

  testWidgets('opening a tag in the manager lists its members with and '
      'without accounts', (tester) async {
    await _withPeopleScreen(tester, (screen) async {
      screen.people = [
        _anna(screen.now),
        constellationPhantomWire(_borisId, 'Boris', now: screen.now),
      ];
      await screen.refreshField();

      final router = RootStackRouter.build(
        routes: [
          AutoRoute(
            page: PeopleTagsRoute.page,
            path: kPathPeopleTags,
            initial: true,
          ),
          AutoRoute(page: PeopleTagRoute.page, path: kPathPeopleTag),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          locale: const Locale('ru'),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router.config(),
          builder: (_, child) =>
              TenturaResponsiveScope(child: child ?? const SizedBox.shrink()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PeopleTagsScreen), findsOneWidget);
      expect(find.byType(PeopleTagScreen), findsNothing);
      await tester.tap(find.widgetWithText(ListTile, _neighbours.name));
      await tester.pumpAndSettle();

      final detailScreen = find.byType(PeopleTagScreen);
      expect(detailScreen, findsOneWidget);
      expect(
        tester.widget<PeopleTagScreen>(detailScreen).tagId,
        _neighbours.id,
      );
      final memberList = find.descendant(
        of: detailScreen,
        matching: find.byType(ListView),
      );
      expect(memberList, findsOneWidget);
      Finder memberRow(Type type, String name) => find.descendant(
        of: memberList,
        matching: find.widgetWithText(type, name),
      );
      expect(
        memberRow(TenturaListRow, _realMember.displayName),
        findsOneWidget,
      );
      expect(
        find.descendant(of: memberList, matching: find.text('Boris')),
        findsNothing,
      );
      expect(memberRow(TenturaListRow, 'Anna K.'), findsOneWidget);
      expect(find.textContaining(_internalWord), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _loadSavedPlaceholders(_PeopleScreen screen) async {
  screen.people = [
    _anna(screen.now, inviteDaysAgo: 3),
    constellationPhantomWire(_borisId, 'Boris', now: screen.now),
  ];
  await screen.refreshField();
}

Finder _inside(Finder root, Finder matching, {bool matchRoot = false}) =>
    find.descendant(of: root, matching: matching, matchRoot: matchRoot);

Finder _copyIconButton() => find.widgetWithIcon(IconButton, Icons.content_copy);

Finder _placeholderCopyAction(L10n l10n) => _inside(
  find.byType(PeopleWithoutAccounts),
  find.byWidgetPredicate(
    (widget) => switch (widget) {
      IconButton(icon: Icon(icon: Icons.content_copy)) => true,
      TextButton(child: Text(:final data)) => data == l10n.personCopyLink,
      _ => false,
    },
  ),
);

List<String> _recordClipboard(WidgetTester tester) {
  final clipboard = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger
    ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return clipboard;
}

/// Scope each person's text and actions to the subtree before the next row.
Finder _personRow(
  WidgetTester tester,
  Finder name, {
  required String otherName,
}) {
  Element? row;
  tester.element(name).visitAncestorElements((ancestor) {
    final otherPerson = find.descendant(
      of: find.byElementPredicate((element) => identical(element, ancestor)),
      matching: find.text(otherName),
    );
    if (otherPerson.evaluate().isNotEmpty) return false;
    row = ancestor;
    return true;
  });
  expect(row, isNotNull, reason: 'The two names must render in separate rows.');
  return find.byElementPredicate((element) => identical(element, row));
}

Finder _invitesTab(L10n l10n, int count) => find.descendant(
  of: find.ancestor(
    of: find.descendant(
      of: find.byType(TenturaPrimaryTabBar),
      matching: find.text(l10n.invitationScreenTitle),
    ),
    matching: find.byType(Tab),
  ),
  matching: find.ancestor(
    of: find.text('$count'),
    matching: find.byType(TenturaCountBadge),
  ),
);

Finder _linkedInviteTitle() {
  final name = find.text('Anna K.');
  return name.evaluate().isNotEmpty
      ? name
      : find.text(lookupL10n(const Locale('en')).friendsInvitePendingUntitled);
}

Finder _linkedInviteRow(WidgetTester tester) =>
    _personRow(tester, _linkedInviteTitle(), otherName: 'Clara');

Future<void> _showRequestForwards(
  WidgetTester tester,
  Locale locale,
  _PeopleScreen people,
  void Function(int? count) check,
) async {
  final viewer = Profile(id: people.viewer, displayName: 'Owner');
  final realtime = buildTestRealtimeSync();
  final wired = buildWiredBeaconViewCase(people.remote, realtime);
  final profile = _RequestProfileCubit(viewer);
  final cubit = BeaconViewCubit(
    id: _requestId,
    myProfile: viewer,
    beaconViewCase: wired.viewCase,
    effects: FakeUiEffectPort(),
  );
  try {
    await _pumpUntil(tester, () => cubit.state.firstLoadDone, attempts: 200);
    expect(cubit.state.loadError, isNull);
    expect(cubit.state.beacon.title, 'Fix the bike');
    await tester.pumpPeopleTagsWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        home: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ScreenCubit>.value(value: people.screenCubit),
              BlocProvider<ProfileCubit>.value(value: profile),
              BlocProvider<BeaconViewCubit>.value(value: cubit),
            ],
            child: Scaffold(
              body: BlocBuilder<BeaconViewCubit, BeaconViewState>(
                builder: (_, state) => BeaconPeopleSurface(
                  beaconViewCubit: cubit,
                  beaconState: state,
                  focusUserId: null,
                  peopleTabAttentionActive: false,
                  postBuddingEnabled: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => cubit.state.forwardsLoaded, attempts: 200);
    await tester.pumpAndSettle();
    final state = cubit.state;
    expect(
      state.forwardsLoaded,
      isTrue,
      reason:
          'People context: ${state.contextLoad}; load: ${state.load.runtimeType}; '
          'firstLoadDone: ${state.firstLoadDone}; access: ${state.beacon.accessLevel}; '
          'membership: ${state.membershipRead.error}; '
          'forwards: ${state.forwardsLoad} ${state.forwardsLoadError}',
    );
    expect(tester.takeException(), isNull);
    check(
      peopleSectionCount(
        tester,
        peopleSectionHeader(lookupL10n(locale).labelForwards),
      ),
    );
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    await cubit.close();
    await profile.close();
    await realtime.port.dispose();
  }
}

class _RequestProfileCubit extends Cubit<ProfileState> implements ProfileCubit {
  _RequestProfileCubit(Profile profile) : super(ProfileState(profile: profile));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _withInvites(
  WidgetTester tester,
  Future<void> Function(_PeopleScreen) exercise,
) => _withPeopleScreen(tester, (screen) async {
  screen.includeInvites = true;
  screen.people = [_anna(screen.now, inviteDaysAgo: 8)];
  await screen.refreshField();
  await screen.pump(
    child: const FriendsScreen(initialTab: kHomeTabInvitations),
  );
  final ordinaryInvite = find.text('Clara');
  await _pumpUntil(tester, () => ordinaryInvite.evaluate().isNotEmpty);
  expect(
    ordinaryInvite,
    findsOneWidget,
    reason:
        'Invitations should render the served ordinary row. Calls: '
        '${screen.sent.map((call) => call.operationName).toList()}. '
        'Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).whereType<String>().toList()}.',
  );
  await exercise(screen);
});

/// Exercises a removable personal invite served by the Invitations transport.
Future<void> withRemovablePendingInvite(
  WidgetTester tester, {
  required Locale locale,
  required Future<void> Function(
    Finder row,
    String inviteId,
    List<WireSent> sent,
  )
  exercise,
  LocalizationsDelegate<L10n>? localizationsOverride,
  Duration? personalInviteAge,
}) => _withPeopleScreen(tester, (screen) async {
  screen.includeInvites = true;
  if (personalInviteAge != null) {
    screen.personalInviteAge = personalInviteAge;
    final oldClock = RelativeTimestampTicker.debugClock;
    RelativeTimestampTicker.debugClock = () => screen.now;
    addTearDown(() => RelativeTimestampTicker.debugClock = oldClock);
  }
  screen.people = [_anna(screen.now, inviteDaysAgo: 8)];
  await screen.refreshField();
  await screen.pump(
    locale: locale,
    localizationsOverride: localizationsOverride,
    child: const FriendsScreen(initialTab: kHomeTabInvitations),
  );
  final name = find.text('Anna K.');
  await _pumpUntil(tester, () => name.evaluate().isNotEmpty);
  expect(name, findsOneWidget);
  await exercise(name, _annaInvite, screen.sent);
});

/// Mounts the real Invitations tab with an empty Pending response from Ferry.
Future<void> withEmptyPendingInvitations(
  WidgetTester tester, {
  required Locale locale,
  required Future<void> Function(Finder empty, List<WireSent> sent) exercise,
}) => _withPeopleScreen(tester, (screen) async {
  final empty = await _pumpEmptyPendingInvitations(tester, screen, locale);
  await exercise(empty, screen.sent);
});

Future<Finder> _pumpEmptyPendingInvitations(
  WidgetTester tester,
  _PeopleScreen screen,
  Locale locale,
) async {
  final profile = _RequestProfileCubit(
    Profile(id: screen.viewer, displayName: 'Viewer'),
  );
  addTearDown(profile.close);
  await screen.pump(
    locale: locale,
    child: BlocProvider<ProfileCubit>.value(
      value: profile,
      child: const FriendsScreen(initialTab: kHomeTabInvitations),
    ),
  );
  final title = find.text(lookupL10n(locale).friendsInvitesPendingEmptyTitle);
  await _pumpUntil(tester, () => title.evaluate().isNotEmpty);
  expect(title, findsOneWidget);
  expect(screen.calls(_invitationsQuery), isNotEmpty);
  return find.byType(TenturaEmptyState);
}

/// Runs Profile entry-point tests against the same stateful server as People.
/// Writes become visible to both the Field and invitation read projections.
Future<void> withProfilePeopleWire(
  WidgetTester tester,
  Future<void> Function(RemoteApiService, List<WireSent>) exercise, {
  required Map<String, dynamic> profileResponse,
  int wireFriends = 0,
  Size surface = kPhoneSurface,
}) => _withPeopleScreen(
  tester,
  (screen) async {
    screen
      ..personalInvite = null
      ..personalInviteAge = Duration.zero
      ..storePersonalLinkWrites = true
      ..includeInvites = true;
    await exercise(screen.remote, screen.sent);
  },
  profileResponse: profileResponse,
  wireFriends: wireFriends,
  surface: surface,
);

Future<void> _withPeopleScreen(
  WidgetTester tester,
  Future<void> Function(_PeopleScreen) exercise, {
  Map<String, dynamic>? profileResponse,
  int wireFriends = 0,
  bool withPersonNotes = false,
  bool preloadField = true,
  http.Client Function()? liveTransport,
  String viewer = _viewer,
  int friendCount = 0,
  Size surface = kPhoneSurface,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = surface;
  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.runAsync(() async {
    final screen = _PeopleScreen(tester, viewer);
    Future<void> run(RemoteApiService remote) async {
      screen.remote = remote;
      final realtime = buildTestRealtimeSync();
      final invitations = InvitationRepository(remote);
      final tagsRepository = FakePeopleTagsRepository(
        tagList: [_neighbours],
        memberList: [
          const PersonTagMembers(
            tagId: 'Tneighbours',
            personIds: ['Uleo000000001'],
          ),
        ],
      );
      final tags = await PeopleTagsTestRig.create(tagsRepository);
      final auth = buildTestAuthCase(
        _SignedInAuthLocal(viewer),
        EmptyAuthRemote(),
      );
      final contacts = ContactsCase(
        FakeContactsRepository(),
        auth,
        ContactNameStore(),
        realtime.case_,
        env: const Env(),
        logger: Logger('PeopleContactsTest'),
      );
      final effects = FakeUiEffectPort();
      screen.screenCubit = ScreenCubit.local(effects);
      screen.field = ConstellationFieldStoreCase(
        ConstellationRepository(remote),
        _FieldAccount(viewer),
        FakeClockPort(screen.now),
        FakeWakeUpPort(),
        realtime.case_,
        env: const Env(),
        logger: Logger('PeopleFieldTest'),
        phantomsEnabled: true,
      );
      final lease = screen.field.lease();
      registerFakeAppNavigator();
      final friendsCase = FriendsCase(
        _Capabilities(),
        invitations,
        _Likes(),
        FriendsRemoteRepository(
          remoteApiService: remote,
          log: Logger('FriendsWire'),
        ),
        _Presence(),
        contacts,
        auth,
        realtime.case_,
        FakeBlockCase(),
      );
      final loaded = wireFriends > 0
          ? FriendsCubit(friendsCase, effects)
          : null;
      GetIt.I
        ..registerSingleton<AuthCase>(auth)
        ..registerSingleton<FriendsCubit>(
          loaded ?? _ReadyFriends(friendCount: friendCount),
        )
        ..registerSingleton<FriendsCase>(friendsCase)
        ..registerSingleton<InvitationRepository>(invitations)
        ..registerSingleton<ConstellationFieldStoreCase>(screen.field)
        ..registerSingleton<PeopleTagsCase>(tags.peopleTags)
        ..registerSingleton<PeopleTagsRepositoryPort>(tagsRepository)
        ..registerSingleton<ProfileRepositoryPort>(_Profiles())
        ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
        ..registerSingleton<UiEffectPort>(effects);
      if (withPersonNotes) {
        GetIt.I.registerSingleton<PersonNoteRepositoryPort>(
          PersonNoteRepository(remote),
        );
      }
      try {
        if (preloadField) {
          await screen.refreshField(verifyFixture: liveTransport == null);
        }
        await exercise(screen);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await loaded?.close();
        await screen.screenCubit.close();
        await GetIt.I.reset();
        lease.dispose();
        await screen.field.dispose();
        await invitations.dispose();
        await tags.dispose();
        await realtime.port.dispose();
      }
    }

    if (liveTransport == null) {
      await withRemoteWire(
        const {},
        screen.sent,
        run,
        responseFor: (call) async => switch (call.operationName) {
          'UserFetchById' when profileResponse != null => profileResponse,
          'FriendsFetch' => {
            'vote_user': [
              for (var i = 0; i < wireFriends; i++)
                _friend('Ualice${100000 + i}', 'Alice $i'),
            ],
          },
          'PeopleListMetaFetch' => {'peopleListMeta': <Object>[]},
          _ => screen.respond(call),
        },
        errorFor: (call) => switch ((call.operationName, screen.ensureError)) {
          ('PhantomInviteEnsure', final int code) => wireCodeError(code),
          _ => null,
        },
      );
    } else {
      await http.runWithClient(() async {
        final remote = RemoteApiService(
          const Env(),
          const WebSocketClientRealtimeSocketFactory(),
        );
        try {
          await remote.setSessionAuth();
          await run(remote);
        } finally {
          await remote.close();
        }
      }, liveTransport);
    }
  });
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready, {
  int attempts = 25,
}) async {
  for (var attempt = 0; attempt < attempts && !ready(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump(const Duration(milliseconds: 40));
  }
}

class _PeopleScreen extends _PeopleWire {
  _PeopleScreen(this.tester, this.viewer);

  final WidgetTester tester;
  final String viewer;
  late final RemoteApiService remote;
  late final ConstellationFieldStoreCase field;
  late final ScreenCubit screenCubit;
  L10n get l10n => lookupL10n(const Locale('en'));

  Future<void> resize(Size size) async {
    tester.view.physicalSize = size;
    await tester.binding.setSurfaceSize(size);
  }

  // Mount the mapped section in isolation when testing its own width contract,
  // regardless of the desktop People screen's choice of pane width.
  Future<void> pumpSavedPeople({
    Locale locale = const Locale('en'),
    double? width,
  }) => pump(
    locale: locale,
    child: Scaffold(
      body: Align(
        alignment: AlignmentDirectional.topStart,
        child: SizedBox(
          width: width ?? double.infinity,
          child: PeopleWithoutAccounts(
            people: field.current.field!.phantoms,
            onInviteChanged: refreshField,
            onOpenPerson: (_) => fail('Copy must not open the person'),
          ),
        ),
      ),
    ),
  );

  Future<void> refreshField({bool verifyFixture = true}) async {
    await field
        .requestRefresh(ConstellationRefreshReason.load)
        .timeout(const Duration(seconds: 3));
    if (verifyFixture) {
      expect(
        field.current.field?.phantoms.map((person) => person.id),
        people.map((person) => person['id']),
        reason: 'The Field fixture must reach the actual snapshot store.',
      );
    }
    await tester.pump();
  }

  Future<void> pump({
    Locale locale = const Locale('en'),
    LocalizationsDelegate<L10n>? localizationsOverride,
    Widget child = const FriendsScreen(),
    bool settle = true,
    Brightness brightness = Brightness.light,
    TextScaler? textScaler,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: brightness == Brightness.light
            ? TenturaTheme.light()
            : TenturaTheme.dark(),
        builder: textScaler == null
            ? null
            : (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                child: child!,
              ),
        localizationsDelegates: [
          ?localizationsOverride,
          ...L10n.localizationsDelegates,
        ],
        supportedLocales: L10n.supportedLocales,
        home: wrapWithMockStackRouter(
          TenturaResponsiveScope(
            child: BlocProvider<ScreenCubit>.value(
              value: screenCubit,
              child: child,
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }
}

class _PeopleWire {
  // Stay clear of an integer age boundary across real and fake widget clocks.
  final now = DateTime.timestamp();
  final sent = <WireSent>[];
  List<Map<String, dynamic>> people = [];
  bool includeInvites = false;
  bool inviteDeleted = false;
  Duration personalInviteAge = const Duration(days: 8, hours: 1);
  String? personalInvite = _annaInvite;
  bool storePersonalLinkWrites = false;
  int? ensureError;

  Iterable<WireSent> calls(String operation) =>
      sent.where((call) => call.operationName == operation);

  Future<Map<String, dynamic>> respond(WireSent call) async {
    switch (call.operationName) {
      case 'PersonNote':
        expect(call.variables['subjectPhantomId'], _annaId);
        return {
          '__typename': 'query_root',
          'personNote': [
            {
              '__typename': 'PersonNoteSection',
              'body': _placeholderNote,
              'subjectPhantomId': null,
              'phantomName': null,
            },
          ],
        };
      case _fieldQuery:
        return constellationFieldWire(
          now: now,
          viewerId: _viewer,
          phantoms: people,
        );
      case 'InvitationTtl':
        return _ttl;
      case _invitationsQuery:
        final rows = [
          if (includeInvites && !inviteDeleted && personalInvite != null)
            _inviteJson(
              personalInvite!,
              now.subtract(personalInviteAge),
              phantomId: _annaId,
            ),
          if (includeInvites)
            _inviteJson(
              _ordinaryInvite,
              now.subtract(const Duration(days: 1)),
              name: 'Clara',
            ),
        ];
        return _invitationQueryResult(
          pending: rows
              .skip(call.variables['pending_offset'] as int? ?? 0)
              .take(call.variables['pending_limit'] as int? ?? rows.length)
              .toList(),
          pendingCount: rows.length,
        );
      case 'InvitationDeleteById':
        if (call.variables['id'] != personalInvite) {
          return {'invitationDelete': false};
        }
        inviteDeleted = true;
        people = [_anna(now)];
        return {'invitationDelete': true};
      case 'PhantomInviteRotate':
        expect(call.variables['id'], _annaId);
        personalInvite = _rotatedAnnaInvite;
        people = [_anna(now, inviteDaysAgo: 0)];
        return {'phantomInviteRotate': personalInvite};
      case 'PhantomInviteEnsure':
        if (storePersonalLinkWrites && call.variables['id'] == _annaId) {
          personalInvite ??= _annaInvite;
          people = [_anna(now, inviteDaysAgo: 0)];
          return {'phantomInviteEnsure': personalInvite};
        }
        return {
          'phantomInviteEnsure': switch (call.variables['id']) {
            _annaId => _annaInvite,
            _borisId => _borisInvite,
            final id => throw StateError('Unexpected person id: $id'),
          },
        };
      case 'PhantomCreate':
        if (storePersonalLinkWrites) {
          people = [
            constellationPhantomWire(
              _annaId,
              call.variables['name']! as String,
              now: now,
            ),
          ];
        }
        return {'phantomCreate': _annaId};
      case 'PhantomDelete':
        people = [];
        return {'phantomDelete': true};
      default:
        throw StateError('Unexpected operation ${call.operationName}');
    }
  }
}

Map<String, dynamic> _invitationQueryResult({
  required List<Map<String, dynamic>> pending,
  required int pendingCount,
}) => {
  '__typename': 'query_root',
  'pending': pending,
  'accepted': <Object?>[],
  'pending_count': {
    '__typename': 'invitation_aggregate',
    'aggregate': {
      '__typename': 'invitation_aggregate_fields',
      'count': pendingCount,
    },
  },
};

Map<String, dynamic> _anna(DateTime now, {int? inviteDaysAgo}) =>
    constellationPhantomWire(
      _annaId,
      'Anna K.',
      now: now,
      tags: [_neighbours.id],
      inviteDaysAgo: inviteDaysAgo,
    );

Map<String, dynamic> _inviteJson(
  String id,
  DateTime createdAt, {
  String? name,
  String? phantomId,
}) => {
  '__typename': 'invitation',
  'id': id,
  'beacon_id': null,
  'invited_id': null,
  'addressee_name': name,
  'invite_origin': null,
  'accepted_at': null,
  'created_at': createdAt.toIso8601String(),
  'updated_at': createdAt.toIso8601String(),
  'invited': null,
  'beacon': null,
  'phantom_id': phantomId,
};

/// Apply the boolean operators used by the Hasura invitation query to one
/// fixture row. Run this separately for the list and the count.
bool _matchesWhere(
  Map<String, Object?> filter,
  Map<String, dynamic> row,
  Map<String, dynamic> variables,
) {
  bool matchesTerm(Object? term) => switch (term) {
    final Map<String, Object?> expression => _matchesWhere(
      expression,
      row,
      variables,
    ),
    _ => throw StateError('Expected an invitation predicate, got $term'),
  };

  return filter.entries.every(
    (entry) => switch ((entry.key, entry.value)) {
      ('_and', final Map<String, Object?> term) => matchesTerm(term),
      ('_and', final List<Object?> terms) => terms.every(matchesTerm),
      ('_or', final List<Object?> terms) => terms.any(matchesTerm),
      (final column, {'_is_null': final bool isNull}) =>
        (row[column] == null) == isNull,
      (final column, {'_gt': final String variable}) =>
        DateTime.parse(row[column] as String).isAfter(
          DateTime.parse(variables[variable.substring(1)] as String),
        ),
      _ => throw StateError('Unsupported invitation predicate: $entry'),
    },
  );
}

List<Object?> _andPredicates(ValueNode where) {
  final fields = _value(where) as Map<String, Object?>;
  return [
    for (final entry in fields.entries)
      if (entry.key != '_and')
        {entry.key: entry.value}
      else if (entry.value case final List<Object?> terms)
        ...terms
      else if (entry.value case final Map<String, Object?> terms)
        for (final term in terms.entries) {term.key: term.value},
  ];
}

Object _value(ValueNode value) => switch (value) {
  ObjectValueNode(:final fields) => {
    for (final field in fields) field.name.value: _value(field.value),
  },
  ListValueNode(:final values) => values.map(_value).toList(),
  BooleanValueNode(:final value) => value,
  VariableNode(:final name) => '\$${name.value}',
  _ => throw StateError(
    'Unexpected pending filter value: ${value.runtimeType}',
  ),
};

class _ReadyFriends extends Mock implements FriendsCubit {
  _ReadyFriends({int friendCount = 0})
    : state = FriendsState(
        friends: {
          for (var index = 0; index < friendCount; index++)
            'Ufriend$index': Profile(
              id: 'Ufriend$index',
              displayName: 'Знакомый $index',
            ),
        },
        firstLoadDone: true,
      );

  @override
  final FriendsState state;

  @override
  Stream<FriendsState> get stream => const Stream.empty();
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  _SignedInAuthLocal(this.viewer);

  final String viewer;

  @override
  Stream<String> currentAccountChanges() => Stream.value(viewer);
}

class _FieldAccount implements ConstellationAccountPort {
  const _FieldAccount(this.viewer);

  final String viewer;

  @override
  Stream<String> get currentAccountChanges => Stream.value(viewer);
}

class _Profiles extends Fake implements ProfileRepositoryPort {
  @override
  Future<List<Profile>> fetchProfilesByIds(Set<String> ids) async => [
    if (ids.contains(_realMember.id)) _realMember,
  ];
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

Map<String, Object?> _friend(String id, String name) => {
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

class _RouteAuth extends Fake implements AuthCubit {
  _RouteAuth(String viewer)
    : state = AuthState(updatedAt: DateTime(2026), currentAccountId: viewer);

  @override
  final AuthState state;

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _RouteSettings extends Fake implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState(introEnabled: false);

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _FieldPeoplePresence extends Fake implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

Map<String, dynamic> _catalogFor(String language) =>
    jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
        as Map<String, dynamic>;
