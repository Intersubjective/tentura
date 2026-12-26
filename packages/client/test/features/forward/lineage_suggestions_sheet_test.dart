import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/domain/entity/lineage_suggestion_group.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/ui/bloc/lineage_suggestions_preview_cubit.dart';
import 'package:tentura/features/forward/ui/widget/lineage_forward_section.dart';
import 'package:tentura/features/forward/ui/widget/lineage_suggestions_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/tentura_info_hint_button.dart';

import '../../support/phone_surface.dart';
import '../../support/test_forward_case.dart';

class _EmptyLineageRepository extends Fake implements ForwardRepository {
  @override
  Future<LineageForwardSuggestions> fetchLineageForwardSuggestions({
    required String beaconId,
  }) async => LineageForwardSuggestions(
    sourceBeaconId: beaconId,
    rootBeaconId: beaconId,
    suggestedNote: '',
    suggestions: const [],
  );
}

void main() {
  testWidgets('Lineage help opens and dismisses from the shared info button', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    final l10n = lookupL10n(locale);
    var cleared = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => buildLineageForwardSection(
              context,
              count: 2,
              onClear: () => cleared++,
            ),
          ),
        ),
      ),
    );
    final help =
        '${l10n.beaconLineageForwardSectionTitle}. '
        '${l10n.beaconLineageForwardSectionHelp} '
        '${l10n.beaconLineageAutoSelectHint}';
    final hint = find.byType(TenturaInfoHintButton);
    expect(hint, findsOneWidget);
    expect(
      tester.widget<TenturaInfoHintButton>(hint).fullText,
      help,
    );
    final helpText = find.text(help);
    expect(helpText, findsNothing);
    await tester.tap(
      find.descendant(of: hint, matching: find.byType(IconButton)),
    );
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(helpText, findsOneWidget);
    expect(find.descendant(of: dialog, matching: helpText), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.buttonDismiss));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(helpText, findsNothing);
    expect(cleared, 0);
  });

  testWidgets(
    'Lineage suggestions explain an empty result in the shared empty state',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final l10n = lookupL10n(locale);
      final cubit = LineageSuggestionsPreviewCubit(
        buildTestForwardCase(_EmptyLineageRepository()),
      );
      GetIt.I.registerSingleton(cubit);
      addTearDown(() async {
        await GetIt.I.unregister<LineageSuggestionsPreviewCubit>();
        await cubit.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          theme: TenturaTheme.light(),
          home: TenturaResponsiveScope(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showLineageSuggestionsPreviewSheet(
                    context,
                    beaconId: 'B000000000001',
                  ),
                  child: Text(l10n.beaconLineagePreviewTitle),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(
        find.widgetWithText(TextButton, l10n.beaconLineagePreviewTitle),
      );
      await tester.pumpAndSettle();

      final explanation = find.text(l10n.beaconLineagePreviewEmpty);
      expect(explanation, findsOneWidget);
      expect(find.text(l10n.beaconLineagePreviewError), findsNothing);
      expect(tester.takeException(), isNull);
      final empty = find.byType(TenturaEmptyState);
      expect(empty, findsOneWidget);
      expect(find.descendant(of: empty, matching: explanation), findsOneWidget);
    },
  );
}
