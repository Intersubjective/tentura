import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/post_root_presentation_matcher.dart';

Iterable<Color> _outlines(WidgetTester tester, Finder root) sync* {
  final surfaces = find.descendant(
    of: root,
    matching: find.byWidgetPredicate((w) => w is Material || w is DecoratedBox),
  );
  for (final widget in tester.widgetList(surfaces)) {
    final side = switch (widget) {
      Material(shape: OutlinedBorder(:final side)) => side,
      DecoratedBox(decoration: BoxDecoration(:final border)) => border?.top,
      DecoratedBox(
        decoration: ShapeDecoration(shape: OutlinedBorder(:final side)),
      ) =>
        side,
      _ => null,
    };
    if (side != null && side.style != BorderStyle.none) yield side.color;
  }
}

void main() {
  testWidgets(
    'a highlighted Post page has a brand outline, not an attention outline',
    (
      tester,
    ) async {
      final page = PostRootPinCard(
        pin: const RoomPostRootPin(messageId: 'Mroot', excerpt: 'Bike ride?'),
        collapsed: false,
        onTap: null,
        now: DateTime.utc(2026, 10, 2),
        highlighted: true,
        presentation: PostRootPresentation.page,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: TenturaResponsiveScope(child: Scaffold(body: page)),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byType(PostRootPinCard);
      expect(card, findsOneWidget);
      final context = tester.element(card);
      final outlines = _outlines(tester, card).toList();
      // The theme exposes brand as the Material primary role.
      expect(outlines, contains(Theme.of(context).colorScheme.primary));
      expect(outlines, isNot(contains(context.tt.attentionContainer)));
      expect(tester.widget(card), hasPostRootPresentation('page'));
    },
  );
}
