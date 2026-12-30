import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:tentura/data/repository/presence_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/invitation_entity.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/people_context_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/domain/constellation_trust_badge.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_node_ring_layer.dart';
import 'package:tentura/features/graph/ui/widget/graph_legend_edge_swatch.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/use_case/friends_case.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/friends_app_bar_actions.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/ui/bloc/invitation_cubit.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/phantoms/data/repository/person_note_repository.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/person_note_repository_port.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/dialog/share_code_dialog.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/contact_badge_legend.dart';

import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_clock_port.dart';
import '../../support/fake_wake_up_port.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/vcard_contact_picker.dart';
import '../../support/typography_expectations.dart';
import '../auth/auth_test_helpers.dart';
import '../constellation/fixtures/constellation_reference_fixture.dart';
import '../../support/fake_block_case.dart';
import '../../support/popup_menu_geometry.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../contacts/contacts_case_test.dart';

class _MockFriendsCubit extends Mock implements FriendsCubit {
  _MockFriendsCubit([this.state = const FriendsState(friends: {})]);

  @override
  final FriendsState state;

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

class _FakePresenceRepository extends Fake implements PresenceRepository {
  @override
  Stream<Map<String, UserPresenceStatus>> get presenceChanges =>
      const Stream.empty();
}

class _FakeInvitationRepository extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: 0,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _SignedInAuthLocal extends EmptyAuthLocal {
  @override
  Stream<String> currentAccountChanges() => Stream.value('account-1');
}

/// One pending people invite and one pending invite to a request.
class _PendingInvitesRepository extends _FakeInvitationRepository {
  static final _at = DateTime.utc(2026, 10, 20, 12);

  static final pending = [
    InvitationEntity(
      id: 'I0000000000a',
      createdAt: _at,
      updatedAt: _at,
      addresseeName: 'Ann',
    ),
    InvitationEntity(
      id: 'I0000000000b',
      createdAt: _at.add(const Duration(minutes: 1)),
      updatedAt: _at.add(const Duration(minutes: 1)),
      addresseeName: 'Bob',
      beaconId: 'B000000000001',
      beaconTitle: 'Move on Saturday',
    ),
  ];

