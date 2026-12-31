import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

const _inspectionTab = 'inspect-added-person';
const _placementProbe = 'tenturaInspectPersonPlacement';

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_inspectionTab)) {
    await app.main();
    WidgetsBinding.instance.ensureSemantics();
    web.window.setProperty(
      _placementProbe.toJS,
      ((JSString id) => _inspectPlacement(id.toDart).toJS).toJS,
    );
    return;
  }

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a person added from People stays listed and drawn after a browser reload',
    (
      tester,
    ) async {
      final email = '${uniqueRunId('people-reload')}@test.tentura.local';
      await launchRussianPhone(tester, email);
      await goToPath(tester, '/home/profile/people');

      final icon = find.byKey(TestIds.key(TestIds.friendsAddPerson));
      await pumpUntilVisible(tester, icon, label: 'the People add-person icon');
      await tapAndSettle(tester, icon);

      final l10n = lookupL10n(const Locale('ru'));
      expect(
        find.text(l10n.personCreateTitle),
        findsOneWidget,
        reason: 'People opens the named person form',
      );
      const name = 'Анна Соседка';
      final nameField = find.widgetWithText(TextField, l10n.personCreateName);
      await tester.ensureVisible(nameField);
      await tester.enterText(nameField, name);
      await tapAndSettle(
        tester,
        find.widgetWithText(FilledButton, l10n.personCreateAddToMap),
      );
      await pumpUntilVisible(
        tester,
        find.text(l10n.personCreateNotNow),
        label: 'the saved person step',
      );
      await tapAndSettle(tester, find.text(l10n.personCreateNotNow));

      final section = find.byType(PeopleWithoutAccounts);
      await pumpUntilVisible(
        tester,
        find.descendant(of: section, matching: find.text(name)),
        label: 'the new person under Ещё не в Тентуре',
      );
      expect(
        find.descendant(of: section, matching: find.text('Ещё не в Тентуре')),
        findsOneWidget,
      );
      await openConstellation(tester);
      final field = readConstellationCubit(tester);
      final id = field.state.field!.phantoms
          .singleWhere((person) => person.displayName == name)
          .id;
      await pumpUntilVisible(
        tester,
        phantomMarker(id),
        label: 'the new person drawn on the Field after saving',
      );
      expect(_placement(field, id), 'automatic');

      final location = Uri.parse(web.window.location.href).replace(
        queryParameters: {_inspectionTab: '1'},
        fragment: '/home/profile/people',
      );
      final tab = web.window.open(location.toString(), '_blank');
      expect(
        tab,
        isNotNull,
        reason: 'Keep the driver alive in the original tab',
      );
      final inspection = tab!;
      // Chrome suspends Flutter's frame callbacks in the driver's hidden tab.
      // Poll the visible inspection document without pumping the driver.
      Future<void> waitForInspection(
        bool Function() condition, {
        required String label,
      }) async {
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (DateTime.now().isBefore(deadline)) {
          if (condition()) return;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        fail('Timed out waiting for $label');
      }

      try {
        bool showsPeopleEntry() {
          final path = Uri.parse(
            Uri.parse(inspection.location.href).fragment,
          ).path;
          if (path != '/home/profile/people') return false;
          // Flutter renders the section header as native heading text and
          // the person as a labelled button in that section.
          final person = inspection.document.querySelector(
            'flt-semantics[role="button"][aria-label*="$name"]',
          );
          final heading = person?.parentElement?.querySelector('h2');
          return heading?.textContent?.contains('Ещё не в Тентуре') ?? false;
        }

        await waitForInspection(
          showsPeopleEntry,
          label: 'the saved person on People before reload',
        );

        const reloadMarker = 'data-people-before-reload';
        inspection.document.documentElement!.setAttribute(reloadMarker, '');
        inspection.location.reload();
        await waitForInspection(
          () =>
              inspection.document.documentElement?.hasAttribute(reloadMarker) ==
                  false &&
              showsPeopleEntry(),
          label: 'the saved person on People in a fresh document',
        );

        inspection.location.hash = kPathConstellation;
        // A fresh Field opens its overview. Select Map here as
        // openConstellation does in the driver document.
        const mapSelector =
            '[flt-semantics-identifier="${TestIds.constellationAppBarViewModeMap}"]';
        await waitForInspection(
          () => inspection.document.querySelector(mapSelector) != null,
          label: 'the Field map switch',
        );
        inspection.document
            .querySelector(mapSelector)
            ?.callMethod<JSAny?>(
              'click'.toJS,
            );

        String? inspectedPlacement() {
          final hook = inspection.getProperty<JSFunction?>(
            _placementProbe.toJS,
          );
          return (hook?.callAsFunction(null, id.toJS) as JSString?)?.toDart;
        }

        await waitForInspection(
          () =>
              inspection.document.querySelector(
                    '[flt-semantics-identifier="constellation.mapNode:fh:$id"]',
                  ) !=
                  null &&
              const {'pinned', 'automatic'}.contains(inspectedPlacement()),
          label:
              'a resolved and drawn marker for the saved person after reload',
        );
        expect(
          inspectedPlacement(),
          'automatic',
          reason:
              'The reloaded Field laid out a finite marker without a stored pin',
        );
      } finally {
        inspection.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

String _inspectPlacement(String id) {
  ConstellationCubit? cubit;
  void visit(Element element) {
    if (cubit != null) return;
    if (element.widget is ConstellationBody) {
      cubit = BlocProvider.of<ConstellationCubit>(element);
    } else {
      element.visitChildElements(visit);
    }
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  final field = cubit;
  return field == null ? 'waiting for Field' : _placement(field, id);
}

String _placement(ConstellationCubit cubit, String id) {
  final field = cubit.state.field;
  if (field == null || !field.phantoms.any((person) => person.id == id)) {
    return 'waiting for person';
  }
  final position = cubit.graphController.getPositionOrNullForId('fh:$id');
  if (position == null || !position.isFinite) return 'waiting for layout';
  final hasStoredPin = field.resolvedAnchorProjection.anchors.any(
    (anchor) => anchor.target.id == id,
  );
  return hasStoredPin ? 'pinned' : 'automatic';
}
