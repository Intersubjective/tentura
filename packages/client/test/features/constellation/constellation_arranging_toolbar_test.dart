import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_arranging_toolbar.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_field_test_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/floating_field_test_harness.dart';

void main() {
  group(floatingFieldTestGroup, () {
    for (final brightness in Brightness.values) {
      for (final size in floatingFieldSurfaces) {
        testWidgets(
          'Arranging floats on a card and keeps its history, tidy, select and menu actions (${brightness.name}, ${size.width})',
          (tester) async {
            final server = LayoutHistoryServer();
            final harness = (await tester.runAsync(
              () => layoutHistoryHarness(server),
            ))!;
            final cubit = harness.cubit;
            final selection = constellationSelectionForFieldBodyTests()
              ..enterArranging();
            addTearDown(selection.close);
            await pumpFloatingFieldControl(
              tester,
              BlocProvider.value(
                value: selection,
                child: ConstellationArrangingToolbar(cubit: cubit),
              ),
              size: size,
              brightness: brightness,
            );
            final bar = find.byType(ConstellationArrangingToolbar);
            final surfaces = floatingSurfaces(floatingControlSurfaces(bar));
            final context = tester.element(bar);
            final card = context.tt.card;
            final menuLabel = L10n.of(context)!.constellationLayoutHistory;
            Future<void> tapAction(String name) async {
              await tester.tap(
                find.byKey(Key('constellation.arranging.$name')),
              );
              await tester.pumpAndSettle();
            }

            final original = server.anchors[arrangePersonOne];
            final moved = arrangePosition(9, 9);
            harness.placement.place(
              parent: arrangePersonOne,
              position: moved,
              companions: const [],
            );
            await tester.pumpAndSettle();
            expect(server.anchors[arrangePersonOne], moved);
            final beforeUndo = server.batches.length;
            await tapAction('undo');
            expect(server.anchors[arrangePersonOne], original);
            expect(server.batches, hasLength(beforeUndo + 1));
            await tapAction('redo');
            expect(server.anchors[arrangePersonOne], moved);
            expect(server.batches, hasLength(beforeUndo + 2));

            final snapshots = server.snapshots.length;
            await tapAction('tidy');
            expect(server.snapshots, hasLength(snapshots + 1));
            expect(selection.state.selecting, isFalse);
            await tapAction('select');
            expect(selection.state.selecting, isTrue);
            await tapAction('more');
            expect(find.text(menuLabel), findsOneWidget);
            expectFloatingCard(surfaces, card, brightness);
          },
        );
      }
    }
  });

  testWidgets('Arranging toolbar hint renders in RU at phone width', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final harness = await arrangeHarness();
    final selection = constellationSelectionForFieldBodyTests()..enterArranging();
    await pumpArrangeControls(
      tester,
      harness.cubit,
      arrangeV2Enabled: true,
      selection: selection,
      locale: const Locale('ru'),
    );

    final hint = find.byKey(const Key('constellation.arranging.hint'));
    expect(hint, findsOneWidget);
    expect(
      tester.widget<Text>(hint).data,
      L10nRu().constellationArrangingHintTouch,
    );
  });
}
