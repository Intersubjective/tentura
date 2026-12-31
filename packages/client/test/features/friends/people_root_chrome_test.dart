@Tags(['repo-files'])
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/bloc/auth_state.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/credentials/data/repository/credentials_repository.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_list_pane.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/bloc/settings_state.dart';
import 'package:tentura/features/settings/ui/sheet/assistant_onboarding.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/shell_banner_slot.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/enums.dart';

import '../profile/profile_people_test_fixture.dart';
import '../../support/compact_account_chrome.dart';
import '../../support/alignment_expectations.dart';
import '../../support/count_badge_expectations.dart';
import '../../support/fake_block_case.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/root_title_expectations.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../contacts/contacts_case_test.dart' show FakeContactsRepository;

const _en = Locale('en');
const _ru = Locale('ru');
final _topBar = find.byType(TenturaTopBar);
final _title = find.byType(TenturaPageTitle);
final _tabs = find.byType(TenturaPrimaryTabBar);
final _screen = find.byType(FriendsScreen);
const _bottomBar = Key('home-bottom-bar');
final _more = find.byKey(TestIds.key(TestIds.friendsMore));

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

Finder _tabLabel(String label) => _in(_tabs, find.text(label));

// Allow the tab transition and async rebuilds to complete without waiting
// for unrelated ongoing progress animations to stop scheduling frames.
Future<void> _advanceFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Provide the same viewer and live presence inputs as the People pane when
/// measuring a person in another host (e.g. a sheet).
Widget withPeopleRowProviders(Widget child) => MultiBlocProvider(
  providers: [
    BlocProvider(create: (_) => ScreenCubit.local(FakeUiEffectPort())),
    BlocProvider<ProfileCubit>.value(value: _Viewer()),
    BlocProvider(create: (_) => PresenceCubit(_PresenceRepository())),
  ],
  child: child,
);