  @override
  Future<InvitationsFetchResult> fetchMine({
    int pendingOffset = 0,
    int pendingLimit = 0,
    int acceptedOffset = 0,
    int acceptedLimit = 0,
  }) async => (
    pending: pendingOffset == 0 ? pending : <InvitationEntity>[],
    accepted: <InvitationEntity>[],
    pendingCount: pending.length,
  );
}

Future<void> _pumpFriendsAppBarActions(
  WidgetTester tester, {
  required VoidCallback onSearch,
  required VoidCallback onCreateInvitation,
  required VoidCallback onScanInvitationQr,
  required VoidCallback onBlockedPeople,
  Size size = const Size(320, 640),
  Locale? locale,
  double textScale = 1,
}) async {
  await tester.runAsync(loadBundledBodyFont);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: child!,
      ),
      home: Scaffold(
        appBar: AppBar(
          actions: [
            FriendsAppBarActions(
              onSearch: onSearch,
              onCreateInvitation: onCreateInvitation,
              onScanInvitationQr: onScanInvitationQr,
              onBlockedPeople: onBlockedPeople,
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _scanInvite = Key('friends.app_bar.scan_invite');
final _more = find.byKey(TestIds.key(TestIds.friendsMore));
final _trustInfo = find.byKey(TestIds.key(TestIds.friendsTrustInfo));

Future<void> _openMore(WidgetTester tester) async {
  await tester.tap(_more);
  await tester.pumpAndSettle();
}

void main() {
  group('FriendsAppBarActions', () {
    for (final width in [320.0, 1440.0]) {
      testWidgets(
        'only Search, Add person and More occupy the bar at $width px',
        (
          tester,
        ) async {
          final l10n = lookupL10n(const Locale('en'));
          await _pumpFriendsAppBarActions(
            tester,
            size: Size(width, 900),
            onSearch: () {},
            onCreateInvitation: () {},
            onScanInvitationQr: () {},
            onBlockedPeople: () {},
          );
          expect(tester.takeException(), isNull);
          for (final (id, tooltip) in [
            (TestIds.friendsPeopleSearch, 'Search people'),
            (TestIds.friendsAddPerson, 'Add person'),
          ]) {
            final button = find.byKey(TestIds.key(id));
            expect(button, findsOneWidget);
            expect(tester.widget<IconButton>(button).tooltip, tooltip);
          }
          expect(_more, findsOneWidget);
          expect(find.byTooltip('More'), findsOneWidget);
          expect(find.byTooltip('Scan invite code'), findsNothing);
          expect(find.byTooltip(l10n.trustInfoTitle), findsNothing);
          expect(find.text('Blocked people'), findsNothing);
          expect(
            find.descendant(
              of: find.byType(FriendsAppBarActions),
              matching: find.byType(IconButton),
            ),
            findsNWidgets(3),
          );
        },
      );

      testWidgets(
        'More offers scan, trust guidance and blocked people at $width px',
        (
          tester,
        ) async {
          await _pumpFriendsAppBarActions(
            tester,
            size: Size(width, 900),
            onSearch: () {},
            onCreateInvitation: () {},
            onScanInvitationQr: () {},
            onBlockedPeople: () {},
          );
          await _openMore(tester);
          final items = overflowMenuRows;
          expect(items, findsNWidgets(3));
          expect(
            find.descendant(of: items, matching: find.text('Scan invite code')),
            findsOneWidget,
          );
          expect(find.byKey(_scanInvite), findsOneWidget);
          expect(
            find.descendant(of: items, matching: find.text('How trust works')),
            findsOneWidget,
          );
          expect(_trustInfo, findsOneWidget);
          expect(
            find.descendant(of: items, matching: find.text('Blocked people')),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets(
      'More opens trust guidance with Field swatches and edge explanations',
      (
        tester,
      ) async {
        const locale = Locale('ru');
        final l10n = lookupL10n(locale);

        for (final size in [kPhoneSurface, const Size(1440, 900)]) {
          await _pumpFriendsAppBarActions(
            tester,
            onSearch: () {},
            onCreateInvitation: () {},
            onScanInvitationQr: () {},
            onBlockedPeople: () {},
            locale: locale,
            size: size,
            textScale: 1.3,
          );

          await _openMore(tester);
          expect(_trustInfo, findsOneWidget);
          await tester.tap(_trustInfo);
          await tester.pumpAndSettle();

          expect(find.text(l10n.trustInfoTitle), findsOneWidget);
          expect(find.text(l10n.trustInfoBody), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(find.byType(ContactBadgeLegend), findsNothing);
          final trustSwatches = tester
              .widgetList<ConstellationTrustBadgeSwatch>(
                find.byType(ConstellationTrustBadgeSwatch),
              );
          expect(
            trustSwatches.map((swatch) => swatch.badge),
            unorderedEquals(ConstellationTrustBadge.values),
          );
          expect(find.text(l10n.graphLegendEdgesTitle), findsOneWidget);
          expect(
            find.text(l10n.graphLegendConstellationDirectConnection),
            findsOneWidget,
          );
          expect(
            find.text(l10n.graphLegendConstellationIndirectConnection),
            findsOneWidget,
          );
          expect(find.byType(GraphLegendConstellationEdgeSwatch), findsWidgets);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        }
      },
    );

    testWidgets('each action invokes exactly its callback', (tester) async {
      final calls = <String>[];
      await _pumpFriendsAppBarActions(
        tester,
        onSearch: () => calls.add('search'),
        onCreateInvitation: () => calls.add('add'),
        onScanInvitationQr: () => calls.add('scan'),
        onBlockedPeople: () => calls.add('blocked'),
      );

      await tester.tap(find.byKey(TestIds.key(TestIds.friendsPeopleSearch)));
      await tester.pump();
      expect(calls, ['search']);

      await tester.tap(find.byKey(TestIds.key(TestIds.friendsAddPerson)));
      await tester.pump();
      expect(calls, ['search', 'add']);

      calls.clear();
      await _openMore(tester);
      final scan = find.text('Scan invite code');
      expect(scan, findsOneWidget);
      await tester.tap(scan);
      await tester.pumpAndSettle();
      expect(calls, ['scan']);

      calls.clear();
      await _openMore(tester);
      await tester.tap(find.text('Blocked people'));
      await tester.pumpAndSettle();
      expect(calls, ['blocked']);

      calls.clear();
      final l10n = lookupL10n(const Locale('en'));
      expect(find.text(l10n.trustInfoBody), findsNothing);
      await _openMore(tester);
      final trust = find.text('How trust works');
      expect(trust, findsOneWidget);
      await tester.tap(trust);
      await tester.pumpAndSettle();
      expect(find.text(l10n.trustInfoTitle), findsOneWidget);
      expect(find.text(l10n.trustInfoBody), findsOneWidget);
      expect(calls, isEmpty, reason: 'Trust guidance only opens its sheet');
    });
  });

  group('Add person from People', () {
    final icon = find.byKey(TestIds.key(TestIds.friendsAddPerson));
    final footer = find.byKey(const Key('Friends.InviteFooter'));
    final emptyAction = find.descendant(
      of: find.byType(FriendsListBody),
      matching: find.byKey(TenturaEmptyState.actionKey),
    );
    const friend = Profile(
      id: 'Ufriend000001',
      displayName: 'Samuel Reed',
      contactName: 'Sam Reed',
    );

    for (final (language, label) in [
      ('en', 'Add person'),
      ('ru', 'Добавить человека'),
    ]) {
      for (final (entry, action, hasFriend) in [
        ('top-bar icon', icon, false),
        ('list footer', footer, true),
        ('empty-state action', emptyAction, false),
      ]) {
        testWidgets('$entry reads "$label" in $language', (tester) async {
          await _withPeople(
            tester,
            locale: Locale(language),
            friends: hasFriend ? {friend.id: friend} : const {},
            (people) async {
              expect(action, findsOneWidget);
              if (entry == 'top-bar icon') {
                expect(tester.widget<IconButton>(action).tooltip, label);
              } else {
                expect(
                  find.descendant(of: action, matching: find.text(label)),
                  findsOneWidget,
                );
              }
              expect(tester.takeException(), isNull);
            },
          );
        });
      }
    }

    for (final (entry, action, hasFriend) in [
      ('top-bar icon', icon, false),
      ('list footer', footer, true),
      ('empty-state action', emptyAction, false),
    ]) {
      testWidgets(
        '$entry opens the add-person form and keeps People selected',
        (tester) async {
          await _withPeople(
            tester,
            friends: hasFriend ? {friend.id: friend} : const {},
            (people) => people.openAddPerson(action),
          );
        },
      );
    }

    for (final (entry, action, hasFriend, invitationsTab) in [
      ('the top-bar icon', icon, false, false),
      ('the list footer', footer, true, false),
      ('the People empty state', emptyAction, false, false),
      (
        'the Invitations empty state',
        find.byKey(TenturaEmptyState.actionKey),
        false,
        true,
      ),
    ]) {
      testWidgets(
        'Saving from $entry refreshes People once and lists the new person',
        (tester) async {
          await _withPeople(
            tester,
            friends: hasFriend ? {friend.id: friend} : const {},
            (people) async {
              final copy = people.l10n;
              if (invitationsTab) {
                await people.tap(find.text(copy.invitationScreenTitle));
                expect(
                  find.text(copy.friendsInvitesPendingEmptyTitle),
                  findsOneWidget,
                );
              }
              final reads = people.fieldReads;
              await people.tap(action);
              expect(find.text(copy.personCreateTitle), findsOneWidget);
              int selectedTab() => tester
                  .widget<TabBarView>(find.byType(TabBarView))
                  .controller!
                  .index;
              expect(selectedTab(), invitationsTab ? 1 : 0);
              final name = find.widgetWithText(
                TextField,
                copy.personCreateName,
              );
              final editable = find.descendant(
                of: name,
                matching: find.byType(EditableText),
              );
              final save = find.widgetWithText(
                FilledButton,
                copy.personCreateAddToMap,
              );
              expect(
                tester.widget<EditableText>(editable).controller.text,
                isEmpty,
              );
              expect(tester.widget<FilledButton>(save).onPressed, isNull);
              expect(people.fieldReads, reads);
              await tester.ensureVisible(name);
              const addedName = 'Anna Neighbor';
              await tester.enterText(name, addedName);
              await tester.pump();
              await people.tap(save);
              expect(
                people.creates.single.variables,
                containsPair('name', addedName),
              );
              expect(people.creates.single.variables['position'], isNull);
              expect(
                find.text(copy.personAddedToMapHeading(addedName)),
                findsOneWidget,
              );
              await people.tap(find.text(copy.personCreateNotNow));
              expect(people.fieldReads, reads + 1);
              expect(selectedTab(), invitationsTab ? 1 : 0);
              if (invitationsTab) {
                await people.tap(find.text(copy.friendsTitle));
              }
              expect(
                find.descendant(
                  of: find.byType(PeopleWithoutAccounts),
                  matching: find.text(addedName),
                ),
                findsOneWidget,
              );
            },
          );
        },
      );
    }

    testWidgets('closing the form leaves People and the Field unchanged', (
      tester,
    ) async {
      await _withPeople(tester, (people) async {
        final readsBefore = people.fieldReads;
        final refreshesBefore = people.refreshes.calls;
        await people.openAddPerson(icon);
        final callbacksBefore = people.refreshes.savedCallbackRefreshes;
        expect(people.refreshes.enteredCreation, isFalse);
        await people.tap(find.byTooltip(people.l10n.buttonClose));
        expect(people.refreshes.enteredCreation, isFalse);
        expect(people.refreshes.savedCallbackRefreshes, callbacksBefore);
        expect(find.text(people.l10n.personCreateTitle), findsNothing);
        expect(people.creates, isEmpty);
        expect(people.refreshes.calls, refreshesBefore);
        expect(people.fieldReads, readsBefore);
        expect(find.text(people.l10n.peopleWithoutAccounts), findsNothing);
      });
    });

    testWidgets('the form saved callback refreshes the People Field snapshot', (
      tester,
    ) async {
      await _withPeople(tester, (people) async {
        await people.openAddPerson(icon);
        final readsBefore = people.fieldReads;
        final refreshesBefore = people.refreshes.calls;
        final callback = people.onSaved;
        expect(callback, isNotNull);
        await people.refreshes.observe(callback!);
        await tester.pumpAndSettle();
        expect(people.refreshes.calls, refreshesBefore + 1);
        expect(people.fieldReads, readsBefore + 1);
        expect(people.creates, isEmpty);
      });
    });

    testWidgets(
      'saving without a pin refreshes People once and places a marker on the Field',
      (tester) async {
        const name = 'Анна Соседка';
        await _withPeople(tester, locale: const Locale('ru'), (people) async {
          expect(find.text(name), findsNothing);
          final readsBefore = people.fieldReads;
          final refreshesBefore = people.refreshes.calls;
          await people.openAddPerson(icon);
          expect(people.onSaved, isNotNull);
          final callbacksBefore = people.refreshes.savedCallbackRefreshes;
          final nameField = find.widgetWithText(
            TextField,
            people.l10n.personCreateName,
          );
          await tester.ensureVisible(nameField);
          await tester.enterText(nameField, name);
          await tester.pump();
          await people.tap(
            find.widgetWithText(FilledButton, people.l10n.personCreateAddToMap),
          );
          expect(people.refreshes.enteredCreation, isTrue);
          expect(people.creates, hasLength(1));
          expect(people.creates.single.variables['name'], name);
          expect(people.creates.single.variables['position'], isNull);
          expect(people.refreshes.savedCallbackRefreshes, callbacksBefore + 1);
          expect(people.refreshes.calls, refreshesBefore + 1);
          expect(people.fieldReads, readsBefore + 1);
          await people.tap(find.text(people.l10n.personCreateNotNow));
          final section = find.byType(PeopleWithoutAccounts);
          expect(
            find.descendant(
              of: section,
              matching: find.text('Ещё не в Тентуре'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: section, matching: find.text(name)),
            findsOneWidget,
          );

          final field = people.field.createCubit(viewer: _peopleViewer);
          await field.load();
          await pumpConstellationBody(
            tester,
            field,
            size: kPhoneSurface,
          );
          await tester.pumpAndSettle();
          const markerId = 'fh:$_addedPersonId';
          expect(
            find.byKey(TestIds.key(TestIds.graphNode(markerId))),
            findsOneWidget,
          );
          expect(
            field.graphController.getPositionOrNullForId(markerId)?.isFinite,
            isTrue,
          );
        });
      },
    );

    testWidgets(
      'contact import recognizes friends and placeholders and counts only placeholders toward capacity',
      (tester) async {
        final clipboard = <MethodCall>[];
        final shared = <MethodCall>[];
        const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') clipboard.add(call);
            return null;
          })
          ..setMockMethodCallHandler(shareChannel, (call) async {
            shared.add(call);
            return 'dev.fluttercommunity.plus/share/success';
          });
        addTearDown(() {
          messenger
            ..setMockMethodCallHandler(SystemChannels.platform, null)
            ..setMockMethodCallHandler(shareChannel, null);
        });
        const otherFriend = Profile(
          id: 'Ufriend000002',
          displayName: 'Alex Silva',
          contactName: 'Alex Next Door',
        );
        const placeholders = {
          'PH000000000001': 'Mira Lane',
          'PH000000000002': 'Charlie Park',
        };
        final existingNames = [
          friend.shownName,
          otherFriend.shownName,
          ...placeholders.values,
        ];
        final capacity = kMaxActivePhantomsPerOwner - placeholders.length;
        const newcomer = 'Nora Vale';
        final picker = FilePickerPlatform.instance;
        FilePickerPlatform.instance = VCardContactPicker([
          ...existingNames,
          newcomer,
        ]);
        addTearDown(() => FilePickerPlatform.instance = picker);

        await _withPeople(
          tester,
          friends: {friend.id: friend, otherFriend.id: otherFriend},
          placeholders: placeholders,
          replayedPlaceholderId: placeholders.keys.first,
          (people) async {
            final mutationsBefore = people.mutations.length;
            await people.openAddPerson(icon);
            await people.tap(
              find.widgetWithText(
                TextButton,
                people.l10n.personCreateImportContacts,
              ),
            );
            expect(
              find.text(people.l10n.contactImportCapacity(capacity)),
              findsOneWidget,
            );
            final search = find.byWidgetPredicate(
              (widget) =>
                  widget is TextField &&
                  widget.decoration?.labelText ==
                      people.l10n.contactImportSearch,
            );
            Finder checkbox(String name) => find.byWidgetPredicate(
              (widget) => widget is Checkbox && widget.semanticLabel == name,
            );

            final contactList = find
                .descendant(
                  of: find.byType(CustomScrollView).hitTestable(),
                  matching: find.byType(Scrollable),
                )
                .first;
            Future<void> searchAndReveal(String name) async {
              await tester.enterText(search, name);
              await tester.pumpAndSettle();
              await tester.scrollUntilVisible(
                checkbox(name),
                60,
                scrollable: contactList,
              );
              await tester.pumpAndSettle();
            }

            for (final name in [...existingNames, newcomer]) {
              await searchAndReveal(name);
              final row = find
                  .ancestor(of: checkbox(name), matching: find.byType(Row))
                  .first;
              expect(row, findsOneWidget);
              expect(
                find.descendant(
                  of: row,
                  matching: find.text(people.l10n.contactImportOnMap),
                ),
                name != newcomer ? findsOneWidget : findsNothing,
                reason:
                    'Existing people are marked as already on the map: $name',
              );
              final control = tester.widget<Checkbox>(checkbox(name));
              expect(control.value, isFalse);
              expect(control.onChanged, name == newcomer ? isNotNull : isNull);
              if (name != newcomer) {
                await people.tap(checkbox(name));
                expect(tester.widget<Checkbox>(checkbox(name)).value, isFalse);
              }
            }

            final submit = find.widgetWithText(
              FilledButton,
              people.l10n.contactImportAction,
            );
            Iterable<WireSent> batches() => people.operations.where(
              (call) => call.operationName == 'PhantomCreateBatch',
            );
            expect(tester.widget<FilledButton>(submit).onPressed, isNull);
            expect(batches(), isEmpty);

            // The file still has the old name from an import whose reply was
            // lost. It is selectable locally, but the replay returns the ID
            // already counted by the Field under its current name.
            await people.tap(checkbox(newcomer));
            await people.tap(submit);
            expect(batches().single.variables['rows'], [
              containsPair('name', newcomer),
            ]);
            expect(people.mutations.skip(mutationsBefore), [
              'PhantomCreateBatch',
            ]);
            expect(clipboard, isEmpty);
            expect(shared, isEmpty);
            expect(people.invitations.creates, 0);
            expect(
              tester.widget<Checkbox>(checkbox(newcomer)).onChanged,
              isNull,
            );
            expect(
              find.text(people.l10n.contactImportCapacity(capacity)),
              findsOneWidget,
            );
          },
        );
      },
    );
  });

  group('FriendsScreen invitations copy', () {
    late FakeUiEffectPort effects;
    late ScreenCubit screenCubit;
    late _MockFriendsCubit friendsCubit;
    late AuthCase authCase;
    late ContactsCase contactsCase;
    late TestRealtimeSyncPort realtimePort;
    var registeredFriendsCubit = false;
    var registeredAuthCase = false;
    var registeredFriendsCase = false;
    var registeredInvitationRepository = false;
    var registeredUiEffectPort = false;

    setUp(() {
      effects = FakeUiEffectPort();
      screenCubit = ScreenCubit.local(effects);
      friendsCubit = _MockFriendsCubit();
      authCase = buildTestAuthCase(EmptyAuthLocal(), EmptyAuthRemote());

      final getIt = GetIt.I;
      if (!getIt.isRegistered<FriendsCubit>()) {
        getIt.registerSingleton<FriendsCubit>(friendsCubit);
        registeredFriendsCubit = true;
      }
      if (!getIt.isRegistered<AuthCase>()) {
        getIt.registerSingleton<AuthCase>(authCase);
        registeredAuthCase = true;
      }
      if (!getIt.isRegistered<InvitationRepository>()) {
        getIt.registerSingleton<InvitationRepository>(
          _FakeInvitationRepository(),
        );
        registeredInvitationRepository = true;
      }
      // FriendsScreen feeds InvitationCubit from
      // FriendsCase.invitationServerChanges (B074).
      final realtime = buildTestRealtimeSync();
      realtimePort = realtime.port;
      final realtimeCase = realtime.case_;
      contactsCase = ContactsCase(
        FakeContactsRepository(),
        authCase,
        ContactNameStore(),
        realtimeCase,
        env: const Env(),
        logger: Logger('test'),
      );
      if (!getIt.isRegistered<FriendsCase>()) {
        getIt.registerSingleton<FriendsCase>(
          FriendsCase(
            _FakePeopleContextRepository(),
            _FakeInvitationRepository(),
            _FakeLikeRemoteRepository(),
            _FakeFriendsRemoteRepository(),
            _FakePresenceRepository(),
            contactsCase,
            authCase,
            realtimeCase,
            FakeBlockCase(),
          ),
        );
        registeredFriendsCase = true;
      }
      if (!getIt.isRegistered<UiEffectPort>()) {
        getIt.registerSingleton<UiEffectPort>(effects);
        registeredUiEffectPort = true;
      }
    });

    tearDown(() async {
      await screenCubit.close();
      final getIt = GetIt.I;
      if (registeredFriendsCubit && getIt.isRegistered<FriendsCubit>()) {
        await getIt.unregister<FriendsCubit>();
      }
      if (registeredAuthCase && getIt.isRegistered<AuthCase>()) {
        await getIt.unregister<AuthCase>();
      }
      if (registeredInvitationRepository &&
          getIt.isRegistered<InvitationRepository>()) {
        await getIt.unregister<InvitationRepository>();
      }
      if (registeredFriendsCase && getIt.isRegistered<FriendsCase>()) {
        await getIt.unregister<FriendsCase>();
      }
      await contactsCase.dispose();
      await realtimePort.dispose();
      if (registeredUiEffectPort && getIt.isRegistered<UiEffectPort>()) {
        await getIt.unregister<UiEffectPort>();
      }
    });

    for (final entry in {
      'en': 'Your invites — links you created',
      'ru': 'Ваши приглашения — ссылки, которые вы создали',
    }.entries) {
      testWidgets('Invitations tab explains the section (${entry.key})', (
        tester,
      ) async {
        final profileCubit = _MockProfileCubit(
          const Profile(id: 'account-1', displayName: 'Me'),
        );
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: Locale(entry.key),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MultiBlocProvider(
              providers: [
                BlocProvider<ScreenCubit>.value(value: screenCubit),
                BlocProvider<ProfileCubit>.value(value: profileCubit),
              ],
              child: const FriendsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.fling(
          find.byType(TabBarView),
          const Offset(-400, 0),
          1000,
        );
        await tester.pumpAndSettle();

        expect(find.text(entry.value), findsOneWidget);
      });
    }
  });

  // #605 (from #452): re-opening a pending invite to a request from the
  // Invitations tab titled the share dialog «Invitation code», as for a plain
  // people invite.
  group('FriendsScreen re-opened invite', () {
    late FakeUiEffectPort effects;
    late ScreenCubit screenCubit;
    late ContactsCase contactsCase;
    late TestRealtimeSyncPort realtimePort;

    setUp(() {
      effects = FakeUiEffectPort();
      screenCubit = ScreenCubit.local(effects);
      final authCase = buildTestAuthCase(
        _SignedInAuthLocal(),
        EmptyAuthRemote(),
      );
      final realtime = buildTestRealtimeSync();
      realtimePort = realtime.port;
      contactsCase = ContactsCase(
        FakeContactsRepository(),
        authCase,
        ContactNameStore(),
        realtime.case_,
        env: const Env(),
        logger: Logger('test'),
      );
      GetIt.I
        ..registerSingleton<FriendsCubit>(_MockFriendsCubit())
        ..registerSingleton<AuthCase>(authCase)
        ..registerSingleton<InvitationRepository>(_PendingInvitesRepository())
        ..registerSingleton<FriendsCase>(
          FriendsCase(
            _FakePeopleContextRepository(),
            _FakeInvitationRepository(),
            _FakeLikeRemoteRepository(),
            _FakeFriendsRemoteRepository(),
            _FakePresenceRepository(),
            contactsCase,
            authCase,
            realtime.case_,
            FakeBlockCase(),
          ),
        )
        ..registerSingleton<UiEffectPort>(effects);
    });

    tearDown(() async {
      await screenCubit.close();
      await GetIt.I.reset();
      await contactsCase.dispose();
      await realtimePort.dispose();
    });

    Future<void> openInvite(
      WidgetTester tester, {
      required String name,
      Locale locale = const Locale('en'),
    }) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MultiBlocProvider(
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
      );
      await tester.pumpAndSettle();

      // Precondition: both pending invites are listed.
      expect(find.text('Ann'), findsOneWidget);
      expect(find.text('Bob'), findsOneWidget);

      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.byType(ShareCodeDialog), findsOneWidget);
    }

    Finder dialogText(String text) => find.descendant(
      of: find.byType(ShareCodeDialog),
      matching: find.text(text),
    );

    for (final (locale, header, plainHeader) in [
      (const Locale('en'), 'Request invite', 'Invitation code'),
      (const Locale('ru'), 'Приглашение к запросу', 'Код приглашения'),
    ]) {
      testWidgets('a request invite re-opens with the request header '
          '(${locale.languageCode})', (tester) async {
        await openInvite(tester, name: 'Bob', locale: locale);

        expect(dialogText(header), findsOneWidget);
        expect(dialogText(plainHeader), findsNothing);
        expect(
          find.descendant(
            of: find.byType(ShareCodeDialog),
            matching: find.textContaining('I0000000000b'),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets('a people invite still re-opens as Invitation code', (
      tester,
    ) async {
      await openInvite(tester, name: 'Ann');

      expect(dialogText('Invitation code'), findsOneWidget);
      expect(dialogText('Request invite'), findsNothing);
    });
  });
}

const _peopleViewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _addedPersonId = 'PH0123456789ab';
final _peopleTestTime = DateTime.utc(2026, 11, 24);

Future<void> _withPeople(
  WidgetTester tester,
  Future<void> Function(_PeopleOpenFlow) scenario, {
  Locale locale = const Locale('en'),
  Map<String, Profile> friends = const {},
  Map<String, String> placeholders = const {},
  String? replayedPlaceholderId,
}) async {
  await usePhoneSurface(tester);
  SharedPreferences.setMockInitialValues({});
  final operations = <WireSent>[];
  final mutations = <String>[];
  final people = {...placeholders};
  await withRemoteWire(
    const {},
    operations,
    (remote) async {
      final originalObserver = Bloc.observer;
      final observer = _InvitationCallObserver();
      Bloc.observer = observer;
      addTearDown(() => Bloc.observer = originalObserver);
      final invitations = _RecordingInvitesRepository();
      final auth = buildTestAuthCase(_SignedInAuthLocal(), EmptyAuthRemote());
      final realtime = buildTestRealtimeSync();
      final effects = FakeUiEffectPort();
      final screenCubit = ScreenCubit.local(effects);
      final contacts = ContactsCase(
        FakeContactsRepository(),
        auth,
        ContactNameStore(),
        realtime.case_,
        env: const Env(),
        logger: Logger.detached('PeopleContactsTest'),
      );
      addTearDown(realtime.port.dispose);
      addTearDown(contacts.dispose);
      addTearDown(screenCubit.close);
      final tags = PeopleTagsCase(
        PeopleTagsRepository(remote),
        realtime.case_,
        env: const Env(),
        logger: Logger.detached('PeopleTagsTest'),
      );
      addTearDown(tags.dispose);
      final field = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: _peopleViewer.id,
        clock: FakeClockPort(_peopleTestTime),
        wakeUp: FakeWakeUpPort(),
        realtime: realtime.case_,
      );
      GetIt.I.pushNewScope(
        init: (scope) => scope
          ..registerSingleton<AuthCase>(auth)
          ..registerSingleton<FriendsCubit>(
            _MockFriendsCubit(
              FriendsState(friends: friends, firstLoadDone: true),
            ),
          )
          ..registerSingleton<FriendsCase>(
            FriendsCase(
              _FakePeopleContextRepository(),
              invitations,
              _FakeLikeRemoteRepository(),
              _FakeFriendsRemoteRepository(),
              _FakePresenceRepository(),
              contacts,
              auth,
              realtime.case_,
              FakeBlockCase(),
            ),
          )
          ..registerSingleton<InvitationRepository>(invitations)
          ..registerSingleton<UiEffectPort>(effects)
          ..registerSingleton<PeopleTagsCase>(tags)
          ..registerSingleton<ConstellationFieldStoreCase>(field.store)
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
          ..registerSingleton<PersonNoteRepositoryPort>(
            PersonNoteRepository(remote),
          ),
      );
      addTearDown(GetIt.I.popScope);
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: TenturaTheme.light(),
            locale: locale,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MultiBlocProvider(
              providers: [
                BlocProvider<ScreenCubit>.value(value: screenCubit),
                BlocProvider(
                  create: (_) => PresenceCubit(_FakePresenceRepository()),
                ),
                BlocProvider<ProfileCubit>.value(
                  value: _MockProfileCubit(_peopleViewer),
                ),
              ],
              child: const FriendsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          operations.map((call) => call.operationName),
          contains('ConstellationFieldFetch'),
        );
        await scenario(
          _PeopleOpenFlow(
            tester,
            lookupL10n(locale),
            invitations,
            observer,
            operations,
            mutations,
            field,
          ),
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
    },
    onOperation: (call, document) {
      if (RegExp(r'^mutation\b').hasMatch(document.trimLeft())) {
        mutations.add(call.operationName);
      }
    },
    responseFor: (call) async {
      if (call.operationName == 'PhantomCreate') {
        people[_addedPersonId] = call.variables['name']! as String;
        return {'phantomCreate': _addedPersonId};
      }
      return switch (call.operationName) {
        'MyEffectiveLimits' => {
          'myEffectiveLimits': {
            '__typename': 'EffectiveLimits',
            'activePhantomCap': kMaxActivePhantomsPerOwner,
            'contactCheckDaily': 200,
          },
        },
        'PhantomCreateBatch' when replayedPlaceholderId != null => {
          'phantomCreateBatch': {
            '__typename': 'PhantomImportResult',
            'created': [
              {
                '__typename': 'PhantomImportCreated',
                'rowIndex': 0,
                'id': replayedPlaceholderId,
              },
            ],
            'existing': <Object?>[],
            'refused': <Object?>[],
          },
        },
        'ConstellationFieldFetch' ||
        'ConstellationAnchorsFetch' => constellationFieldWire(
          now: _peopleTestTime,
          viewerId: _peopleViewer.id,
          phantoms: [
            for (final person in people.entries)
              constellationPhantomWire(
                person.key,
                person.value,
                now: _peopleTestTime,
              ),
          ],
        ),
        'PersonTags' => {'personTags': <Object?>[]},
        'PersonAutoTags' => {'personAutoTags': <Object?>[]},
        'PersonTagMemberships' => {'personTagMemberships': <Object?>[]},
        _ => throw StateError('Unexpected operation ${call.operationName}'),
      };
    },
  );
}

class _PeopleOpenFlow {
  _PeopleOpenFlow(
    this.tester,
    this.l10n,
    this.invitations,
    this.observer,
    this.operations,
    this.mutations,
    this.field,
  );

  final WidgetTester tester;
  final L10n l10n;
  final _RecordingInvitesRepository invitations;
  final _InvitationCallObserver observer;
  final List<WireSent> operations;
  final List<String> mutations;
  final ConstellationStoreFixture field;

  List<WireSent> get creates => operations
      .where((call) => call.operationName == 'PhantomCreate')
      .toList();
  int get fieldReads => operations
      .where((call) => call.operationName == 'ConstellationFieldFetch')
      .length;

  // The private add-person sheet exposes its callback on the mounted widget.
  dynamic widgetOnRoute(String type) => tester.widget(
    find.byWidgetPredicate((widget) => widget.runtimeType.toString() == type),
  );

  Future<void> Function()? get onSaved =>
      widgetOnRoute('_PhantomCreateSheet').onSaved as Future<void> Function()?;

  final refreshes = _FieldRefreshObserver();

  Future<void> tap(Finder finder) => refreshes.observe(() async {
    expect(finder, findsOneWidget);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  });

  Future<void> openAddPerson(Finder action) async {
    await tap(action);
    final tabView = tester.widget<TabBarView>(find.byType(TabBarView));
    expect(
      (
        find.text(l10n.personCreateTitle).evaluate().length,
        invitations.creates,
        observer.sawCreateInvocation,
        find.byType(ShareCodeDialog).evaluate().length,
        tabView.controller!.index,
      ),
      (1, 0, false, 0, 0),
      reason:
          'Open the add-person sheet without creating or sharing an invitation or leaving People',
    );
    expect(tester.takeException(), isNull);
  }
}

// The Field facade owns a final store. Observe the first await registered by
// its real refresh call while the synchronous caller frames are still present.
class _FieldRefreshObserver {
  int calls = 0;
  int savedCallbackRefreshes = 0;
  bool enteredCreation = false;

  static final _savedLines = _savedCallbackAwaitLines();
  static final _sheetFrame = RegExp(r'phantom_create_sheet\.dart:(\d+):\d+');

  Future<void> observe(Future<void> Function() action) => runZoned(
    action,
    zoneSpecification: ZoneSpecification(
      registerUnaryCallback:
          <R, T>(self, parent, zone, R Function(T) callback) {
            final trace = StackTrace.current.toString();
            if (trace.contains('PhantomCreationCase.save')) {
              enteredCreation = true;
            }
            if (trace.contains('ConstellationFieldStoreCase.requestRefresh') &&
                trace.contains('PhantomFieldAccess.refresh')) {
              calls++;
              if (_sheetFrame
                  .allMatches(trace)
                  .any(
                    (frame) => _savedLines.contains(int.parse(frame.group(1)!)),
                  )) {
                savedCallbackRefreshes++;
              }
            }
            return parent.registerUnaryCallback(zone, callback);
          },
    ),
  );
}

// Use parsed await sites so an unrelated refresh inside the save handler
// cannot stand in for the callback supplied to the mounted sheet.
Set<int> _savedCallbackAwaitLines() {
  const path = 'lib/features/phantoms/ui/widget/phantom_create_sheet.dart';
  final parsed = parseString(
    path: path,
    content: File(path).readAsStringSync(),
  );
  final visitor = _SavedCallbackAwaits();
  parsed.unit.accept(visitor);
  return {
    for (final site in visitor.sites)
      for (
        var line = parsed.lineInfo.getLocation(site.offset).lineNumber;
        line <= parsed.lineInfo.getLocation(site.end).lineNumber;
        line++
      )
        line,
  };
}

class _SavedCallbackAwaits extends RecursiveAstVisitor<void> {
  final sites = <AwaitExpression>[];

  @override
  void visitAwaitExpression(AwaitExpression node) {
    final callback = switch (node.expression) {
      MethodInvocation(:final methodName, :final target)
          when methodName.name == 'call' =>
        target,
      FunctionExpressionInvocation(:final function) => function,
      _ => null,
    };
    if (callback?.endToken.lexeme == 'onSaved') sites.add(node);
    super.visitAwaitExpression(node);
  }
}

class _InvitationCallObserver extends BlocObserver {
  bool sawCreateInvocation = false;

  @override
  void onChange(BlocBase<dynamic> bloc, Change<dynamic> change) {
    super.onChange(bloc, change);
    // createInvitation synchronously emits loading before entering the repository.
    if (bloc is InvitationCubit &&
        StackTrace.current.toString().contains(
          'InvitationCubit.createInvitation',
        )) {
      sawCreateInvocation = true;
    }
  }
}

class _RecordingInvitesRepository extends _FakeInvitationRepository {
  int creates = 0;

  @override
  Future<InvitationEntity> create({
    required String addresseeName,
    String? beaconId,
  }) async {
    creates++;
    return InvitationEntity(
      id: 'I0000000000a',
      createdAt: _peopleTestTime,
      updatedAt: _peopleTestTime,
      addresseeName: addresseeName,
    );
  }
}
