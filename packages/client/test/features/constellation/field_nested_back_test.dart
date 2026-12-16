import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/ui/navigation/home_tab.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../support/phone_surface.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/constellation_layout_history_harness.dart';
import 'fixtures/field_back_harness.dart';
import 'fixtures/field_selection_home.dart';
import 'fixtures/field_viewer_session.dart';

final _fieldIndex = HomeTabSpec.forTab(HomeTab.constellation).index;
final _workIndex = HomeTabSpec.forTab(HomeTab.work).index;
final _body = find.byType(ConstellationBody);
final _bar = find.byType(ConstellationRearrangePreviewBar);
final _sheet = find.byType(ConstellationLayoutHistorySheet);

void _openHistory(WidgetTester tester, ConstellationCubit field) {
  unawaited(
    showConstellationLayoutHistorySheet(tester.element(_body), cubit: field),
  );
}

void main() {
  group('Nested Field Back', () {
    for (final system in [false, true]) {
      group(system ? 'System Back' : 'Browser Back', () {
        testWidgets(
          'restores preview positions, exits Arrange, then delegates',
          (tester) async {
            await usePhoneSurface(tester);
            final h = await arrangeHarness();
            final (:tabs, :selection) = await mountFieldHome(
              tester,
              cubit: h.cubit,
              homeIndex: _workIndex,
            );
            final browser = system ? null : FieldBrowser(tester, selection);
            selection.enterArranging();
            await tester.pumpAndSettle();
            await expectPreviewBackSteps(
              tester,
              h,
              tabs,
              selection,
              browser: browser,
            );
          },
        );

        testWidgets(
          'closes layout history, exits Arrange, then returns to Work',
          (tester) async {
            final server = LayoutHistoryServer();
            final h = (await tester.runAsync(
              () => layoutHistoryHarness(server),
            ))!;
            final (:tabs, :selection) = await mountFieldHome(
              tester,
              cubit: h.cubit,
              homeIndex: _workIndex,
            );
            final browser = system ? null : FieldBrowser(tester, selection);
            selection.enterArranging();
            await tester.pumpAndSettle();
            final preview = h.cubit.state.rearrangePreview;
            _openHistory(tester, h.cubit);
            await tester.pumpAndSettle();
            expect(_sheet, findsOneWidget);
            if (browser != null) expect(browser.calls, ['push']);
            Future<void> back({required bool modal}) async {
              if (browser != null) {
                if (modal) {
                  await browser.backToModal(_sheet);
                } else {
                  await browser.back();
                }
              } else {
                expect(await tester.binding.handlePopRoute(), isTrue);
                await tester.pumpAndSettle();
              }
              expect(tabs.activeIndex, _fieldIndex);
              expect(server.batches, isEmpty);
              expect(server.events, isEmpty);
            }

            await back(modal: true);
            expect(_sheet, findsNothing);
            expect(fieldCanPop(tester), isFalse);
            expect(selection.state.arranging, isTrue);
            expect(h.cubit.state.rearrangePreview, preview);
            if (browser != null) {
              expect(browser.sync.sentinelPushed, isTrue);
              expect(browser.calls, ['push', 'push']);
            }
            await back(modal: false);
            expect(selection.state, ConstellationMultiSelection.empty);
            expect(h.cubit.state.rearrangePreview, preview);
            if (browser != null) {
              expect(browser.sync.sentinelPushed, isFalse);
              expect(browser.calls, ['push', 'push']);
            }
            await expectBackDelegatesToWork(
              tester,
              tabs,
              h.cubit,
              selection,
              browser: browser,
              expectedCallbacks: 1,
            );
            expect(server.batches, isEmpty);
            expect(server.events, isEmpty);
          },
        );
      });
    }

    for (final (first, second) in [
      ('sector', 'preview'),
      ('sector', 'history'),
      ('preview', 'history'),
    ]) {
      testWidgets('$second and $first share one Back step above Arrange', (
        tester,
      ) async {
        final server = LayoutHistoryServer();
        final h = (await tester.runAsync(() => layoutHistoryHarness(server)))!;
        final home = await mountFieldHome(tester, cubit: h.cubit);
        final selection = home.selection;
        final browser = FieldBrowser(tester, selection);
        selection.enterArranging();
        await tester.pumpAndSettle();
        bool active(String layer) => switch (layer) {
          'sector' => selection.state.sector != null,
          'preview' => h.cubit.state.rearrangePreview != null,
          _ => _sheet.evaluate().isNotEmpty,
        };
        Future<void> open(String layer) async {
          switch (layer) {
            case 'sector':
              selection
                ..setSelecting(true)
                ..addAll([arrangePersonOne, arrangePersonTwo])
                ..beginSector(
                  const ConstellationSectorDraft(
                    centre: (x: 100, y: 200),
                    radius: 300,
                    direction: 1,
                  ),
                );
            case 'preview':
              h.cubit.previewRearrangeAll();
            case 'history':
              _openHistory(tester, h.cubit);
          }
          await tester.pumpAndSettle();
        }

        await open(first);
        expect(active(first), isTrue);
        await open(second);
        expect(['sector', 'history', 'preview'].where(active), hasLength(1));
        expect(browser.calls, ['push']);
        if (active('history')) {
          await browser.backToModal(_sheet);
        } else {
          await browser.back();
        }
        expect(selection.state.sector, isNull);
        expect(h.cubit.state.rearrangePreview, isNull);
        expect(_sheet, findsNothing);
        expect(selection.state.arranging, isTrue);
        expect(browser.sync.sentinelPushed, isTrue);
        expect(browser.calls, ['push', 'push']);
        expect(server.batches, isEmpty);
        expect(server.events, isEmpty);
      });
    }

    for (final historyFirst in [false, true]) {
      testWidgets(
        historyFirst
            ? 'through history, preview and Arrange sends no placement mutation'
            : 'restores the wire-loaded layout and re-arms Arrange without writing',
        (tester) async {
          final session = FieldViewerSession(tester);
          final person = ConstellationAnchorTarget.person('a-0');
          session.alice.anchors[person] = arrangePosition(-2, 0);
          await session.run(() async {
            final field = session.field;
            expect(
              session.count('a', 'ConstellationFieldFetch'),
              greaterThan(0),
            );
            expect(field.isAnchored(person), isTrue);
            final selection = session.context
                .read<ConstellationSelectionCubit>();
            final browser = FieldBrowser(tester, selection);
            selection.enterArranging();
            await session.pump(advanceClock: true);
            expect(browser.calls, ['push']);
            if (historyFirst) {
              _openHistory(tester, field);
              await session.pump(advanceClock: true);
              expect(_sheet, findsOneWidget);
              expect(
                session.count('a', 'ConstellationLayoutSnapshots'),
                greaterThan(0),
              );
              await browser.backToModal(_sheet);
              expect(_sheet, findsNothing);
              expect(selection.state.arranging, isTrue);
              expect(browser.sync.sentinelPushed, isTrue);
              expect(browser.calls, ['push', 'push']);
            }
            // The wire response precedes GraphView’s first layout. Do not
            // record the shared placeholder origin as the loaded layout.
            for (
              var i = 0;
              i < 10 && fieldPositions(field).values.toSet().length == 1;
              i++
            ) {
              await session.pump(advanceClock: true);
            }
            await tester.pumpAndSettle();
            final before = fieldPositions(field);
            expect(before.values.toSet().length, greaterThan(1));
            expect(before.length, greaterThan(1));
            field.previewRearrangeAll();
            // Unlike the small harness this route runs the frame-sliced preview.
            for (var i = 0; i < 10 && _bar.evaluate().isEmpty; i++) {
              await session.pump(advanceClock: true);
            }
            expect(_bar, findsOneWidget);
            expect(field.state.rearrangePreview, isNotNull);
            expect(fieldPositions(field), isNot(equals(before)));
            expect(browser.calls, ['push', if (historyFirst) 'push']);
            await browser.back();
            expect(field.state.rearrangePreview, isNull);
            expect(_bar, findsNothing);
            expect(fieldPositions(field), before);
            expect(browser.sync.sentinelPushed, isTrue);
            expect(browser.calls, ['push', if (historyFirst) 'push', 'push']);
            expect(selection.state.arranging, isTrue);
            await browser.back();
            expect(selection.state, ConstellationMultiSelection.empty);
            expect(browser.sync.onPopState(), isFalse);
            await session.pump(advanceClock: true);
            expect(browser.sync.backInvocationCount, 0);
            expect(browser.calls, ['push', if (historyFirst) 'push', 'push']);
            expect(field.isAnchored(person), isTrue);
            expect(
              session.requests
                  .map((r) => r.operation)
                  .where(
                    (op) =>
                        op.startsWith('ConstellationAnchors') ||
                        op.startsWith('ConstellationPlacement') ||
                        (op.startsWith('ConstellationLayout') &&
                            op != 'ConstellationLayoutSnapshots'),
                  ),
              isEmpty,
            );
          }, compact: true);
        },
      );
    }
  });
}
