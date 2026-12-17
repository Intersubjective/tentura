import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/friends/data/repository/friends_remote_repository.dart';
import 'package:tentura/features/friends/domain/entity/person_list_meta.dart';
import 'package:tentura/features/friends/domain/people_list_order.dart';
import 'package:tentura/features/friends/ui/bloc/friends_cubit.dart';
import 'package:tentura/features/friends/ui/widget/people_list_pane.dart';
import 'package:tentura/features/friends/ui/widget/people_ordered_list.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/widget/relative_timestamp_ticker.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/people_section_expectations.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

Profile _person(
  String id, {
  String name = '',
  DateTime? lastSeen,
}) => Profile(
  id: id,
  displayName: name.isEmpty ? id : name,
  presenceLastSeenAt: lastSeen,
);

class _PaneFriendsCubit extends Mock implements FriendsCubit {
  _PaneFriendsCubit(this._state);

  final FriendsState _state;

  @override
  FriendsState get state => _state;

  @override
  Stream<FriendsState> get stream => Stream<FriendsState>.value(_state);
}

class _ViewerCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(
    profile: Profile(id: 'viewer', displayName: 'Viewer'),
  );

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

class _PresenceCubit extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

void main() {
  group('Only the selected person fills the clipped section card', () {
    for (final (surface, size) in [
      ('phone', const Size(390, 844)),
      ('desktop', const Size(1440, 900)),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'selection reaches the clipped section edge only for the selected row on $surface in ${brightness.name}',
          (tester) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await _pumpSectionList(
              tester,
              TenturaListDetailSelection(
                selectedId: 'ada',
                child: _orderedList(
                  FriendsState(
                    friends: {
                      'ada': _person('ada', name: 'Ada'),
                      'boris': _person('boris', name: 'Boris'),
                    },
                  ),
                ),
              ),
              theme: brightness == Brightness.dark
                  ? TenturaTheme.dark()
                  : TenturaTheme.light(),
            );
            expect(tester.takeException(), isNull);
            final selected = accountRow('Ada');
            final unselected = accountRow('Boris');
            expect(selected, findsOneWidget);
            expect(unselected, findsOneWidget);
            final color = tester.element(selected).tt.selection;
            final selectionPaint = find.byWidgetPredicate(
              (widget) => widget is Material && widget.color == color,
            );
            final fill = find.descendant(
              of: selected,
              matching: selectionPaint,
            );
            expect(fill, findsOneWidget);
            expect(
              find.descendant(of: unselected, matching: selectionPaint),
              findsNothing,
            );
            final group = find.byType(TenturaTechCard);
            expect(group, findsOneWidget);
            expect(find.descendant(of: group, matching: fill), findsOneWidget);
            final clip = find.descendant(
              of: group,
              matching: find.ancestor(
                of: fill,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Material &&
                      widget.clipBehavior != Clip.none &&
                      widget.shape is RoundedRectangleBorder,
                ),
              ),
            );
            expect(clip, findsOneWidget);
            final clipRect = tester.getRect(clip);
            final fillRect = tester.getRect(fill);
            expect(
              fillRect.top,
              clipRect.top,
              reason:
                  'The card clips the first row fill at its rounded top edge, with no card-color inset',
            );
            expect(fillRect.left, clipRect.left);
            expect(fillRect.right, clipRect.right);
          },
        );
      }
    }
  });

  group('buildPeopleListSections', () {
    final t0 = DateTime.utc(2026, 11, 5, 12);
    final t1 = DateTime.utc(2026, 11, 4, 12);
    final t2 = DateTime.utc(2026, 11, 3, 12);

    test('New section is newest first with distinct reasons', () {
      final friends = {
        'a': _person('a', name: 'Anna'),
        'b': _person('b', name: 'Boris'),
        'c': _person('c', name: 'Cecilia'),
      };
      final meta = {
        'a': PersonListMeta(
          id: 'a',
          newSince: t1,
          newReason: PersonNewReason.invite,
        ),
        'b': PersonListMeta(
          id: 'b',
          newSince: t2,
          newReason: PersonNewReason.trusted,
        ),
        'c': PersonListMeta(
          id: 'c',
          newSince: t0,
          newReason: PersonNewReason.mutual,
        ),
      };
      final sections = buildPeopleListSections(
        friends: friends,
        listMeta: meta,
      );
      expect(sections.newPeople.map((p) => p.id), ['c', 'a', 'b']);
      expect(sections.rest, isEmpty);
    });

    test('Nobody appears in both New and the main list', () {
      final friends = {
        'new': _person('new', name: 'New'),
        'old': _person('old', name: 'Old'),
      };
      final meta = {
        'new': PersonListMeta(
          id: 'new',
          newSince: t0,
          newReason: PersonNewReason.trusted,
          lastInteractionAt: t0,
        ),
        'old': PersonListMeta(
          id: 'old',
          lastInteractionAt: t1,
        ),
      };
      final sections = buildPeopleListSections(
        friends: friends,
        listMeta: meta,
      );
      expect(sections.newPeople.single.id, 'new');
      expect(sections.rest.single.id, 'old');
    });

    test('Main list orders by interaction, then last seen, then name', () {
      final seenRecent = DateTime.utc(2026, 11, 5, 8);
      final seenOlder = DateTime.utc(2026, 11, 1, 8);
      final friends = {
        'zara': _person('zara', name: 'Zara', lastSeen: seenOlder),
        'mike': _person('mike', name: 'Mike', lastSeen: seenRecent),
        'amy': _person('amy', name: 'Amy'),
        'boris': _person('boris', name: 'Boris'),
      };
      final meta = {
        'amy': PersonListMeta(
          id: 'amy',
          lastInteractionAt: DateTime.utc(2026, 11, 5, 10),
        ),
        'boris': PersonListMeta(
          id: 'boris',
          lastInteractionAt: DateTime.utc(2026, 11, 4, 10),
        ),
        'mike': const PersonListMeta(id: 'mike'),
        'zara': const PersonListMeta(id: 'zara'),
      };
      final sections = buildPeopleListSections(
        friends: friends,
        listMeta: meta,
      );
      expect(sections.newPeople, isEmpty);
      expect(sections.rest.map((p) => p.id), ['amy', 'boris', 'mike', 'zara']);
    });

    test('Optimistic local trust puts a person at the top of New', () {
      final friends = {'x': _person('x', name: 'Xena')};
      final now = DateTime.utc(2026, 11, 5, 16);
      final sections = buildPeopleListSections(
        friends: friends,
        listMeta: const {},
        optimisticNew: {
          'x': PersonListMeta(
            id: 'x',
            newSince: now,
            newReason: PersonNewReason.trusted,
          ),
        },
      );
      expect(sections.newPeople.single.id, 'x');
    });
  });

  group('PeopleOrderedList widget', () {
    setUp(() async {
      await initializeDateFormatting('ru');
      RelativeTimestampTicker.debugClock = () => DateTime.utc(2026, 11, 5, 15);
    });
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    testWidgets('RU phone shows New reasons and hides empty section', (
      tester,
    ) async {
      final now = RelativeTimestampTicker.now();
      final inviteAt = now.subtract(const Duration(days: 2));
      final trustedAt = now.subtract(const Duration(days: 5));
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('ru'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
                BlocProvider<ScreenCubit>.value(
                  value: ScreenCubit.local(FakeUiEffectPort()),
                ),
              ],
              child: Scaffold(
                body: SingleChildScrollView(
                  child: PeopleOrderedList(
                    friends: {
                      'inv': _person('inv', name: 'Анна К.'),
                      'tr': _person('tr', name: 'Борис'),
                      'rest': _person('rest', name: 'Дмитрий'),
                    },
                    friendContexts: const {},
                    listMeta: {
                      'inv': PersonListMeta(
                        id: 'inv',
                        newSince: inviteAt,
                        newReason: PersonNewReason.invite,
                      ),
                      'tr': PersonListMeta(
                        id: 'tr',
                        newSince: trustedAt,
                        newReason: PersonNewReason.trusted,
                      ),
                      'rest': PersonListMeta(
                        id: 'rest',
                        lastInteractionAt: now.subtract(
                          const Duration(hours: 3),
                        ),
                      ),
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final l10n = lookupL10n(const Locale('ru'));
      expect(peopleSectionText(l10n.friendsPeopleSectionNew), findsOneWidget);
      expect(
        find.text(
          l10n.friendsPeopleNewReasonInvite(l10n.relativeTimeDaysAgo(2)),
        ),
        findsOneWidget,
      );
      final trustedSubtitle = l10n.friendsPeopleNewReasonTrusted(
        l10n.relativeTimeDaysAgo(5),
      );
      expect(trustedSubtitle, startsWith('Вы доверяете'));
      expect(trustedSubtitle, isNot(contains('доверились')));
      expect(find.text(trustedSubtitle), findsOneWidget);
      expect(find.text('Дмитрий'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PeopleListPane uses the same ordered list', (tester) async {
      final state = FriendsState(
        friends: {
          'n': _person('n', name: 'Nova'),
          'r': _person('r', name: 'Rest'),
        },
        listMeta: {
          'n': PersonListMeta(
            id: 'n',
            newSince: DateTime.utc(2026, 11, 5),
            newReason: PersonNewReason.trusted,
          ),
          'r': const PersonListMeta(id: 'r'),
        },
        firstLoadDone: true,
      );
      final cubit = _PaneFriendsCubit(state);
      GetIt.I.registerSingleton<FriendsCubit>(cubit);
      addTearDown(() => GetIt.I.unregister<FriendsCubit>());
      await usePhoneSurface(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(
            child: MultiBlocProvider(
              providers: [
                BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
                BlocProvider<ScreenCubit>.value(
                  value: ScreenCubit.local(FakeUiEffectPort()),
                ),
              ],
              child: const PeopleListPane(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(peopleSectionText('New'), findsOneWidget);
      final nova = find.text('Nova');
      final rest = find.text('Rest');
      expect(tester.getTopLeft(nova).dy < tester.getTopLeft(rest).dy, isTrue);
    });
  });

  group('People section cards', () {
    final mixed = FriendsState(
      friends: {
        'anna': _person('anna', name: 'Anna'),
        'ben': _person('ben', name: 'Ben'),
        'clara': _person('clara', name: 'Clara'),
        'dina': _person('dina', name: 'Dina'),
        'eva': _person('eva', name: 'Eva'),
      },
      listMeta: {
        'anna': PersonListMeta(
          id: 'anna',
          newSince: DateTime.utc(2026, 11, 5),
          newReason: PersonNewReason.invite,
        ),
        'ben': PersonListMeta(
          id: 'ben',
          newSince: DateTime.utc(2026, 11, 4),
          newReason: PersonNewReason.trusted,
        ),
        'eva': PersonListMeta(
          id: 'eva',
          lastInteractionAt: DateTime.utc(2026, 11, 3),
        ),
      },
      firstLoadDone: true,
    );

    setUp(() {
      RelativeTimestampTicker.debugClock = () => DateTime.utc(2026, 11, 6);
    });
    tearDown(() => RelativeTimestampTicker.debugClock = null);

    for (final (surfaceName, size) in [
      ('phone', const Size(390, 844)),
      ('desktop', const Size(1440, 900)),
    ]) {
      for (final brightness in Brightness.values) {
        testWidgets(
          'New and Trusted have separate counted groups in activity order '
          'on $surfaceName in ${brightness.name} mode',
          (tester) async {
            await tester.binding.setSurfaceSize(size);
            addTearDown(() => tester.binding.setSurfaceSize(null));
            await _pumpSectionList(
              tester,
              _orderedList(mixed),
              theme: brightness == Brightness.dark
                  ? TenturaTheme.dark()
                  : TenturaTheme.light(),
            );

            expect(tester.takeException(), isNull);
            final l10n = lookupL10n(const Locale('en'));
            final newHeader = expectPeopleSectionHeader(
              tester,
              l10n.friendsPeopleSectionNew,
              2,
            );
            final trustedHeader = expectPeopleSectionHeader(
              tester,
              l10n.friendsPeopleSectionTrusted,
              3,
            );
            expect(find.byType(TenturaSectionHeader), findsNWidgets(2));
            expect(find.byType(TenturaTechCard), findsNWidgets(2));
            final newCard = expectPeopleSectionCard(tester, [
              accountRow('Anna'),
              accountRow('Ben'),
            ]);
            final trustedCard = expectPeopleSectionCard(tester, [
              accountRow('Eva'),
              accountRow('Clara'),
              accountRow('Dina'),
            ]);
            expectPeopleVerticalOrder(tester, [
              newHeader,
              newCard,
              trustedHeader,
              trustedCard,
            ]);
            final namesInOrder = tester
                .widgetList<NetworkPersonCard>(find.byType(NetworkPersonCard))
                .map((row) => row.profile.displayName);
            expect(namesInOrder, ['Anna', 'Ben', 'Eva', 'Clara', 'Dina']);
          },
        );
      }
    }

    for (final (language, expected) in [
      ('en', 'Trusted'),
      ('ru', 'Доверенные'),
    ]) {
      test('the Trusted section has its own $language translation', () {
        expect(
          lookupL10n(Locale(language)).friendsPeopleSectionTrusted,
          expected,
        );
      });
    }

    testWidgets('Trusted heading follows its translation, not tab copy', (
      tester,
    ) async {
      final copy = _TrustedHeadingCopy();
      await _pumpSectionList(
        tester,
        _orderedList(mixed),
        localizationsOverride: _TrustedHeadingDelegate(copy),
      );

      expect(tester.takeException(), isNull);
      expectPeopleSectionHeader(tester, copy.friendsPeopleSectionTrusted, 3);
      expect(peopleSectionText('Trusted'), findsNothing);
      expect(peopleSectionText(copy.friendsTitle), findsNothing);
    });

    testWidgets(
      'wire metadata gives each person one place in the ordered list',
      (
        tester,
      ) async {
        const invitee = Profile(id: 'Ufriend000001', displayName: 'Ada');
        const other = Profile(id: 'Ufriend000002', displayName: 'Boris');
        final at = DateTime.utc(2026, 11, 5);
        final sent = <WireSent>[];
        final mapped = await tester.runAsync(() async {
          late final Map<String, PersonListMeta> result;
          await withRemoteWire(
            {
              'PeopleListMetaFetch': {
                'peopleListMeta': [
                  {
                    '__typename': 'v2_PersonListMeta',
                    'id': invitee.id,
                    'newSince': at.toIso8601String(),
                    'newReason': 'invite',
                    'lastInteractionAt': null,
                  },
                  {
                    '__typename': 'v2_PersonListMeta',
                    'id': other.id,
                    'newSince': null,
                    'newReason': null,
                    'lastInteractionAt': at.toIso8601String(),
                  },
                ],
              },
            },
            sent,
            (remote) async {
              result = await FriendsRemoteRepository(
                remoteApiService: remote,
                log: Logger('test'),
              ).fetchPeopleListMeta().timeout(const Duration(seconds: 5));
            },
          );
          return result;
        });
        expect(sent.single.operationName, 'PeopleListMetaFetch');
        expect(mapped?[invitee.id]?.newReason, PersonNewReason.invite);
        expect(mapped?[other.id]?.isNew, isFalse);
        expect(mapped?[other.id]?.lastInteractionAt, at);

        await _pumpSectionList(
          tester,
          _orderedList(
            FriendsState(
              friends: {invitee.id: invitee, other.id: other},
              listMeta: mapped!,
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        expectUniqueAccountRows(tester, [invitee.id, other.id]);
        final l10n = lookupL10n(const Locale('en'));
        final newHeader = expectPeopleSectionHeader(
          tester,
          l10n.friendsPeopleSectionNew,
          1,
        );
        final trustedHeader = expectPeopleSectionHeader(tester, 'Trusted', 1);
        expect(
          tester.widget<TenturaSectionHeader>(trustedHeader).label,
          l10n.friendsPeopleSectionTrusted,
        );
        final newCard = expectPeopleSectionCard(tester, [accountRow('Ada')]);
        final trustedCard = expectPeopleSectionCard(tester, [
          accountRow('Boris'),
        ]);
        expectPeopleVerticalOrder(tester, [
          newHeader,
          newCard,
          trustedHeader,
          trustedCard,
        ]);
      },
    );

    testWidgets('only Trusted appears when nobody is New', (tester) async {
      await _pumpSectionList(
        tester,
        _orderedList(mixed.copyWith(listMeta: {})),
      );

      expect(peopleSectionText('New'), findsNothing);
      expectPeopleSectionHeader(tester, 'Trusted', 5);
      expect(find.byType(TenturaSectionHeader), findsOneWidget);
      expect(find.byType(TenturaTechCard), findsOneWidget);
      expectPeopleSectionCard(tester, [
        for (final person in mixed.friends.values)
          accountRow(person.displayName),
      ]);
    });

    testWidgets('only New appears when everyone is New', (tester) async {
      await _pumpSectionList(
        tester,
        _orderedList(
          mixed.copyWith(
            friends: {
              'anna': mixed.friends['anna']!,
              'ben': mixed.friends['ben']!,
            },
          ),
        ),
      );

      expect(peopleSectionText('Trusted'), findsNothing);
      expectPeopleSectionHeader(tester, 'New', 2);
      expect(find.byType(TenturaSectionHeader), findsOneWidget);
      expect(find.byType(TenturaTechCard), findsOneWidget);
      expectPeopleSectionCard(tester, [accountRow('Anna'), accountRow('Ben')]);
    });

    testWidgets(
      'the profile list pane keeps the same groups as the root list',
      (
        tester,
      ) async {
        final state = mixed.copyWith(
          friends: {
            'anna': mixed.friends['anna']!,
            'eva': mixed.friends['eva']!,
          },
        );
        GetIt.I.registerSingleton<FriendsCubit>(_PaneFriendsCubit(state));
        addTearDown(() => GetIt.I.unregister<FriendsCubit>());
        await usePhoneSurface(tester);

        for (final surface in [const PeopleListPane(), _orderedList(state)]) {
          await tester.pumpWidget(const SizedBox.shrink());
          expect(find.byType(PeopleListPane), findsNothing);
          expect(find.byType(PeopleOrderedList), findsNothing);
          await _pumpSectionList(tester, surface);
          expectPeopleSectionHeader(tester, 'New', 1);
          expectPeopleSectionHeader(tester, 'Trusted', 1);
          expect(find.byType(TenturaSectionHeader), findsNWidgets(2));
          expect(find.byType(TenturaTechCard), findsNWidgets(2));
          final newCard = expectPeopleSectionCard(tester, [accountRow('Anna')]);
          final trustedCard = expectPeopleSectionCard(tester, [
            accountRow('Eva'),
          ]);
          expect(
            tester.getBottomLeft(newCard).dy,
            lessThanOrEqualTo(tester.getTopLeft(trustedCard).dy),
          );
        }
      },
    );
  });

  test('FriendsRemoteRepository maps PeopleListMetaFetch wire rows', () async {
    final sent = <WireSent>[];
    final at = DateTime.utc(2026, 11, 2, 9, 30);
    late Map<String, PersonListMeta> mapped;
    await withRemoteWire(
      {
        'PeopleListMetaFetch': {
          'peopleListMeta': [
            {
              '__typename': 'v2_PersonListMeta',
              'id': 'Ufriend000001',
              'newSince': at.toIso8601String(),
              'newReason': 'invite',
              'lastInteractionAt': at.toIso8601String(),
            },
          ],
        },
      },
      sent,
      (remote) async {
        final repo = FriendsRemoteRepository(
          remoteApiService: remote,
          log: Logger('test'),
        );
        mapped = await repo.fetchPeopleListMeta();
      },
    );
    expect(sent.single.operationName, 'PeopleListMetaFetch');
    expect(mapped['Ufriend000001']!.newReason, PersonNewReason.invite);
    expect(mapped['Ufriend000001']!.newSince, at);
    expect(mapped['Ufriend000001']!.lastInteractionAt, at);
  });
}

Widget _orderedList(FriendsState state) => Scaffold(
  body: SingleChildScrollView(
    child: PeopleOrderedList(
      friends: state.friends,
      friendContexts: state.friendContexts,
      listMeta: state.listMeta,
    ),
  ),
);

Future<void> _pumpSectionList(
  WidgetTester tester,
  Widget surface, {
  ThemeData? theme,
  LocalizationsDelegate<L10n>? localizationsOverride,
}) async {
  final screen = ScreenCubit.local(FakeUiEffectPort());
  addTearDown(screen.close);
  await tester.pumpPeopleTagsWidget(
    MaterialApp(
      theme: theme ?? TenturaTheme.light(),
      locale: const Locale('en'),
      localizationsDelegates: [
        ?localizationsOverride,
        ...L10n.localizationsDelegates,
      ],
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
            BlocProvider<PresenceCubit>.value(value: _PresenceCubit()),
            BlocProvider<ScreenCubit>.value(value: screen),
          ],
          child: surface,
        ),
      ),
    ),
  );
  await tester.pump();
}

// Declare the expected API here so the probe can override it both before and
// after the localization generator adds the getter to L10nEn.
abstract interface class _TrustedHeadingTranslation {
  String get friendsPeopleSectionTrusted;
}

class _TrustedHeadingCopy extends L10nEn implements _TrustedHeadingTranslation {
  @override
  String get friendsPeopleSectionTrusted => 'People you trust';

  @override
  String get friendsTitle => 'Trusted tab';
}

class _TrustedHeadingDelegate extends LocalizationsDelegate<L10n> {
  const _TrustedHeadingDelegate(this.copy);

  final _TrustedHeadingCopy copy;

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture(copy);

  @override
  bool shouldReload(_TrustedHeadingDelegate old) => copy != old.copy;
}
