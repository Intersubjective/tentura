import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

import '../../support/avatar_stack_geometry.dart';

const _author = Profile(id: 'a', displayName: 'Alex Lin');
const _online = Profile(id: 'b', displayName: 'Beth Martin');
const _profiles = [
  _author,
  _online,
  Profile(id: 'c', displayName: 'Cam Noor'),
];

class _OnlinePresence extends Mock implements PresenceCubit {
  _OnlinePresence(this.hasOnlinePeople);

  final bool hasOnlinePeople;

  @override
  Map<String, UserPresenceStatus> get state =>
      hasOnlinePeople ? {_online.id: UserPresenceStatus.online} : {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

Future<void> _pumpPile(
  WidgetTester tester, {
  bool showMarkers = false,
  bool hasOnlinePeople = true,
  String? selfUserId,
  Locale locale = const Locale('en'),
  TextDirection direction = TextDirection.ltr,
}) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    locale: locale,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Directionality(
      textDirection: direction,
      child: Center(
        child: BlocProvider<PresenceCubit>.value(
          value: _OnlinePresence(hasOnlinePeople),
          child: OverlappingPeopleAvatars(
            profiles: _profiles,
            selfUserId: selfUserId,
            starredProfileId: showMarkers ? _author.id : null,
            showPresence: showMarkers,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  final pile = find.byType(OverlappingPeopleAvatars);

  testWidgets('the people stack fits three 24 px faces with 2 px card rings', (
    tester,
  ) async {
    await _pumpPile(tester);
    expectAvatarStackLayout(tester, pile, _profiles);
  });

  testWidgets('later people paint above earlier people where faces overlap', (
    tester,
  ) async {
    await _pumpPile(tester);
    expectLaterFacesPaintOnTop(tester, pile, _profiles);
  });

  testWidgets(
    'the full thickness of every ring stays inside the people stack',
    (
      tester,
    ) async {
      await _pumpPile(tester);
      expectAvatarRingsWithinStack(tester, pile, _profiles);
    },
  );

  testWidgets(
    'the middle self avatar has a halo and paints above its neighbors',
    (
      tester,
    ) async {
      await _pumpPile(tester, selfUserId: _online.id);
      expect(tester.widget<TenturaAvatar>(stackAvatar(_online)).isSelf, isTrue);
      final order = _MarkerPaintOrder(_facePaintLabels(tester));
      try {
        tester.renderObject(pile).paint(order, Offset.zero);
        expect(order.drawn, ['Alex Lin', 'Cam Noor', 'Beth Martin']);
      } finally {
        order.dispose();
      }
    },
  );

  testWidgets(
    'one accessibility label announces the online count only when positive',
    (tester) async {
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final base = l10n.facepileSemantics(3, 0);
      final labels = <String>[];
      for (final hasOnlinePeople in [true, false]) {
        await _pumpPile(
          tester,
          showMarkers: true,
          hasOnlinePeople: hasOnlinePeople,
          locale: locale,
        );
        final node = tester.getSemantics(pile);
        labels.add(node.label);
        final children = <int>[];
        node.visitChildren((child) {
          children.add(child.id);
          return true;
        });
        expect(children, isEmpty);
      }
      expect(labels, ['$base, ${l10n.facepileOnlineCount(1)}', base]);
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      '${direction.name} author and presence markers keep their corners above all faces',
      (tester) async {
        await _pumpPile(tester, showMarkers: true, direction: direction);
        final authorFace = tester.getRect(stackAvatar(_author));
        final onlineFace = tester.getRect(stackAvatar(_online));
        final star = find.byIcon(Icons.star_rounded);
        final dot = find.byType(TenturaPresenceDot);
        final starRect = tester.getRect(star);
        final dotRect = tester.getRect(dot);

        final endSign = direction == TextDirection.ltr ? 1 : -1;
        expect(starRect.center.dy, lessThan(authorFace.center.dy));
        expect(
          endSign * (starRect.center.dx - authorFace.center.dx),
          greaterThan(0),
        );
        expect(dotRect.bottom, closeTo(onlineFace.bottom, 0.01));
        expect(
          direction == TextDirection.ltr ? dotRect.right : dotRect.left,
          closeTo(
            direction == TextDirection.ltr ? onlineFace.right : onlineFace.left,
            0.01,
          ),
        );

        final paintOrder = _MarkerPaintOrder({
          ..._facePaintLabels(tester),
          tester.renderObject(
            find.descendant(of: star, matching: find.byType(RichText)),
          ): 'author star',
          tester.renderObject(dot): 'online dot',
        });
        try {
          tester.renderObject(pile).paint(paintOrder, Offset.zero);
          // Both marker draws must follow the faces, in either marker order.
          // Record actual paint calls so the markers can share a subtree with
          // their faces if that subtree still draws them over the whole stack.
          expect(paintOrder.drawn, hasLength(_profiles.length + 2));
          expect(
            paintOrder.drawn.skip(_profiles.length),
            unorderedEquals(['author star', 'online dot']),
          );
          expect(
            paintOrder.drawn.take(_profiles.length),
            orderedEquals(_profiles.map((profile) => profile.displayName)),
            reason: 'Adding markers must preserve the order of the faces.',
          );
        } finally {
          paintOrder.dispose();
        }
        expect(
          find.descendant(of: pile, matching: find.byType(TenturaAvatarStack)),
          findsOneWidget,
        );
      },
    );
  }
}

Map<RenderObject, String> _facePaintLabels(WidgetTester tester) => {
  for (final profile in _profiles)
    tester.renderObject(
      find.descendant(of: stackAvatar(profile), matching: find.byType(Text)),
    ): profile.displayName,
};

class _MarkerPaintOrder extends TestRecordingPaintingContext {
  _MarkerPaintOrder(Map<RenderObject, String> labels)
    : this._(labels, TestRecordingCanvas());

  _MarkerPaintOrder._(this.labels, this.recordingCanvas)
    : super(recordingCanvas);

  final Map<RenderObject, String> labels;
  final TestRecordingCanvas recordingCanvas;
  final drawn = <String>[];

  @override
  void paintChild(RenderObject child, Offset offset) {
    final label = labels[child];
    final callsBefore = recordingCanvas.invocations.length;
    super.paintChild(child, offset);
    if (label != null && recordingCanvas.invocations.length > callsBefore) {
      drawn.add(label);
    }
  }
}
