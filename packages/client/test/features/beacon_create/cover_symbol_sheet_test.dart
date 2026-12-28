import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';

import '../../support/cover_choices.dart';
import '../../support/request_cover_harness.dart';
import 'copy_existing_action_test_support.dart' show settleEditor;

void main() {
  group('the cover palette is independent of old categories', () {
    const id = 'Bdraft000001';
    for (final (source, legacy) in [
      ('a blank Request', false),
      ('a draft with several old categories', true),
    ]) {
      testWidgets('$source offers all icons and colors, not a category list', (
        tester,
      ) async {
        final server = CoverServer([
          if (legacy)
            coverRow(
              id: id,
              status: BeaconStatus.draft,
              legacy: true,
              symbolCover: true,
            ),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(
            tester,
            router,
            legacy ? BeaconCreateRoute(draftId: id) : BeaconCreateRoute(),
          );
          await openCoverChoices(tester);
          expect(
            find.byKey(const Key('BeaconCover.ManageCapabilities')),
            findsNothing,
          );
          expect(find.text('Manage capabilities'), findsNothing);
          expect(find.textContaining('no capabilities yet'), findsNothing);
          for (final slug in ['software', 'transport']) {
            expect(find.byKey(Key('BeaconCover.Symbol.$slug')), findsNothing);
          }
          expect(chosenCover(tester), isEmpty);
          expect(coverLook(tester), isNeutralCover(tester));
          await chooseCover(tester, 'Sparkle');
          await chooseCover(tester, 'Orange');
          expect(chosenCover(tester), {'Sparkle', 'Orange'});
        });
      });
    }

    for (final (icon, color, initial, choice) in [
      ('sun', null, 'Sun', 'Purple'),
      (null, 'yellow', 'Yellow', 'Heart'),
    ]) {
      testWidgets(
        'a saved $initial is the only selection until $choice is added',
        (tester) async {
          final server = CoverServer([
            coverRow(
              id: id,
              status: BeaconStatus.draft,
              legacy: true,
              icon: icon,
              color: color,
            ),
          ]);
          await withCoverEditor(tester, server, (router) async {
            await openEditor(tester, router, BeaconCreateRoute(draftId: id));
            await openCoverChoices(tester);
            expect(chosenCover(tester), {initial});
            await chooseCover(tester, choice);
            expect(chosenCover(tester), {initial, choice});
            await finishCover(tester);
            await openCoverChoices(tester);
            expect(chosenCover(tester), {initial, choice});
          });
        },
      );
    }
  });

  group('the icon and color sheet, opened from its editor', () {
    for (final (name, route) in <(String, PageRouteInfo)>[
      ('a Request', BeaconCreateRoute()),
      ('a Post', PostCreateRoute()),
    ]) {
      testWidgets(
        'offers $name the same ten named choices, one icon and one color at a '
        'time, until Done',
        (tester) async {
          await withCoverEditor(tester, CoverServer(), (router) async {
            await openEditor(tester, router, route);
            await openCoverChoices(tester);
            expect(chosenCover(tester), isEmpty);
            for (final (choice, chosen) in [
              ('Heart', {'Heart'}),
              ('Green', {'Heart', 'Green'}),
              ('Purple', {'Heart', 'Purple'}),
              ('Gear', {'Gear', 'Purple'}),
            ]) {
              await chooseCover(tester, choice);
              expect(chosenCover(tester), chosen);
            }
            await finishCover(tester);
            await openCoverChoices(tester);
            expect(chosenCover(tester), {'Gear', 'Purple'});
          });
        },
      );
    }

    testWidgets('lets a screen reader choose, and Reset clears both', (
      tester,
    ) async {
      await withCoverEditor(tester, CoverServer(), (router) async {
        await openEditor(tester, router, BeaconCreateRoute());
        await openCoverChoices(tester);
        for (final choice in ['Sun', 'Yellow']) {
          tester.semantics.tap(find.semantics.byLabel(choice));
          await settleEditor(tester);
        }
        expect(chosenCover(tester), {'Sun', 'Yellow'});
        await tester.ensureVisible(coverReset());
        await tester.tap(coverReset());
        await settleEditor(tester);
        await openCoverChoices(tester);
        expect(chosenCover(tester), isEmpty);
      });
    });
  });
}
