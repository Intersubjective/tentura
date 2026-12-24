import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/forward/domain/entity/forward_graph.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import 'fixtures/field_selection_home.dart';
import 'fixtures/forward_tree_field.dart';

void main() {
  group('Field forwarding tree: routing', () {
    testWidgets('a cold Field waits for success, opens once and returns to an '
        'unselected map even after reselect and remount', (tester) async {
      final gate = Completer<void>();
      final field = TreeFieldRepository()..gate = gate;
      final reads = TreeReads();
      final cubit = treeField(reads, field: field);
      final pending = cubit.load();
      await mountTreeField(tester, cubit);
      expect(field.reads, greaterThan(0));
      expect(cubit.state.status, isNot(isA<StateIsSuccess>()));
      requestTree(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(reads.ids, isEmpty);
      expect(closeTree, findsNothing);

      gate.complete();
      await pending;
      await tester.pumpAndSettle();
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(cubit.state.forwardTreeOverlay?.beaconId, treeRequest);
      expect(reads.ids, [treeRequest]);
      expect(closeTree, findsOneWidget);
      await cubit.load();
      await tester.pumpAndSettle();
      expect(cubit.state.status, isA<StateIsSuccess>());
      expect(reads.ids, [treeRequest]);
      expect(closeTree, findsOneWidget);
      await tester.tap(closeTree);
      await tester.pumpAndSettle();

      void expectClosed() {
        expect(reads.ids, [treeRequest]);
        expect(cubit.state.forwardTreeOverlay, isNull);
        expect(closeTree, findsNothing);
        expect(cubit.state.selectedRequestId, isNull);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await mountTreeField(tester, cubit);
      expectClosed();
      await cubit.load();
      await tester.pumpAndSettle();
      expectClosed();
      field.includeRequest = false;
      await cubit.load();
      await tester.pumpAndSettle();
      expect(cubit.requestById(treeRequest), isNull);
      expectClosed();
    });

    testWidgets('leaving during the first Field read discards the queued '
        'destination even if that request exists on return', (tester) async {
      final gate = Completer<void>();
      final field = TreeFieldRepository()..gate = gate;
      final reads = TreeReads();
      final cubit = treeField(reads, field: field);
      final pending = cubit.load();
      await mountTreeField(tester, cubit);
      requestTree(tester);
      await tester.pump();
      expect(reads.ids, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete();
      await pending;
      await mountTreeField(tester, cubit);
      expect(cubit.requestById(treeRequest), isNotNull);
      expect(reads.ids, isEmpty);
      expect(cubit.state.forwardTreeOverlay, isNull);
      expect(closeTree, findsNothing);
    });

    for (final removal in ['screen', 'request', 'request during fetch']) {
      testWidgets('$removal removal invalidates the tree across reload and '
          'remount', (tester) async {
        final field = TreeFieldRepository();
        final response = Completer<ForwardGraph>();
        final reads = TreeReads((_) => response.future);
        final cubit = treeField(reads, field: field);
        await cubit.load();
        await mountTreeField(tester, cubit);
        requestTree(tester);
        await tester.pump();
        await tester.pump();
        expect(reads.ids, [treeRequest]);
        expect(cubit.state.forwardTreeOverlay?.loading, isTrue);
        if (removal == 'request') {
          response.complete(singleDelivery(treeRequest));
          await tester.pumpAndSettle();
          expect(treeEdgeIds(cubit), isNotEmpty);
        }
        if (removal == 'screen') {
          await tester.pumpWidget(const SizedBox.shrink());
        } else {
          field.includeRequest = false;
          await cubit.load();
          await tester.pumpAndSettle();
          expect(cubit.requestById(treeRequest), isNull);
          expect(cubit.state.forwardTreeOverlay, isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
        if (!response.isCompleted) {
          response.complete(singleDelivery(treeRequest));
          await tester.pump();
        }
        await mountTreeField(tester, cubit);
        expect(cubit.state.forwardTreeOverlay, isNull);
        expect(closeTree, findsNothing);
        field.includeRequest = true;
        await cubit.load();
        await tester.pumpAndSettle();
        expect(cubit.requestById(treeRequest), isNotNull);
        expect(reads.ids, [treeRequest]);
        expect(cubit.state.forwardTreeOverlay, isNull);
        expect(treeEdgeIds(cubit), isEmpty);
        expect(closeTree, findsNothing);
      });
    }

    testWidgets('leaving the Field tab while the tree is loading prevents a '
        'late response from resurfacing on return', (tester) async {
      await usePhoneSurface(tester);
      registerEmptyPeopleTags();
      final response = Completer<ForwardGraph>();
      final reads = TreeReads((_) => response.future);
      final cubit = treeField(reads);
      await cubit.load();
      final home = await mountFieldHome(tester, cubit: cubit);
      requestTree(tester);
      await tester.pump();
      await tester.pump();
      expect(cubit.state.forwardTreeOverlay?.loading, isTrue);
      await switchFieldToWork(tester, home.tabs);
      response.complete(singleDelivery(treeRequest));
      await tester.pump();
      home.tabs.setActiveIndex(HomeTabSpec.forTab(HomeTab.constellation).index);
      await tester.pumpAndSettle();
      expect(find.byType(ConstellationScreen), findsOneWidget);
      expect(reads.ids, [treeRequest]);
      expect(cubit.state.forwardTreeOverlay, isNull);
      expect(treeEdgeIds(cubit), isEmpty);
      expect(closeTree, findsNothing);
    });

    testWidgets('opening from the list borrows the map until close', (
      tester,
    ) async {
      final reads = TreeReads();
      final cubit = treeField(reads);
      await cubit.load();
      await mountTreeField(tester, cubit);
      cubit.setViewMode(ConstellationViewMode.text);
      await tester.pumpAndSettle();
      expect(find.byType(ConstellationTextView), findsOneWidget);
      requestTree(tester);
      await tester.pumpAndSettle();
      expect(reads.ids, [treeRequest]);
      expect(cubit.state.viewMode, ConstellationViewMode.map);
      expect(closeTree, findsOneWidget);
      await tester.tap(closeTree);
      await tester.pumpAndSettle();
      expect(cubit.state.viewMode, ConstellationViewMode.text);
      expect(find.byType(ConstellationTextView), findsOneWidget);
      expect(cubit.state.selectedRequestId, isNull);
    });

    testWidgets('Back restores the person and camera on Field before a '
        'second Back returns to Work', (tester) async {
      await usePhoneSurface(tester);
      registerEmptyPeopleTags();
      final reads = TreeReads();
      final cubit = treeField(reads);
      await cubit.load();
      final work = HomeTabSpec.forTab(HomeTab.work).index;
      final home = await mountFieldHome(tester, cubit: cubit, homeIndex: work);
      final screen = find.byType(ConstellationScreen);
      final mounted = tester.element(screen);
      cubit.selectPerson('sm');
      final before = await frameCaller(tester, cubit);
      expect(before.state.selectedPersonId, 'sm');
      requestTree(tester);
      await tester.pumpAndSettle();
      expect(reads.ids, [treeRequest]);
      expect(closeTree, findsOneWidget);
      before.expectFitted(cubit);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(
        home.tabs.activeIndex,
        HomeTabSpec.forTab(HomeTab.constellation).index,
      );
      expect(tester.element(screen), same(mounted));
      before.expectRestored(cubit);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(home.tabs.activeIndex, work);
      expect(find.text('work-root'), findsOneWidget);
    });
  });
}
