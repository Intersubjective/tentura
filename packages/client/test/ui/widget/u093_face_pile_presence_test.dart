// U093: the request screen's team face pile (author + admitted helpers)
// shows who is online right now, with the same green dot as the chat
// avatars and the recipient picker.

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/design_system/components/tentura_presence_dot.dart';
import 'package:tentura/design_system/tentura_theme.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_involved_people_face_pile.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

const _author = Profile(id: 'u-author', displayName: 'Tab QA');
const _nina = Profile(id: 'u-nina', displayName: 'Nina Mover');
const _omar = Profile(id: 'u-omar', displayName: 'Omar Dinner');

class _PresenceCubit extends Mock implements PresenceCubit {
  _PresenceCubit(this._state);

  final Map<String, UserPresenceStatus> _state;

  @override
  Map<String, UserPresenceStatus> get state => _state;

  @override
  Stream<Map<String, UserPresenceStatus>> get stream =>
      Stream<Map<String, UserPresenceStatus>>.value(_state);
}

Widget _pile({PresenceCubit? presence, bool showPresence = true}) {
  final pile = BeaconInvolvedPeopleFacePile(
    beacon: Beacon.empty.copyWith(id: 'B1', author: _author),
    involvedProfiles: const [_nina, _omar],
    currentUserId: 'viewer',
    showPresence: showPresence,
  );
  return MaterialApp(
    theme: TenturaTheme.light(),
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(
      body: Center(
        child: presence == null
            ? pile
            : BlocProvider<PresenceCubit>.value(value: presence, child: pile),
      ),
    ),
  );
}

