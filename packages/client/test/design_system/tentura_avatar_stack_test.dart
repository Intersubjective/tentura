import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/phone_surface.dart';

const _size = 24.0;
const _overlap = 6.0;
final _pile = find.byType(TenturaAvatarStack);

Future<void> _pumpAvatarStack(
  WidgetTester tester, {
  required List<Profile> profiles,
  int max = 3,
  Locale locale = const Locale('en'),
  TextDirection direction = TextDirection.ltr,
  int? overflowCount,
  String? semanticsLabel,
  Widget Function(BuildContext, Profile)? faceBuilder,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(
        body: Directionality(
          textDirection: direction,
          child: Center(
            child: TenturaAvatarStack(
              profiles: profiles,
              size: _size,
              overlap: _overlap,
              max: max,
              overflowCount: overflowCount,
              semanticsLabel: semanticsLabel,
              faceBuilder: faceBuilder,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<Profile> _profiles(int count) => [
  for (var i = 0; i < count; i++) Profile(id: 'p$i', displayName: 'Person $i'),
];

void main() {
  testWidgets('shows three avatars and counts the two hidden people', (
    tester,
  ) async {
    await _pumpAvatarStack(tester, profiles: _profiles(5));

    expect(find.byType(TenturaAvatar), findsNWidgets(3));
    expect(find.text('+2'), findsOneWidget);
  });

  testWidgets('renders one avatar per profile when below max', (tester) async {
    await _pumpAvatarStack(tester, profiles: _profiles(2));

    expect(find.byType(TenturaAvatar), findsNWidgets(2));
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('renders nothing when profiles is empty', (tester) async {
    await _pumpAvatarStack(tester, profiles: const []);

    expect(find.byType(TenturaAvatar), findsNothing);
    expect(find.textContaining('+'), findsNothing);
  });

  testWidgets('a supplied overflow count represents people outside the list', (
    tester,
  ) async {
    await _pumpAvatarStack(
      tester,
      profiles: _profiles(3),
      overflowCount: 0,
    );
    expect(find.byType(TenturaAvatar), findsNWidgets(3));
    expect(find.textContaining('+'), findsNothing);

    await _pumpAvatarStack(
      tester,
      profiles: _profiles(5),
      overflowCount: 0,
    );
    expect(find.byType(TenturaAvatar), findsNWidgets(3));
    expect(find.textContaining('+'), findsNothing);

    await _pumpAvatarStack(
      tester,
      profiles: _profiles(3),
      overflowCount: 7,
    );
    expect(find.byType(TenturaAvatar), findsNWidgets(3));
    expect(find.text('+0'), findsNothing);
    expect(find.text('+7'), findsOneWidget);
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      '${direction.name} faces start at the edge and overflow follows',
      (tester) async {
        await _pumpAvatarStack(
          tester,
          profiles: _profiles(5),
          direction: direction,
        );
        final pileRect = tester.getRect(_pile);
        final rtl = direction == TextDirection.rtl;
        double fromStart(double x) =>
            rtl ? pileRect.right - x : x - pileRect.left;
        final starts = [
          for (final profile in _profiles(3))
            fromStart(
              rtl
                  ? tester.getRect(_face(profile)).right
                  : tester.getRect(_face(profile)).left,
            ),
        ];
        final overflow = find.text('+2');
        expect(
          {'face starts': starts, 'overflow tiles': overflow.evaluate().length},
          {
            'face starts': [0.0, _size - _overlap, 2 * (_size - _overlap)],
            'overflow tiles': 1,
          },
        );
        expect(
          fromStart(tester.getCenter(overflow).dx),
          greaterThan(starts.last + _size / 2),
        );
      },
    );
  }

  for (final language in ['ru', 'en']) {
    testWidgets(
      'the $language pile reads as one localized count with overflow',
      (tester) async {
        await usePhoneSurface(tester);
        final locale = Locale(language);
        await _pumpAvatarStack(tester, profiles: _profiles(5), locale: locale);
        _expectSingleLabel(tester, lookupL10n(locale).facepileSemantics(3, 2));
      },
    );
  }

  testWidgets('a supplied accessibility label replaces the default', (
    tester,
  ) async {
    await _pumpAvatarStack(
      tester,
      profiles: _profiles(3),
      semanticsLabel: 'Custom',
    );
    _expectSingleLabel(tester, 'Custom');
  });

  testWidgets('custom faces replace the default avatars in their slots', (
    tester,
  ) async {
    await _pumpAvatarStack(
      tester,
      profiles: _profiles(3),
      faceBuilder: (context, profile) =>
          SizedBox(key: ValueKey('face-${profile.id}')),
    );
    final start = tester.getTopLeft(_pile).dx;
    for (var i = 0; i < 3; i++) {
      final custom = find.byKey(ValueKey('face-p$i'));
      expect(custom, findsOneWidget);
      expect(tester.getTopLeft(custom).dx - start, i * (_size - _overlap));
    }
    expect(find.byType(TenturaAvatar), findsNothing);
  });
}

Finder _face(Profile profile) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == profile.id,
);

void _expectSingleLabel(WidgetTester tester, String label) {
  final announcement = find.descendant(
    of: _pile,
    matching: find.bySemanticsLabel(label),
  );
  expect(announcement, findsOneWidget);
  final node = tester.getSemantics(announcement);
  expect(node.label, label);
  final children = <int>[];
  node.visitChildren((child) {
    children.add(child.id);
    return true;
  });
  expect(
    children,
    isEmpty,
    reason: 'Individual faces and overflow are excluded',
  );
}
