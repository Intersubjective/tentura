// The Post participants list (a section of «О посте») lists who is in the
// conversation («В посте») and who has not opened it yet («ЕЩЁ НЕ
// ОТКРЫЛИ»), shows who brought a member in from server attribution, opens a
// profile on tap, offers «Позвать» to a member who may forward and links to
// the forwarding graph. Rows are located by what they show and where they sit,
// not by keys, so any layout that renders the M5 mockup passes.
// UI copy is asserted verbatim in Russian (docs/plans/post-ux-mockups.md, M5).

import 'package:auto_route/auto_route.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/post_view/ui/widget/post_participants_list.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/person_list_row_expectations.dart';
import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _postId = 'Bpostparticipants01';
const _viewerId = 'Uviewer';
const _viewer = Profile(id: _viewerId, displayName: 'Ольга');
const _aliceViewerId = 'Ualice';

final _createdAt = DateTime.utc(2026, 10, 2, 12);
final _seenAt = DateTime.utc(2026, 10, 2, 13);

BeaconParticipant _participant(
  String userId,
  String name, {
  int role = BeaconParticipantRoleBits.addressee,
  int roomAccess = RoomAccessBits.admitted,
  DateTime? lastSeenRoomAt,
  bool? opened,
  String? broughtByName,
  String? broughtHow,
  String? broughtById,
}) => BeaconParticipant(
  id: 'P-$userId',
  beaconId: _postId,
  userId: userId,
  userTitle: name,
  role: role,
  status: 0,
  roomAccess: roomAccess,
  createdAt: _createdAt,
  updatedAt: _createdAt,
  lastSeenRoomAt: lastSeenRoomAt,
  opened: opened ?? lastSeenRoomAt != null,
  broughtByName: broughtByName,
  broughtHow: broughtHow,
  broughtById: broughtById,
);

/// The M5 mockup: five in the conversation (author, a contact, a stranger,
/// someone Мария brought in, the viewer), two who have not opened it yet, and
/// one member who left and must not be listed anywhere.
List<BeaconParticipant> _participants() => [
  _participant(
    'Uauthor',
    'Олег',
    role: BeaconParticipantRoleBits.author,
  ),
  _participant('Umaria', 'Мария', lastSeenRoomAt: _seenAt),
  _participant('Udima', 'Дима', lastSeenRoomAt: _seenAt),
  _participant(
    'Usveta',
    'Света',
    lastSeenRoomAt: _seenAt,
    broughtByName: 'Мария',
    broughtHow: BeaconParticipantBroughtHow.forward,
  ),
  _participant(_viewerId, _viewer.displayName, lastSeenRoomAt: _seenAt),
  _participant('Ukatya', 'Катя'),
  _participant('Upavel', 'Павел'),
  _participant(
    'Uleft',
    'Игорь',
    roomAccess: RoomAccessBits.left,
    lastSeenRoomAt: _seenAt,
  ),
];

List<ForwardEdge> _edges() => const [];

/// Records pushed routes; `root` is the router itself.
class _RecordingRouter extends Mock implements RootStackRouter {
  final List<PageRouteInfo> pushed = [];

  @override
  RootStackRouter get root => this;

  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  Future<T?> push<T extends Object?>(
    PageRouteInfo route, {
    OnNavigationFailure? onFailure,
  }) async {
    pushed.add(route);
    return null;
  }

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

class _Harness {
  _Harness({
    required this.tester,
    required this.router,
    required this.navigator,
    required this.effects,
  });

  final WidgetTester tester;
  final _RecordingRouter router;
  final FakeAppNavigator navigator;
  final FakeUiEffectPort effects;

  int graphTaps = 0;
  int inviteTaps = 0;