void main() {
  group('Facepile follows reading direction', () {
    testWidgets(
      'the first face starts at the edge and faces step toward the end',
      (
        tester,
      ) async {
        await _pumpDirectionalPile(tester, TextDirection.ltr);
        final ltr = _faceRects(tester);
        final ltrPile = tester.getRect(find.byType(OverlappingPeopleAvatars));
        expect(ltr.first.left, closeTo(ltrPile.left, 0.01));
        expect(ltr[0].left, lessThan(ltr[1].left));
        expect(ltr[1].left, lessThan(ltr[2].left));

        await _pumpDirectionalPile(tester, TextDirection.rtl);
        final rtl = _faceRects(tester);
        final rtlPile = tester.getRect(find.byType(OverlappingPeopleAvatars));
        expect(rtl.first.right, closeTo(rtlPile.right, 0.01));
        expect(rtl[0].left, greaterThan(rtl[1].left));
        expect(rtl[1].left, greaterThan(rtl[2].left));
      },
    );

    testWidgets('each online dot stays within its own face at bottom-end', (
      tester,
    ) async {
      for (final direction in const [TextDirection.ltr, TextDirection.rtl]) {
        for (final online in const [_author, _nina, _omar]) {
          await _pumpDirectionalPile(tester, direction, onlineIds: {online.id});
          final face = tester.getRect(_faceFor(online));
          final dot = tester.getRect(find.byType(TenturaPresenceDot));
          expect(
            _bottomEnd(face, direction).contains(dot.center),
            isTrue,
            reason:
                '${direction.name}: the dot belongs on ${online.displayName}',
          );
          // inflate allows exactly touching the edge (Rect.contains excludes
          // its right and bottom edges).
          expect(face.inflate(0.01).contains(dot.topLeft), isTrue);
          expect(face.inflate(0.01).contains(dot.bottomRight), isTrue);
        }
      }
    });

    testWidgets('the online middle profile owns its dot in RTL', (
      tester,
    ) async {
      await _pumpDirectionalPile(
        tester,
        TextDirection.rtl,
        onlineIds: {_nina.id},
      );
      final faces = _faceRects(tester);
      final dot = tester.getCenter(find.byType(TenturaPresenceDot));
      expect(
        [
          for (final face in faces)
            _bottomEnd(face, TextDirection.rtl).contains(dot),
        ],
        [false, true, false],
      );
    });

    testWidgets('the overflow count sits beyond the last RTL face', (
      tester,
    ) async {
      await _pumpDirectionalPile(
        tester,
        TextDirection.rtl,
        overflowCount: 2,
      );
      final last = _faceRects(tester).last;
      final overflow = tester.getRect(find.text('+2'));
      expect(overflow.center.dx, lessThan(last.left));
    });

    for (final direction in TextDirection.values) {
      testWidgets(
        '${direction.name}: an online starred face has separate markers',
        (
          tester,
        ) async {
          await _pumpDirectionalPile(
            tester,
            direction,
            onlineIds: {_nina.id},
            starredProfileId: _nina.id,
          );
          final face = tester.getRect(_faceFor(_nina));
          final star = tester.getRect(
            find.descendant(
              of: find.byType(OverlappingPeopleAvatars),
              matching: find.byType(ProfileAuthorStarBadge),
            ),
          );
          final dot = tester.getRect(find.byType(TenturaPresenceDot));
          expect(
            [star.overlaps(dot), star.center.dy >= face.center.dy],
            [false, false],
            reason: 'The author star belongs above the online dot.',
          );
          expect(
            direction == TextDirection.ltr ? star.right : star.left,
            closeTo(
              direction == TextDirection.ltr ? face.right + 2 : face.left - 2,
              0.01,
            ),
          );
          expect(
            _bottomEnd(face, direction).contains(dot.center),
            isTrue,
          );
        },
      );
    }
  });

  testWidgets('online team members carry the presence dot', (tester) async {
    await tester.pumpWidget(
      _pile(
        presence: _PresenceCubit(const {
          'u-nina': UserPresenceStatus.online,
          'u-omar': UserPresenceStatus.offline,
        }),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TenturaPresenceDot), findsOneWidget);
    // The dot sits on Nina's face, at its bottom-right.
    final nina = tester.getRect(
      find.byWidgetPredicate(
        (w) => w is TenturaAvatar && w.profile.id == 'u-nina',
      ),
    );
    final dot = tester.getCenter(find.byType(TenturaPresenceDot));
    expect(nina.contains(dot), isTrue);
    expect(dot.dx, greaterThan(nina.center.dx));
    expect(dot.dy, greaterThan(nina.center.dy));
  });

  testWidgets('the dot is painted above every face ring (#533)', (
    tester,
  ) async {
    await tester.pumpWidget(
      _pile(
        presence: _PresenceCubit(const {'u-nina': UserPresenceStatus.online}),
      ),
    );
    await tester.pumpAndSettle();

    final dot = find.byType(TenturaPresenceDot);
    expect(dot, findsOneWidget);
    // Not inside a face: its own ring and the next face would paint over it.
    expect(
      find.ancestor(of: dot, matching: find.byType(TenturaAvatarStackRing)),
      findsNothing,
    );
    expect(
      find.ancestor(of: dot, matching: find.byType(TenturaAvatar)),
      findsNothing,
    );

    // In the pile Stack, the dot comes after (is painted over) every face.
    final stack = tester.widget<Stack>(
      find.ancestor(of: dot, matching: find.byType(Stack)).first,
    );
    final stackChild = find.byWidgetPredicate(stack.children.contains);
    int layerIndex(Finder marker) => stack.children.indexOf(
      tester.widget(find.ancestor(of: marker, matching: stackChild).first),
    );

    final dotIndex = layerIndex(dot);
    final faceIndexes = [
      for (final face in find.byType(TenturaAvatarStackRing).evaluate())
        layerIndex(find.byWidget(face.widget)),
    ];
    expect(faceIndexes, isNotEmpty);
    expect(faceIndexes.every((i) => i >= 0 && i < dotIndex), isTrue);
  });

  testWidgets('nobody online: no dots', (tester) async {
    await tester.pumpWidget(_pile(presence: _PresenceCubit(const {})));
    await tester.pumpAndSettle();

    expect(find.byType(TenturaPresenceDot), findsNothing);
  });

  testWidgets('without presence data (no provider) it still renders', (
    tester,
  ) async {
    await tester.pumpWidget(_pile());
    await tester.pumpAndSettle();

    expect(find.byType(TenturaAvatar), findsNWidgets(3));
    expect(find.byType(TenturaPresenceDot), findsNothing);
  });

  testWidgets('other piles (My Work cards, threads) show no dots by default', (
    tester,
  ) async {
    // Only the request header watches the team's presence; elsewhere a dot
    // would appear for whoever another screen happens to watch.
    await tester.pumpWidget(
      _pile(
        presence: _PresenceCubit(const {'u-nina': UserPresenceStatus.online}),
        showPresence: false,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TenturaPresenceDot), findsNothing);
  });

  testWidgets('screen readers hear how many are online, not just a colour', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      _pile(
        presence: _PresenceCubit(const {
          'u-author': UserPresenceStatus.online,
          'u-nina': UserPresenceStatus.online,
          'u-omar': UserPresenceStatus.offline,
        }),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r', 2 online$')), findsOneWidget);

    await tester.pumpWidget(_pile(presence: _PresenceCubit(const {})));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('online')), findsNothing);
    semantics.dispose();
  });
}

Future<void> _pumpDirectionalPile(
  WidgetTester tester,
  TextDirection direction, {
  Set<String> onlineIds = const {},
  int overflowCount = 0,
  String? starredProfileId,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Directionality(
        textDirection: direction,
        child: Center(
          child: BlocProvider<PresenceCubit>.value(
            value: _PresenceCubit({
              for (final id in onlineIds) id: UserPresenceStatus.online,
            }),
            child: OverlappingPeopleAvatars(
              profiles: const [_author, _nina, _omar],
              overflowCount: overflowCount,
              showPresence: true,
              starredProfileId: starredProfileId,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _faceFor(Profile profile) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == profile.id,
);

List<Rect> _faceRects(WidgetTester tester) => [
  for (final profile in const [_author, _nina, _omar])
    tester.getRect(_faceFor(profile)),
];

Rect _bottomEnd(Rect face, TextDirection direction) => Rect.fromLTRB(
  direction == TextDirection.ltr ? face.center.dx : face.left,
  face.center.dy,
  direction == TextDirection.ltr ? face.right : face.center.dx,
  face.bottom,
);