void main() {
  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'My People shows the complete paused date and can resume in $locale',
      (tester) async {
        final viewer = registerPausedToolbarProfile();
        await _withPeople(tester, locale: locale, (
          _,
        ) async {
          final l10n = lookupL10n(locale);
          await expectCompactPausedToolbar(
            tester,
            bar: _topBar,
            title: _in(_title, find.text(l10n.network)),
            viewer: viewer,
          );
        });
      },
    );
  }
  for (final size in const [Size(390, 800), Size(375, 667)]) {
    testWidgets(
      'My People keeps search, add and overflow but no account action at $size',
      (tester) async {
        await _withPeople(tester, size: size, (_) async {
          _expectRootActions();
          expect(tester.takeException(), isNull);
        });
      },
    );
  }

  setUpAll(initializeDateFormatting);
  for (final invitations in [false, true]) {
    testWidgets(
      'Profile navigation: Russian phone fits Back, Search, Add and More on ${invitations ? "Invitations" : "People"}',
      (tester) async {
        await withNestedPeople(
          tester,
          (router) async {
            expect(tester.takeException(), isNull);
            final context = tester.element(_screen);
            expect(MediaQuery.sizeOf(context), const Size(375, 667));
            expect(MediaQuery.textScalerOf(context).scale(10), 13);
            expect(
              tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
              invitations ? 1 : 0,
            );
            final back = _in(_topBar, find.byIcon(Icons.arrow_back));
            for (final control in [
              for (final id in [
                TestIds.friendsPeopleSearch,
                TestIds.friendsAddPerson,
                TestIds.friendsMore,
              ])
                _in(_topBar, find.byKey(TestIds.key(id))),
              back,
            ]) {
              expect(control.hitTestable(), findsOneWidget);
              final rect = tester.getRect(control);
              expect(rect.intersect(const Rect.fromLTWH(0, 0, 375, 667)), rect);
            }
            await tester.tap(back);
            await tester.pumpAndSettle();
            expect(_screen, findsNothing);
            expect(find.text(wireProfileName), findsOneWidget);
            expect(router.activeHomeTabIndex, 4);
          },
          invitations: invitations,
          locale: _ru,
          scale: 1.3,
        );
      },
    );
  }

  for (final locale in [_en, _ru]) {
    testWidgets(
      '#1597: the empty People action is above the fold at 667×375 in '
      '${locale.languageCode}',
      (tester) async {
        await _withPeople(
          tester,
          size: const Size(667, 375),
          locale: locale,
          friends: 0,
          newFriends: 0,
          (sent) async {
            final action = find.byKey(TenturaEmptyState.actionKey);
            expect(tester.getRect(action).bottom, lessThanOrEqualTo(375));
          },
        );
      },
    );
  }

  for (final size in [
    const Size(667, 375),
    kPhoneSurface,
    const Size(320, 568),
  ]) {
    for (final locale in [_en, _ru]) {
      testWidgets(
        '#1597: with the network banner, the empty People action is whole '
        'above the bottom bar at ${size.width.toInt()}×${size.height.toInt()} '
        'in ${locale.languageCode}',
        (tester) async {
          await tester.runAsync(loadBundledBodyFont);
          await _withPeople(
            tester,
            size: size,
            locale: locale,
            friends: 0,
            newFriends: 0,
            freshAccountBanner: true,
            (sent) async {
              final l10n = lookupL10n(locale);
              final offer = find.text(l10n.assistantOnboardingTitle);
              expect(offer, findsOneWidget);
              final action = find.byKey(TenturaEmptyState.actionKey);
              final bar = find.byKey(_bottomBar);
              expect(action.hitTestable(), findsOneWidget);
              expect(
                tester.getRect(action).bottom,
                lessThanOrEqualTo(
                  bar.evaluate().isEmpty
                      ? size.height
                      : tester.getRect(bar).top,
                ),
              );
              expect(find.text(l10n.personCreateEntry), findsOneWidget);
              expect(
                tester.getTopLeft(offer).dy,
                greaterThan(tester.getBottomLeft(action).dy),
              );
              await tester.ensureVisible(offer);
              await tester.pumpAndSettle();
              expect(offer.hitTestable(), findsOneWidget);
              expect(tester.takeException(), isNull);
            },
          );
        },
      );
    }
  }

  for (final locale in [_en, _ru]) {
    testWidgets(
      'People groups share pane gutters and align label and count baselines in ${locale.languageCode}',
      (tester) async {
        final errors = <String>[];
        for (final size in [
          kPhoneSurface,
          const Size(390, 844),
          const Size(768, 1024),
          const Size(1440, 900),
        ]) {
          await _withPeople(
            tester,
            size: size,
            locale: locale,
            scale: 1.3,
            pending: 2,
            (sent) async {
              expect(
                sent.map((call) => call.operationName),
                contains('InvitationsFetchByUserId'),
              );
              final pane = find.byType(PeopleListPane);
              final header = _in(pane, find.byType(TenturaSectionHeader)).first;
              final group = find.ancestor(
                of: find.text('Ada 0'),
                matching: find.byType(TenturaTechCard),
              );
              final filters = find.byKey(PeopleListPaneState.filterPaneKey);
              final beside = filters.evaluate().isNotEmpty;
              expect(beside, size.width == 1440);
              // Beside the filters the list has a column of its own.
              final bounds = beside
                  ? Rect.fromCenter(
                      center: tester.getCenter(pane),
                      width: TenturaSpacing.requestsColumnMaxWidth,
                      height: size.height,
                    )
                  : tester.getRect(pane);
              final title = _in(header, find.byType(Text)).first;
              final count = _in(header, find.text('1'));
              final offset =
                  firstBaseline(tester, title) - firstBaseline(tester, count);
              if (offset.abs() > .5) {
                errors.add(
                  '${size.width}: section count baseline off by $offset dp',
                );
              }
              final gutter = beside
                  ? 0.0
                  : tester.element(header).tt.screenHPadding;
              final rows = _in(pane, find.byType(NetworkPersonCard));
              expect(_in(rows, find.text('Ada 0')), findsOneWidget);
              for (final item in [
                header,
                group,
                if (!beside) _tabs,
                ...rows.evaluate().map((row) => find.byWidget(row.widget)),
              ]) {
                final rect = tester.getRect(item);
                if ((rect.left - bounds.left - gutter).abs() > .01 ||
                    (bounds.right - rect.right - gutter).abs() > .01) {
                  errors.add(
                    '${size.width}: $item gutters ${rect.left - bounds.left}/${bounds.right - rect.right} expected $gutter',
                  );
                }
              }
              await tester.tap(
                beside
                    ? find.byKey(const ValueKey('invites-segment-pending'))
                    : _in(
                        _tabs,
                        find.textContaining(
                          lookupL10n(locale).invitationScreenTitle,
                        ),
                      ),
              );
              await _advanceFrames(tester);
              expect(find.text('Clara').hitTestable(), findsWidgets);
              expect(tester.takeException(), isNull);
            },
          );
        }
        expect(errors, isEmpty);
      },
    );
  }

  for (final (size, scale) in [
    (kNarrowPhoneSurface, 1.0),
    (kNarrowPhoneSurface, 2.0),
    (const Size(667, 375), 1.0),
  ]) {
    for (final locale in [_en, _ru]) {
      testWidgets(
        'People section gutters stay aligned at ${size.width.toInt()}×'
        '${size.height.toInt()} scale $scale in ${locale.languageCode}',
        (tester) async {
          final errors = <String>[];
          await _withPeople(
            tester,
            size: size,
            locale: locale,
            scale: scale,
            pending: 2,
            (sent) async {
              final pane = find.byType(PeopleListPane);
              final header = _in(pane, find.byType(TenturaSectionHeader)).first;
              final gutter = tester.element(header).tt.screenHPadding;
              final bounds = tester.getRect(pane);
              for (final item in [
                header,
                find.ancestor(
                  of: find.text('Ada 0'),
                  matching: find.byType(TenturaTechCard),
                ),
              ]) {
                final rect = tester.getRect(item);
                if ((rect.left - bounds.left - gutter).abs() > .01 ||
                    (bounds.right - rect.right - gutter).abs() > .01) {
                  errors.add(
                    '${size.width}: $item gutters ${rect.left - bounds.left}/'
                    '${bounds.right - rect.right} expected $gutter',
                  );
                }
              }
            },
          );
          expect(errors, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  group('People adapts from phone to desktop', () {
    for (final (size, locale, scale, dark) in [
      (const Size(390, 844), _en, 1.0, false),
      (const Size(390, 844), _en, 1.0, true),
      (kPhoneSurface, _ru, 1.3, false),
    ]) {
      testWidgets(
        'single-column toggle becomes inline search at desktop width '
        '(${locale.languageCode}, ${size.width.toInt()} px, $scale×, '
        '${dark ? 'dark' : 'light'})',
        (tester) async {
          final layout = find.byType(TenturaListDetailLayout);
          final field = find.byType(TenturaSearchField);
          final toggle = find.byKey(TestIds.key(TestIds.friendsPeopleSearch));
          await _withPeople(
            tester,
            size: size,
            locale: locale,
            scale: scale,
            dark: dark,
            pending: 2,
            (sent) async {
              expect(tester.takeException(), isNull);
              expect(
                _in(
                  _title,
                  find.text(lookupL10n(locale).network),
                ).hitTestable(),
                findsOneWidget,
              );
              expect(
                find.byType(NetworkPersonCard).hitTestable(),
                findsWidgets,
              );
              expect(layout, findsNothing);
              expect(field, findsNothing);
              await tester.tap(toggle);
              await _advanceFrames(tester);
              expect(field, findsOneWidget);
              expect(_title, findsNothing);
              expect(_tabs, findsOneWidget);
              expect(tester.takeException(), isNull);
              await tester.tap(toggle);
              await _advanceFrames(tester);
              expect(field, findsNothing);
              expect(_title, findsOneWidget);
              expect(tester.takeException(), isNull);

              tester.view.physicalSize = const Size(1440, 900);
              await _advanceFrames(tester);
              expect(tester.takeException(), isNull);
              expect(layout, findsNothing);
              final pane = find.byKey(PeopleListPaneState.filterPaneKey);
              expect(pane, findsOneWidget);
              expect(
                tester.getSize(find.byType(FriendsListBody)).width,
                TenturaSpacing.requestsColumnMaxWidth,
              );
              expect(_in(pane, field), findsOneWidget);
              expect(_in(pane, toggle), findsNothing);
            },
          );
        },
      );
    }
  });

  for (final (size, locale, scale, dark) in [
    (kPhoneSurface, _ru, 2.0, false),
    (const Size(390, 844), _en, 1.0, false),
    (const Size(390, 844), _en, 1.0, true),
    (const Size(768, 1024), _en, 1.0, false),
    (const Size(1440, 900), _en, 1.0, false),
    (const Size(1440, 900), _en, 1.0, true),
  ]) {
    testWidgets(
      'People heads the content above the tabs at '
      '${size.width.toInt()} px (${locale.languageCode}, ${dark ? 'dark' : 'light'})',
      (tester) async {
        final l10n = lookupL10n(locale);
        await _withPeople(
          tester,
          size: size,
          locale: locale,
          scale: scale,
          dark: dark,
          pending: 2,
          (sent) async {
            expect(tester.takeException(), isNull);
            expect(_title, findsOneWidget);
            expect(
              _in(_title, find.text(l10n.network)).hitTestable(),
              findsOneWidget,
            );
            if (size.width == 1440) {
              final pane = find.byKey(PeopleListPaneState.filterPaneKey);
              expect(_in(pane, _title), findsOneWidget);
              expect(
                _in(pane, find.byType(TenturaSearchField)),
                findsOneWidget,
              );
              expect(
                find.byKey(TestIds.key(TestIds.friendsPeopleSearch)),
                findsNothing,
              );
              for (final id in [
                TestIds.friendsAddPerson,
                TestIds.friendsMore,
              ]) {
                expect(
                  _in(_topBar, find.byKey(TestIds.key(id))).hitTestable(),
                  findsOneWidget,
                );
              }
              expect(_tabs, findsNothing);
              for (final label in [
                l10n.friendsTitle,
                l10n.invitationScreenTitle,
              ]) {
                expect(_in(pane, find.text(label)), findsOneWidget);
              }
              expect(_in(_topBar, find.text(l10n.network)), findsNothing);
              return;
            } else {
              expect(_in(verticalRootScroll(_screen), _title), findsOneWidget);
              _expectRootActions();
            }
            expect(_in(_topBar, find.text(l10n.network)), findsNothing);
            expect(_tabs, findsOneWidget);
            expect(_in(_topBar, _tabs), findsNothing);
            expect(
              tester.getTopLeft(_tabs).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(_title).dy),
            );
            expect(_tabLabel(l10n.friendsTitle), findsOneWidget);
            expect(_tabLabel(l10n.invitationScreenTitle), findsOneWidget);
          },
        );
      },
    );
  }

  for (final (locale, friends, newFriends, subtitle) in [
    (_en, 3, 1, '3 trusted · 1 new'),
    (_en, 5, 0, '5 trusted · 0 new'),
    (_ru, 3, 1, lookupL10n(_ru).peopleRootSubtitle(3, 1)),
  ]) {
    testWidgets(
      'the ${locale.languageCode} People subtitle reports $friends trusted and $newFriends new',
      (
        tester,
      ) async {
        await _withPeople(
          tester,
          locale: locale,
          friends: friends,
          newFriends: newFriends,
          (sent) async {
            expect(tester.takeException(), isNull);
            final heading = _in(_title, find.text(lookupL10n(locale).network));
            final summary = _in(_title, find.text(subtitle));
            expect(heading, findsOneWidget);
            expect(summary.hitTestable(), findsOneWidget);
            expect(
              tester.getTopLeft(summary).dy,
              greaterThanOrEqualTo(tester.getBottomLeft(heading).dy),
            );
          },
        );
      },
    );
  }

  testWidgets(
    'the en People subtitle counts each current new friend once across server and optimistic data',
    (tester) async {
      final since = DateTime.utc(2026, 12, 16);
      PersonListMeta newMeta(String id) =>
          PersonListMeta(id: id, newSince: since);
      final state = _friendsState(5, 0).copyWith(
        listMeta: {
          'person-0': newMeta('person-0'),
          'person-1': newMeta('person-1'),
          'former-friend': newMeta('former-friend'),
        },
        optimisticListMeta: {
          // Refresh already recognized person-1, but not person-2 or person-3.
          'person-1': newMeta('person-1'),
          'person-2': newMeta('person-2'),
          'person-3': newMeta('person-3'),
        },
      );
      await _withPeople(tester, friendsState: state, (sent) async {
        expect(tester.takeException(), isNull);
        expect(
          _in(_title, find.text('5 trusted · 4 new')).hitTestable(),
          findsOneWidget,
        );
      });
    },
  );

  for (final locale in [_en, _ru]) {
    testWidgets(
      'the ${locale.languageCode} Invitations tab badges pending links without changing its label',
      (
        tester,
      ) async {
        final label = lookupL10n(locale).invitationScreenTitle;
        for (final pending in [0, 2]) {
          await _withPeople(tester, locale: locale, pending: pending, (
            sent,
          ) async {
            expect(tester.takeException(), isNull);
            expect(
              sent.map((call) => call.operationName),
              contains('InvitationsFetchByUserId'),
            );
            // Check a real mapped row (or the empty result) before asserting the
            // badge. A transport/mapper error must not masquerade as zero links.
            final target = _in(_tabs, find.textContaining(label));
            expect(target, findsOneWidget);
            await tester.tap(target);
            await _advanceFrames(tester);
            expect(
              find.text(lookupL10n(locale).invitationsSectionSubtitle),
              findsOneWidget,
            );
            expect(
              find
                  .text(
                    pending == 2
                        ? 'Clara'
                        : lookupL10n(locale).friendsInvitesPendingEmptyTitle,
                  )
                  .hitTestable(),
              findsWidgets,
            );
            expect(tester.takeException(), isNull);

            final exactLabel = _tabLabel(label);
            expect(
              exactLabel,
              findsOneWidget,
              reason: 'The label is not a formatted count',
            );
            final tab = find.ancestor(
              of: exactLabel,
              matching: find.byType(Tab),
            );
            expect(tab, findsOneWidget);
            final badges = _in(_tabs, find.byType(TenturaCountBadge));
            expect(_in(_tabs, find.textContaining('(')), findsNothing);
            if (pending == 0) {
              expect(badges, findsNothing);
            } else {
              expect(badges, findsOneWidget);
              final tt = tester.element(tab).tt;
              expectCountBadge(
                tester,
                badge: _in(tab, find.byType(TenturaCountBadge)),
                count: '2',
                background: tt.neutralCounter,
                foreground: tt.onNeutralCounter,
              );
            }
          });
        }
      },
    );
  }

  testWidgets(
    'the tabs below the action bar remain usable after scrolling Trusted',
    (tester) async {
      final l10n = lookupL10n(_en);
      await _withPeople(tester, friends: 20, (sent) async {
        final scroll = verticalRootScroll(find.byType(FriendsListBody));
        final position = tester.state<ScrollableState>(scroll).position;
        final headerPosition = tester
            .state<NestedScrollViewState>(find.byType(NestedScrollView))
            .outerController
            .position;
        final row = find.byType(NetworkPersonCard);
        expect(row.hitTestable(), findsWidgets);
        expect(position.pixels, 0);
        await tester.drag(scroll, const Offset(0, -300));
        await _advanceFrames(tester);
        expect(position.pixels + headerPosition.pixels, greaterThan(250));
        expect(
          _tabLabel(l10n.invitationScreenTitle).hitTestable(),
          findsOneWidget,
        );

        await tester.tap(_tabLabel(l10n.invitationScreenTitle));
        await _advanceFrames(tester);
        expect(
          find.text('Your invites — links you created').hitTestable(),
          findsOneWidget,
        );
        expect(_tabLabel(l10n.friendsTitle).hitTestable(), findsOneWidget);
        await tester.tap(_tabLabel(l10n.friendsTitle));
        await _advanceFrames(tester);
        expect(row.hitTestable(), findsWidgets);
        expect(
          _tabLabel(l10n.invitationScreenTitle).hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        expect(
          _in(_topBar, _tabs),
          findsNothing,
          reason: 'The accessible tabs stay outside the fixed action row',
        );
      });
    },
  );

  for (final (size, scale) in [
    (kPhoneSurface, 1.3),
    (const Size(360, 800), 2.0),
  ]) {
    testWidgets(
      'Russian People chrome fits both tabs at ${size.width.toInt()} px and $scale× text',
      (tester) async {
        final l10n = lookupL10n(_ru);
        await _withPeople(
          tester,
          size: size,
          locale: _ru,
          scale: scale,
          pending: 2,
          (sent) async {
            expect(
              tester.takeException(),
              isNull,
              reason: 'Trusted lays out without overflow',
            );
            expect(
              _in(_title, find.text(l10n.network)).hitTestable(),
              findsOneWidget,
            );
            expect(find.byType(NetworkPersonCard).hitTestable(), findsWidgets);
            final summaryVisible = _in(
              _title,
              find.text(lookupL10n(_ru).peopleRootSubtitle(3, 1)),
            ).hitTestable().evaluate().isNotEmpty;
            final badgeVisible = _in(
              _tabs,
              countBadgeWithLabel('2'),
            ).hitTestable().evaluate().isNotEmpty;
            // Accept either label for navigation so the old frame also exercises
            // the Invitations body and menu before the chrome assertions run.
            await tester.tap(
              _in(_tabs, find.textContaining(l10n.invitationScreenTitle)),
            );
            await _advanceFrames(tester);
            expect(
              tester.takeException(),
              isNull,
              reason: 'Invitations lays out without overflow',
            );
            expect(
              find.text(l10n.invitationsSectionSubtitle).hitTestable(),
              findsOneWidget,
            );
            await tester.tap(_more);
            await _advanceFrames(tester);
            expect(
              tester.takeException(),
              isNull,
              reason: 'The overflow menu fits the viewport',
            );
            expect(
              find.text(l10n.friendsScanInviteCode).hitTestable(),
              findsOneWidget,
            );
            expect(
              find.text(l10n.friendsBlockedPeople).hitTestable(),
              findsOneWidget,
            );
            expect(
              summaryVisible,
              isTrue,
              reason: 'The summary fits on Trusted',
            );
            expect(
              badgeVisible,
              isTrue,
              reason: 'The pending count fits in the tab strip',
            );
          },
        );
      },
    );
  }
}

void _expectRootActions() {
  for (final id in [
    TestIds.friendsPeopleSearch,
    TestIds.friendsAddPerson,
    TestIds.friendsMore,
  ]) {
    expect(
      _in(_topBar, find.byKey(TestIds.key(id))).hitTestable(),
      findsOneWidget,
    );
  }
  expect(_in(_topBar, find.byType(TenturaAvatar)), findsNothing);
  expect(_in(_topBar, find.byType(IconButton)), findsNWidgets(3));
}

Future<void> _withPeople(
  WidgetTester tester,
  Future<void> Function(List<WireSent>) scenario, {
  Size size = kPhoneSurface,
  Locale locale = _en,
  double scale = 1,
  bool dark = false,
  int friends = 3,
  int newFriends = 1,
  FriendsState? friendsState,
  int pending = 0,
  bool freshAccountBanner = false,
}) async {
  if (scale > 1) await tester.runAsync(loadBundledBodyFont);
  useTitleTestViewport(tester, size, scale);
  final sent = <WireSent>[];
  await withRemoteWire(
    const {},
    sent,
    (remote) async {
      final auth = buildTestAuthCase(_SignedInAuthLocal(), EmptyAuthRemote());
      final realtime = buildTestRealtimeSync();
      final effects = FakeUiEffectPort();
      final screen = ScreenCubit.local(effects);
      final invitations = InvitationRepository(remote);
      final presence = _PresenceRepository();
      final names = ContactNameStore();
      final contacts = ContactsCase(
        FakeContactsRepository(),
        auth,
        names,
        realtime.case_,
        env: const Env(),
        logger: Logger.detached('PeopleChromeTest'),
      );
      final friendsCase = FriendsCase(
        _Capabilities(),
        invitations,
        _Likes(),
        _FriendsRepository(),
        presence,
        contacts,
        auth,
        realtime.case_,
        FakeBlockCase(),
      );
      final loaded = friendsState ?? _friendsState(friends, newFriends);
      // A fresh account opens People before its (empty) list has loaded.
      final friendsCubit = _Friends(
        freshAccountBanner ? const FriendsState(friends: {}) : loaded,
      );
      GetIt.I.pushNewScope(
        init: (scope) {
          scope
            ..registerSingleton<AuthCase>(auth)
            ..registerSingleton<UiEffectPort>(effects)
            ..registerSingleton<InvitationRepository>(invitations)
            ..registerSingleton<FriendsCase>(friendsCase)
            ..registerSingleton<FriendsCubit>(friendsCubit);
          if (freshAccountBanner) {
            scope
              ..registerSingleton<AuthCubit>(_FreshAccountAuth())
              ..registerSingleton<SettingsCubit>(_FreshAccountSettings())
              ..registerSingleton<CredentialsCase>(
                CredentialsCase(
                  _BannerCredentialsRepository(),
                  _SignedInAuthLocal(),
                ),
              );
          }
        },
      );
      addTearDown(() async {
        await GetIt.I.popScope();
        await screen.close();
        await contacts.dispose();
        await names.dispose();
        await realtime.port.dispose();
      });
      try {
        final people = MultiBlocProvider(
          providers: [
            BlocProvider<ScreenCubit>.value(value: screen),
            BlocProvider<ProfileCubit>.value(value: _Viewer()),
            BlocProvider(create: (_) => PresenceCubit(presence)),
          ],
          child: const FriendsScreen(),
        );
        // Home's frame: the banner for the page, a rail beside it from 600 px
        // and the bottom bar under it on a phone.
        Widget home(Widget page) {
          final content = ShellBannerScope(
            banner: (_) => assistantOnboardingBanner(hidden: false),
            child: page,
          );
          if (size.width >= 600) {
            return Row(
              children: [
                const SizedBox(width: 88),
                Expanded(child: content),
              ],
            );
          }
          return HomeRailLayout.compact(
            bottomBar: Builder(
              builder: (context) => SizedBox(
                key: _bottomBar,
                height: context.tt.bottomNavHeight,
              ),
            ),
            child: content,
          );
        }

        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: TenturaResponsiveScope(
              child: freshAccountBanner ? home(people) : people,
            ),
          ),
        );
        await _advanceFrames(tester);
        if (freshAccountBanner) {
          friendsCubit.emitState(loaded);
          await tester.pump(const Duration(milliseconds: 100));
          await _advanceFrames(tester);
        }
        await scenario(sent);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
    responseFor: (request) async => switch (request.operationName) {
      'InvitationTtl' => {'__typename': 'query_root', 'invitationTtlHours': 48},
      'InvitationsFetchByUserId' => _invitationWire(
        pending,
        offset: request.variables['pending_offset'] as int,
        limit: request.variables['pending_limit'] as int,
      ),
      _ => throw StateError('Unexpected operation ${request.operationName}'),
    },
  );
}

FriendsState _friendsState(int count, int newCount) => FriendsState(
  firstLoadDone: true,
  friends: {
    for (var i = 0; i < count; i++)
      'person-$i': Profile(id: 'person-$i', displayName: 'Ada $i', myVote: 1),
  },
  listMeta: {
    for (var i = 0; i < newCount; i++)
      'person-$i': PersonListMeta(
        id: 'person-$i',
        newSince: DateTime.utc(2026, 12, 16),
      ),
  },
);

Map<String, dynamic> _invitationWire(
  int pending, {
  required int offset,
  required int limit,
}) => {
  '__typename': 'query_root',
  'pending': [
    for (final i in Iterable<int>.generate(pending).skip(offset).take(limit))
      {
        '__typename': 'invitation',
        'id': 'Iabc123def45$i',
        'beacon_id': null,
        'invited_id': null,
        'addressee_name': ['Clara', 'Daria'][i],
        'invite_origin': null,
        'accepted_at': null,
        'created_at': '2026-12-16T00:00:00+00:00',
        'updated_at': '2026-12-16T00:00:00+00:00',
        'invited': null,
        'beacon': null,
      },
  ],
  'accepted': <Object?>[],
  'pending_count': {
    '__typename': 'invitation_aggregate',
    'aggregate': {
      '__typename': 'invitation_aggregate_fields',
      'count': pending,
    },
  },
};

class _SignedInAuthLocal extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value('Uviewer000001');
}

class _Friends extends Mock implements FriendsCubit {
  _Friends(this.state);

  final _states = StreamController<FriendsState>.broadcast();

  @override
  FriendsState state;

  @override
  Stream<FriendsState> get stream => _states.stream;

  void emitState(FriendsState next) => _states.add(state = next);
}

class _Viewer extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'Uviewer000001', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _PresenceRepository extends Fake implements PresenceRepository {
  @override
  Stream<Map<String, UserPresenceStatus>> get presenceChanges =>
      const Stream.empty();
}

class _Capabilities extends Fake implements PeopleContextRepositoryPort {}

class _Likes extends Fake implements LikeRemoteRepository {}

class _FriendsRepository extends Fake implements FriendsRemoteRepository {}

class _FreshAccountAuth extends Mock implements AuthCubit {
  @override
  AuthState get state => AuthState(
    updatedAt: DateTime.utc(2026, 12, 25),
    currentAccountId: 'Uviewer000001',
    registeredThisSession: true,
  );

  @override
  Stream<AuthState> get stream => const Stream.empty();
}

class _FreshAccountSettings extends Mock implements SettingsCubit {
  @override
  SettingsState get state => const SettingsState();

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

class _BannerCredentialsRepository extends Fake
    implements CredentialsRepository {}
