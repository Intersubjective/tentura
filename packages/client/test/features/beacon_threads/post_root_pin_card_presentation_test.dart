import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/post_root_presentation_matcher.dart';

void main() {
  testWidgets('the tappable draft preview keeps the framed root card', (
    tester,
  ) async {
    const excerpt = 'Bike ride?';
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: PostRootDraftPreviewCard(
              excerpt: excerpt,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.descendant(
      of: find.byType(PostRootDraftPreviewCard),
      matching: find.byType(PostRootPinCard),
    );
    expect(card, findsOneWidget);
    final text = find.descendant(of: card, matching: find.text(excerpt));
    expect(text, findsOneWidget);
    await tester.tap(text);
    expect(taps, 1);
    expect(
      find.descendant(
        of: card,
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Material) return false;
          final shape = widget.shape;
          return shape is OutlinedBorder &&
              shape.side.style != BorderStyle.none;
        }),
      ),
      findsOneWidget,
    );
    expect(tester.widget(card), hasPostRootPresentation('card'));
  });
}
