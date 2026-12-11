import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:get_it/get_it.dart';

import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import '../../support/beacon_create_case_factory.dart';
import '../../support/phone_surface.dart';
import '../../support/search_field_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'issue_741_search_keeps_typing_test.dart'
    show capabilitySearchField, openEditLabelsSearch, openRequirementsSearch;

const _cases = [
  (Locale('en'), 'Clear search', 'Clear text'),
  (Locale('ru'), 'Очистить поиск', 'Удалить текст'),
];

void main() {
  for (final (locale, clear, stock) in _cases) {
    testWidgets('${locale.languageCode}: Requirements Clear has a localized '
        'tooltip and announcement and resets the search', (tester) async {
      final semantics = tester.ensureSemantics();
      GetIt.I.pushNewScope();
      addTearDown(GetIt.I.popScope);
      GetIt.I.registerSingleton<Env>(const Env(googleMapsApiKey: 'test-key'));
      final cubit = BeaconCreateCubit(
        beaconCreateCase: buildBeaconCreateCase(),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await openRequirementsSearch(tester, locale, kPhoneSurface, cubit);
      final l10n = lookupL10n(locale);
      final field = capabilitySearchField(l10n);
      final journey = SearchClearJourney(tester, field, label: clear);
      final transport = find.byKey(
        TestIds.key(TestIds.capabilityChip(CapabilityTag.transport.slug)),
      );
      expect(transport, findsOneWidget);
      await tester.enterText(field, CapabilityTag.calls.labelOf(l10n));
      await tester.pumpAndSettle();
      expect(transport, findsNothing);
      expect(find.byTooltip(clear), findsOneWidget);
      expect(find.byTooltip(stock), findsNothing);
      expect(
        find.semantics.byPredicate(
          (node) => node.tooltip == clear || node.label == clear,
        ),
        findsOne,
      );
      expect(
        find.semantics.byPredicate(
          (node) => node.tooltip == stock || node.label == stock,
        ),
        findsNothing,
      );
      await journey.tap();
      await tester.pumpAndSettle();
      expect(transport, findsOneWidget);
      expect(find.byTooltip(clear), findsOneWidget);
      journey.expectReset();
      semantics.dispose();
    });

    testWidgets('${locale.languageCode}: Edit labels Clear stays mounted and '
        'uses the localized tooltip', (tester) async {
      await openEditLabelsSearch(tester, locale, kPhoneSurface);
      final field = capabilitySearchField(lookupL10n(locale));
      final journey = SearchClearJourney(tester, field, label: clear);
      await tester.enterText(field, 'ab');
      await tester.pumpAndSettle();
      expect(find.byTooltip(clear), findsOneWidget);
      expect(find.byTooltip(stock), findsNothing);
      await journey.tap();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      journey.expectReset();
    });
  }
}
