import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_unavailable_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';

void main() {
  for (final language in ['en', 'ru']) {
    testWidgets(
      'Unavailable Request shows localized copy, conditional author and recovery actions ($language)',
      (tester) async {
        await usePhoneSurface(tester);
        final locale = Locale(language);
        final l10n = lookupL10n(locale);
        var retries = 0;
        var backs = 0;

        Future<void> pump(String? author) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: TenturaResponsiveScope(
                child: Scaffold(
                  body: BeaconUnavailableBody(
                    load: BeaconViewUnavailable(authorName: author),
                    onRetry: () => retries++,
                    onGoBack: () => backs++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await pump('Ann');
        final author = find.text(l10n.beaconViewAuthorLine('Ann'));
        expect(author, findsOneWidget);
        expect(find.byType(TenturaMetaText), findsOneWidget);
        await pump(null);
        expect(author, findsNothing);
        expect(find.byType(TenturaMetaText), findsNothing);

        final title = find.text(l10n.beaconHudBeaconUnavailable);
        final body = find.text(l10n.beaconViewUnavailableBody);
        expect(title, findsOneWidget);
        expect(body, findsOneWidget);
        final empty = find.byType(TenturaEmptyState);
        expect(empty, findsOneWidget);
        Finder inside(Finder matching) =>
            find.descendant(of: empty, matching: matching);

        expect(inside(title), findsOneWidget);
        expect(inside(body), findsOneWidget);
        final retry = inside(find.byKey(TenturaEmptyState.actionKey));
        expect(
          find.descendant(of: retry, matching: find.text(l10n.myWorkRetry)),
          findsOneWidget,
        );
        final back = inside(
          find.widgetWithText(TenturaTextAction, l10n.beaconViewErrorGoBack),
        );
        expect(back, findsOneWidget);
        await tester.tap(retry);
        expect(retries, 1);
        expect(backs, 0);
        await tester.tap(back);
        expect(retries, 1);
        expect(backs, 1);

        final glyph = inside(find.byIcon(Icons.error_outline));
        expect(glyph, findsOneWidget);
        expect(
          tester.widget<Icon>(glyph).color,
          tester.element(glyph).tt.danger,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