  Rect _rect(Element e) {
    final box = e.renderObject! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Arrival note / role line under the name (subtitle), not on the same row.
  bool hasSubtitleFor(String name, Finder label) {
    final nameFinder = find.text(name);
    if (nameFinder.evaluate().isEmpty) return false;
    final nameRect = tester.getRect(nameFinder);
    return label.evaluate().any((e) {
      final r = _rect(e);
      return r.top >= nameRect.bottom - 1 &&
          r.left >= nameRect.left - 4 &&
          r.left <= nameRect.left + 8;
    });
  }

  double top(Finder f) => tester.getRect(f).top;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  String viewerId = _viewerId,
  Locale locale = const Locale('ru'),
  List<BeaconParticipant>? participants,
  List<ForwardEdge>? forwardEdges,
  bool canInvite = true,
  bool peopleTagsEnabled = kPeopleTagsEnabled,
  Size surface = const Size(420, 1000),
  TextScaler textScaler = TextScaler.noScaling,
}) async {
  final router = _RecordingRouter();
  final effects = FakeUiEffectPort();
  final harness = _Harness(
    tester: tester,
    router: router,
    navigator: registerFakeAppNavigator(),
    effects: effects,
  );

  await tester.binding.setSurfaceSize(surface);
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    StackRouterScope(
      controller: router,
      stateHash: 0,
      child: MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: locale,
        home: MediaQuery(
          data: MediaQueryData(size: surface, textScaler: textScaler),
          child: TenturaResponsiveScope(
            child: BlocProvider<ScreenCubit>(
              create: (_) => ScreenCubit(effects),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: PostParticipantsList(
                    viewerId: viewerId,
                    participants: participants ?? _participants(),
                    forwardEdges: forwardEdges ?? _edges(),
                    onForwardsGraph: () => harness.graphTaps++,
                    onInvite: canInvite ? () => harness.inviteTaps++ : null,
                    peopleTagsEnabled: peopleTagsEnabled,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
  return harness;
}

void main() {
  group('Post Details:', () {
    testWidgets(
      'People hides the group eyebrow only when everyone has opened the Post',
      (tester) async {
        await _pump(tester, locale: const Locale('en'));
        expect(find.text('In the post · 5'), findsOneWidget);
        expect(find.text('Not opened yet · 2'), findsOneWidget);
        expect(find.text('Катя'), findsOneWidget);
        await _pump(
          tester,
          locale: const Locale('en'),
          participants: [
            for (final p in _participants()) p.copyWith(opened: true),
          ],
        );
        expect(find.text('Катя'), findsOneWidget);
        expect(find.textContaining('Not opened yet'), findsNothing);
        expect(find.textContaining('In the post'), findsNothing);
      },
    );

    for (final (code, you, author) in [
      ('en', 'You', 'Author'),
      ('ru', 'Вы', 'Автор'),
    ]) {
      testWidgets(
        'People rows are at least 56 px tall and capitalize the author role ($code)',
        (tester) async {
          await _pump(tester, locale: Locale(code));
          expect(
            find.descendant(
              of: find.widgetWithText(TenturaListRow, 'Олег'),
              matching: find.text(author),
            ),
            findsOneWidget,
          );
          for (final name in [
            'Олег',
            'Мария',
            'Дима',
            'Света',
            you,
            'Катя',
            'Павел',
          ]) {
            final row = find.widgetWithText(TenturaListRow, name);
            expect(row, findsOneWidget);
            expect(
              tester.getSize(row).height,
              greaterThanOrEqualTo(56),
              reason: name,
            );
          }
        },
      );
    }
  });

  testWidgets('person list row fits a scaled compact Post and keeps its menu', (
    tester,
  ) async {
    await tester.runAsync(loadBundledBodyFont);
    final h = await _pump(
      tester,
      surface: personRowPhone,
      textScaler: personRowTextScaler,
      canInvite: false,
      peopleTagsEnabled: true,
      participants: [
        _participant(
          'Umaria',
          longRussianPersonName,
          lastSeenRoomAt: _seenAt,
          broughtByName: 'Владимир Александрович',
          broughtHow: BeaconParticipantBroughtHow.invite,
        ),
      ],
    );

    final title = find.text(longRussianPersonName);
    final row = find.ancestor(of: title, matching: personRowType('_PersonRow'));
    expect(row, findsOneWidget);
    final avatar = find.descendant(
      of: row,
      matching: find.byType(TenturaAvatar),
    );
    final tt = tester.element(title).tt;
    expect(
      tester.getTopLeft(avatar).dx - tester.getTopLeft(row).dx,
      tt.screenHPadding,
    );
    expect(
      tester.getTopLeft(title).dx - tester.getTopRight(avatar).dx,
      tt.avatarTextGap,
    );
    expect(tester.takeException(), isNull);

    final menuItem = find.text(
      lookupL10n(const Locale('ru')).peopleTagsAddToTag,
    );
    final menuButton = find.descendant(
      of: row,
      matching: find.byType(PersonMenuButton),
    );
    for (final open in <Future<void> Function()>[
      () => tester.longPress(title),
      () => tester.tap(
        title,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      ),
      () => tester.tap(menuButton),
    ]) {
      await open();
      await tester.pumpAndSettle();
      expect(menuItem, findsOneWidget);
      Navigator.of(tester.element(menuItem)).pop();
      await tester.pumpAndSettle();
    }

    await tester.tap(title);
    expect(h.navigator.intents, [
      const NavIntent('openProfile', {'id': 'Umaria'}),
    ]);
    final sharedRow = sharedPersonRow(row);
    expect(sharedRow, findsExactly(1));
    expect(
      find.descendant(
        of: sharedRow,
        matching: find.ancestor(of: title, matching: find.byType(InkWell)),
      ),
      findsExactly(1),
    );
  });

  group('Post participants screen', () {
    testWidgets('titles the screen with everyone who is in or invited', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.widgetWithText(TenturaSectionHeader, 'Люди'), findsOneWidget);
      expect(find.widgetWithText(TenturaCountBadge, '7'), findsOneWidget);
    });

    testWidgets('counts and lists the members in the conversation', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.text('В посте · 5'), findsOneWidget);
      for (final name in ['Олег', 'Мария', 'Дима', 'Света', 'Вы']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
    });

    testWidgets('marks the author and shows the viewer as «Вы»', (
      tester,
    ) async {
      final h = await _pump(tester);

      expect(h.hasSubtitleFor('Олег', find.text('Автор')), isTrue);
      expect(find.text('Вы'), findsOneWidget);
      expect(find.text(_viewer.displayName), findsNothing);
    });

    testWidgets('counts the members who have not opened the Post yet', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.text('Ещё не открыли · 2'), findsOneWidget);
    });

    testWidgets('lists the names of the members who have not opened it '
        'under the unopened heading', (tester) async {
      final h = await _pump(tester);

      final heading = h.top(find.text('Ещё не открыли · 2'));
      expect(h.top(find.text('Катя')), greaterThan(heading));
      expect(h.top(find.text('Павел')), greaterThan(heading));
    });

    testWidgets('keeps members who have opened the Post out of the '
        'unopened section', (tester) async {
      final h = await _pump(tester);

      final conversation = h.top(find.text('В посте · 5'));
      final unopened = h.top(find.text('Ещё не открыли · 2'));
      for (final name in ['Олег', 'Мария', 'Дима', 'Света', 'Вы']) {
        final y = h.top(find.text(name));
        expect(y, greaterThan(conversation), reason: name);
        expect(y, lessThan(unopened), reason: name);
      }
    });

    testWidgets('a single unopened member is the only one under the '
        'unopened heading', (tester) async {
      final h = await _pump(
        tester,
        participants: [
          _participant(
            'Uauthor',
            'Олег',
            role: BeaconParticipantRoleBits.author,
          ),
          _participant('Umaria', 'Мария', lastSeenRoomAt: _seenAt),
          _participant('Udima', 'Дима', lastSeenRoomAt: _seenAt),
          _participant(
            _viewerId,
            _viewer.displayName,
            lastSeenRoomAt: _seenAt,
          ),
          _participant('Ukatya', 'Катя'),
        ],
      );

      expect(find.text('В посте · 4'), findsOneWidget);
      expect(find.text('Ещё не открыли · 1'), findsOneWidget);
      final heading = h.top(find.text('Ещё не открыли · 1'));
      expect(h.top(find.text('Катя')), greaterThan(heading));
      expect(h.top(find.text('Дима')), lessThan(heading));
      expect(h.top(find.text('Мария')), lessThan(heading));
    });

    testWidgets('lists a member who left in neither section', (tester) async {
      await _pump(tester);

      expect(find.text('Игорь'), findsNothing);
    });

    testWidgets('omits the unopened section when everyone has opened it', (
      tester,
    ) async {
      await _pump(
        tester,
        participants: [
          _participant(
            'Uauthor',
            'Олег',
            role: BeaconParticipantRoleBits.author,
          ),
          _participant(
            _viewerId,
            _viewer.displayName,
            lastSeenRoomAt: _seenAt,
          ),
        ],
      );

      expect(find.textContaining('В посте ·'), findsNothing);
      expect(find.widgetWithText(TenturaCountBadge, '2'), findsOneWidget);
      expect(find.textContaining('Ещё не открыли'), findsNothing);
    });

    testWidgets('names who brought a member in, from server attribution', (
      tester,
    ) async {
      final h = await _pump(tester);

      expect(h.hasSubtitleFor('Света', find.text('переслано: Мария')), isTrue);
    });

    testWidgets('participant rows offer no inline trust control', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.byType(Switch), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
    });

    testWidgets('tapping a person opens their profile', (tester) async {
      final h = await _pump(tester);

      await tester.tap(find.text('Дима'));
      await tester.pump();

      expect(h.navigator.intents, [
        const NavIntent('openProfile', {'id': 'Udima'}),
      ]);
    });

    testWidgets('tapping a member who has not opened the Post opens the '
        'profile too', (tester) async {
      final h = await _pump(tester);

      await tester.tap(find.text('Катя'));
      await tester.pump();

      expect(h.navigator.intents, [
        const NavIntent('openProfile', {'id': 'Ukatya'}),
      ]);
    });

    testWidgets('«Как пост дошёл до людей» opens the forwarding graph', (
      tester,
    ) async {
      final h = await _pump(tester);

      await tester.tap(find.textContaining('Как пост дошёл до людей'));
      await tester.pump();

      expect(h.graphTaps, 1);
    });

    testWidgets('offers «Позвать» to a member who may forward', (
      tester,
    ) async {
      final h = await _pump(tester);

      await tester.tap(find.textContaining('Позвать'));
      await tester.pump();

      expect(h.inviteTaps, 1);
    });

    // #723: the button was announced as a bare «Invite», the same word the
    // rows use for «invited by …».
    testWidgets('«Позвать» has its own screen reader name', (tester) async {
      final semantics = tester.ensureSemantics();
      final h = await _pump(tester);

      final invite = find.semantics.byLabel('Позвать кого-нибудь в этот пост');
      expect(invite, findsOne);
      expect(
        invite.evaluate().single,
        isSemantics(isButton: true, hasTapAction: true),
      );
      expect(find.semantics.byLabel('Позвать'), findsNothing);

      tester.semantics.tap(invite);
      await tester.pump();
      expect(h.inviteTaps, 1);
      semantics.dispose();
    });

    testWidgets('offers no «Позвать» to a member who may not forward', (
      tester,
    ) async {
      await _pump(tester, canInvite: false);

      expect(find.textContaining('Позвать'), findsNothing);
    });

    testWidgets(
      '375×667 RU: headings and brought-by line fit without overflow',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        final h = await _pump(tester, surface: kPhoneSurface);

        expect(tester.takeException(), isNull);
        expect(
          find.widgetWithText(TenturaSectionHeader, 'Люди'),
          findsOneWidget,
        );
        expect(find.widgetWithText(TenturaCountBadge, '7'), findsOneWidget);
        expect(find.text('В посте · 5'), findsOneWidget);
        expect(h.hasSubtitleFor('Света', find.text('переслано: Мария')), isTrue);
        expect(find.byType(Switch), findsNothing);
      },
    );

    testWidgets(
      '375×667 RU: invited-by line shows in full without overflow',
      (tester) async {
        await usePhoneSurface(tester);
        const inviter = 'Q71VeryLongInviterNameThatPreviouslyEllipsizedOnPhone';
        final l10n = lookupL10n(const Locale('ru'));
        await _pump(
          tester,
          surface: kPhoneSurface,
          participants: [
            _participant(
              'Uauthor',
              'Олег',
              role: BeaconParticipantRoleBits.author,
              lastSeenRoomAt: _seenAt,
            ),
            _participant(
              _viewerId,
              _viewer.displayName,
              lastSeenRoomAt: _seenAt,
            ),
            _participant(
              'Uinvitee',
              'Катя',
              lastSeenRoomAt: _seenAt,
              broughtByName: inviter,
              broughtHow: BeaconParticipantBroughtHow.invite,
            ),
          ],
        );

        final note = l10n.postParticipantInvitedBy(inviter);
        expect(find.text(note), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Post participant arrival note (broughtBy / broughtHow)', () {
    testWidgets('invite: shows invited-by from server, not forward edges', (
      tester,
    ) async {
      final h = await _pump(
        tester,
        locale: const Locale('en'),
        viewerId: _aliceViewerId,
        forwardEdges: const [],
        participants: [
          _participant(
            'Uauthor',
            'Author',
            role: BeaconParticipantRoleBits.author,
            lastSeenRoomAt: _seenAt,
          ),
          _participant(
            _aliceViewerId,
            'Alice',
            lastSeenRoomAt: _seenAt,
          ),
          _participant(
            'Usam',
            'Sam',
            lastSeenRoomAt: _seenAt,
            broughtByName: 'Bob GQ',
            broughtHow: BeaconParticipantBroughtHow.invite,
          ),
        ],
      );

      expect(h.hasSubtitleFor('Sam', find.text('invited by Bob GQ')), isTrue);
    });

    testWidgets('forward: shows via from server', (tester) async {
      final h = await _pump(
        tester,
        locale: const Locale('en'),
        viewerId: _aliceViewerId,
        forwardEdges: const [],
        participants: [
          _participant(
            'Uauthor',
            'Author',
            role: BeaconParticipantRoleBits.author,
            lastSeenRoomAt: _seenAt,
          ),
          _participant(
            _aliceViewerId,
            'Alice',
            lastSeenRoomAt: _seenAt,
          ),
          _participant(
            'Usam',
            'Sam',
            lastSeenRoomAt: _seenAt,
            broughtByName: 'Bob GQ',
            broughtHow: BeaconParticipantBroughtHow.forward,
          ),
        ],
      );

      expect(h.hasSubtitleFor('Sam', find.text('via Bob GQ')), isTrue);
    });

    testWidgets('omits a line when broughtBy is null', (tester) async {
      await _pump(
        tester,
        locale: const Locale('en'),
        viewerId: _aliceViewerId,
        forwardEdges: const [],
        participants: [
          _participant(
            'Uauthor',
            'Author',
            role: BeaconParticipantRoleBits.author,
            lastSeenRoomAt: _seenAt,
          ),
          _participant(
            _aliceViewerId,
            'Alice',
            lastSeenRoomAt: _seenAt,
          ),
          _participant('Usam', 'Sam', lastSeenRoomAt: _seenAt),
        ],
      );

      expect(find.textContaining('invited by'), findsNothing);
      expect(find.textContaining('via '), findsNothing);
    });
  });
}
