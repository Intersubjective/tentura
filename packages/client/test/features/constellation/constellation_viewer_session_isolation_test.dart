@TestOn('vm')
library;

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_presence_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_app_bar.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/constellation/ui/widget/field_collapsing_app_bar.dart';
import 'package:tentura/features/graph/ui/bloc/graph_person_context_cubit.dart';
import 'package:tentura/features/graph/ui/widget/graph_person_context_panel.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:vm_service/vm_service.dart' show Instance, InstanceRef;
import 'package:vm_service/vm_service_io.dart';

import '../../support/person_sheet_test_harness.dart';
import 'fixtures/constellation_arrange_harness.dart';
import 'fixtures/field_viewer_session.dart';

// The panel stores its viewer privately and has no identity getter. Read the
// actual mounted instance in the VM, without substituting a test cubit or
// inferring its identity from the profile selection guard.
Future<void> _expectPanelViewer(
  WidgetTester tester,
  GraphPersonContextCubit panel,
  String expected,
) async {
  final viewerId = await tester.runAsync(() async {
    final info = await developer.Service.controlWebServer(
      enable: true,
      silenceOutput: true,
    );
    // The normal bundled Flutter runner disables the VM service. The focused
    // --enable-vmservice run checks identity in addition to the guard below.
    final uri = info.serverUri;
    if (uri == null) return null;
    final vm = await vmServiceConnectUri(
      uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(),
    );
    try {
      final instance =
          await vm.getObject(
                developer.Service.getIsolateId(Isolate.current)!,
                developer.Service.getObjectId(panel)!,
              )
              as Instance;
      final viewer = instance.fields!.singleWhere(
        (field) => field.name == '_viewerId' || field.name == 'viewerId',
      );
      return (viewer.value as InstanceRef).valueAsString!;
    } finally {
      await vm.dispose();
    }
  });
  // In ordinary bundled runs without a VM service, identify the single
  // self ID, starting each probe with a distinct *selected* peer. An empty,
  // closed, or inert cubit cannot satisfy this check.
  String selectedSelf() {
    final self = <String>[];
    for (final id in ['a', 'b']) {
      panel.selectProfile(const Profile(id: 'control-peer'), intentional: true);
      expect(panel.state.selectedProfile?.id, 'control-peer');
      panel.selectProfile(Profile(id: id), intentional: true);
      if (panel.state.selectedProfile == null) {
        self.add(id);
      } else {
        expect(panel.state.selectedProfile?.id, id);
      }
      panel.clearSelection();
    }
    expect(self, hasLength(1));
    return self.single;
  }

  expect(viewerId ?? selectedSelf(), expected);
}

void main() {
  group('Field placements across viewer switches', () {
    final x = ConstellationAnchorTarget.person('a-0');
    final y = ConstellationAnchorTarget.person('a-1');
    final p1 = arrangePosition(1, 2);
    final p2 = arrangePosition(3, 4);
    final p3 = arrangePosition(5, 6);

    Future<void> switchWithQueuedWrite(
      FieldViewerSession h, {
      bool unpin = false,
      ConstellationAnchorTarget? moveOnReturn,
    }) async {
      void drag(
        ConstellationAnchorTarget target,
        ConstellationAnchorPosition at,
      ) => h.placement.place(
        parent: target,
        position: at,
        companions: const [],
        saveManualHistory: false,
      );

      final gate = h.alice.applyGate = Completer<void>();
      try {
        drag(x, p1);
        await h.pump();
        expect(h.alice.anchors[x], p1);
        if (unpin) {
          h.placement.unpin(x);
        } else {
          drag(x, p2);
        }
        await h.pump();
        expect(h.alice.batches, hasLength(1));
        final pending = h.placement.current.targets[x];
        expect(pending?.inFlight, isNotNull);
        expect(pending?.latestPending, isNotNull);

        await h.switchViewer();
        expect(h.field.viewerId, 'b');
        if (moveOnReturn != null) {
          await h.switchBackToAlice();
          expect(h.field.viewerId, 'a');
          expect(
            h.field.state.field!.peers.map((p) => p.id),
            contains(moveOnReturn.id),
          );
          drag(moveOnReturn, p3);
          await h.pump();
        }
      } finally {
        gate.complete();
      }
      // The outgoing queue is not part of the current viewer's flush.
      await h.pump();
      await h.placement.flushPendingPlacements();
      await h.pump();
    }

    testWidgets(
      'A detached drag cannot overwrite a newer placement after switching back',
      (tester) async {
        final h = FieldViewerSession(tester);
        await h.run(() async {
          await switchWithQueuedWrite(h, moveOnReturn: x);
          final positions = [
            for (final batch in h.alice.batches)
              for (final op in batch)
                if (op['targetKind'] == 'PERSON' && op['targetId'] == x.id)
                  op['position'],
          ];
          expect(
            h.alice.anchors[x]?.toFixtureMap(),
            p3.toFixtureMap(),
            reason: 'Positions received by Alice: $positions',
          );
          expect(positions.last, p3.toFixtureMap());
          expect(
            positions,
            isNot(containsAllInOrder([p3.toFixtureMap(), p2.toFixtureMap()])),
          );
        });
      },
    );

    testWidgets(
      'Reloading the returning viewer’s Field shows the newest drag without a pending write or warning',
      (tester) async {
        final h = FieldViewerSession(tester);
        await h.run(() async {
          await switchWithQueuedWrite(h, moveOnReturn: x);
          final reads = h.count('a', 'ConstellationFieldFetch');
          await h.field.load();
          await h.pump();
          expect(h.count('a', 'ConstellationFieldFetch'), greaterThan(reads));
          expect(h.field.state.loadError, isNull);
          expect(h.placement.current.targets[x], isNull);
          expect(h.placement.cues.cues[x], isNull);
          final projection = h.field.state.field!.resolvedAnchorProjection;
          expect(
            projection.anchors
                .where((a) => a.target == x)
                .map((a) => a.position.toFixtureMap()),
            [p3.toFixtureMap()],
          );
        });
      },
    );

    testWidgets(
      'A detached unpin cannot remove a node re-placed after switching back',
      (tester) async {
        final h = FieldViewerSession(tester);
        await h.run(() async {
          await switchWithQueuedWrite(h, unpin: true, moveOnReturn: x);
          expect(h.alice.anchors[x]?.toFixtureMap(), p3.toFixtureMap());
        });
      },
    );

    testWidgets(
      'Moving a different person on return preserves both placements',
      (tester) async {
        final h = FieldViewerSession(tester);
        await h.run(() async {
          await switchWithQueuedWrite(h, moveOnReturn: y);
          expect(h.alice.anchors[x], p2);
          expect(h.alice.anchors[y], p3);
        });
      },
    );

    testWidgets(
      'A queued drag reaches only Alice when Bob remains signed in',
      (tester) async {
        final h = FieldViewerSession(tester);
        h.bob.anchors[ConstellationAnchorTarget.person('b-0')] =
            arrangePosition(-2, -3);
        final before = Map.of(h.bob.anchors);
        await h.run(() async {
          await switchWithQueuedWrite(h);
          expect(h.field.viewerId, 'b');
          expect(h.alice.anchors[x], p2);
          expect(h.count('b', 'ConstellationAnchorsApply'), 0);
          expect(h.bob.batches, isEmpty);
          expect(h.bob.anchors, before);
        });
      },
    );
  });

  testWidgets('A mounted Field replaces and closes all viewer-bound cubits', (
    tester,
  ) async {
    final h = FieldViewerSession(tester);
    await h.run(() async {
      List<Cubit<Object?>> scope() => [
        h.field,
        h.context.read<ConstellationSelectionCubit>(),
        h.context.read<ConstellationTagLensCubit>(),
        h.context.read<ConstellationPresenceCubit>(),
        h.context.read<GraphPersonContextCubit>(),
        h.context.read<ConstellationComposerCubit>(),
      ];
      expect(h.field.state.field!.peers.map((p) => p.id), contains('a-0'));
      final before = scope();
      await _expectPanelViewer(
        tester,
        h.context.read<GraphPersonContextCubit>(),
        'a',
      );
      await h.switchViewer();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await h.pump();
      final after = scope();
      final panel = h.context.read<GraphPersonContextCubit>();
      await _expectPanelViewer(tester, panel, 'b');
      for (var i = 0; i < before.length; i++) {
        expect(after[i], isNot(same(before[i])));
        expect(
          before[i].isClosed,
          isTrue,
          reason: before[i].runtimeType.toString(),
        );
      }
      expect(h.field.viewerId, 'b');

      panel.selectProfile(const Profile(id: 'b'), intentional: true);
      expect(panel.state.selectedProfile, isNull);
      panel.selectProfile(const Profile(id: 'a'), intentional: true);
      expect(panel.state.selectedProfile?.id, 'a');
    });
  });

  testWidgets('Switching while arranging drops selected nodes and recipients', (
    tester,
  ) async {
    final h = FieldViewerSession(tester);
    await h.run(() async {
      final selection = h.context.read<ConstellationSelectionCubit>()
        ..enterArranging()
        ..addAll([
          ConstellationAnchorTarget.person('a-0'),
          ConstellationAnchorTarget.person('a-1'),
        ]);
      await h.pump();
      expect(selection.state.arranging, isTrue);
      expect(selection.state.targets, hasLength(2));
      await h.switchViewer();
      final next = h.context.read<ConstellationSelectionCubit>().state;
      expect(next.targets, isEmpty);
      expect(next.arranging, isFalse);
      _expectBob(h);
    });
  });

  testWidgets(
    'A late Field response cannot replace the next viewer’s map, recipients or List',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        final gate = h.holdNextField();
        final loads = h.count('a', 'ConstellationFieldFetch');
        var done = false;
        unawaited(
          h.field.load().then((_) {
            done = true;
          }),
        );
        await h.pump();
        expect(h.count('a', 'ConstellationFieldFetch'), loads + 1);
        await h.switchViewer();
        expect(done, isFalse);
        expect(h.waitingForField, isTrue);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await h.pump();
        final before = h.field.state;
        final composer = h.context.read<ConstellationComposerCubit>().state;
        gate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await h.pump();
        expect(h.waitingForField, isFalse);
        expect(done, isTrue);
        await h.pump();
        expect(h.field.state, before);
        expect(h.context.read<ConstellationComposerCubit>().state, composer);
        _expectBob(h);
        expect(_node('fh:a-private'), findsNothing);
        expect(_node('fp:a-0'), findsNothing);
        final nodes = h.field.graphController.nodes.map(
          (node) => node.graphNodeId,
        );
        expect(nodes, contains('fp:b-0'));
        expect(nodes, isNot(contains(contains(':a-'))));
        await _list(h);
        expect(find.text('Bob contact 00'), findsOneWidget);
        expect(find.textContaining('Alice'), findsNothing);
      });
    },
  );

  testWidgets(
    'A late composer audience cannot add previous contacts to the new Field',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        final gate = h.people = Completer<List<Profile>>();
        h.context.read<ConstellationComposerCubit>().start(
          BeaconKind.post,
          Offset.zero,
        );
        await h.pump();
        expect(h.peopleRequested, isTrue);
        expect(h.peopleDelivered, isFalse);
        expect(find.byType(ConstellationComposerSheet), findsOneWidget);
        await h.switchViewer();
        await h.refreshBob();
        final before = h.field.state;
        final audience = h.context.read<ConstellationComposerCubit>().state;
        gate.complete(const [
          Profile(id: 'a-late', displayName: 'Alice late recipient'),
        ]);
        await h.pump();
        expect(h.peopleDelivered, isTrue);
        expect(h.context.read<ConstellationComposerCubit>().state, audience);
        expect(h.field.state, before);
        expect(
          h.field.composerPersonName('a-late'),
          isNot('Alice late recipient'),
        );
        _expectBob(h);
        expect(
          h.field.graphController.nodes.map((node) => node.graphNodeId),
          isNot(contains(contains(':a-'))),
        );
        expect(_node('fp:a-late'), findsNothing);
        expect(_node('fp:a-0'), findsNothing);
        await _list(h);
        expect(find.text('Bob contact 00'), findsOneWidget);
        expect(find.textContaining('Alice'), findsNothing);
      });
    },
  );

  testWidgets(
    'Changing viewer dismisses a selected graph peer and clears the inspect profile',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        h.field.selectPerson('a-0');
        h.context.read<GraphPersonContextCubit>().selectProfile(
          h.field.profileForPersonId('a-0')!,
          intentional: true,
        );
        await h.pump();
        expect(h.field.state.selectedPersonId, 'a-0');
        expect(find.byType(GraphPersonContextPanel), findsOneWidget);
        expect(
          h.context.read<GraphPersonContextCubit>().state.selectedProfile?.id,
          'a-0',
        );
        await h.switchViewer();
        expect(find.byType(GraphPersonContextPanel), findsNothing);
        expect(
          h.context.read<GraphPersonContextCubit>().state.selectedProfile,
          isNull,
        );
        expect(h.field.state.selectedPersonId, isNull);
        expect(find.textContaining('Alice contact 00'), findsNothing);
        _expectBob(h);
      });
    },
  );

  testWidgets(
    'Renaming preserves graph, selection, load count and List position but switching starts at the top',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        final field = h.field;
        final controller = field.graphController;
        final selection = h.context.read<ConstellationSelectionCubit>()
          ..toggle(ConstellationAnchorTarget.person('a-0'));
        await _list(h);
        final selected = selection.state.targets;
        expect(selected, isNotEmpty);
        await tester.drag(_rows, const Offset(0, -320));
        await h.pump();
        final pixels = _offset(tester);
        expect(pixels, greaterThan(0));
        final loads = h.count('a', 'ConstellationFieldFetch');
        expect(loads, greaterThan(0));
        await h.rename();
        expect(h.field, same(field));
        expect(h.field.graphController, same(controller));
        expect(
          h.context.read<ConstellationSelectionCubit>().state.targets,
          selected,
        );
        expect(_offset(tester), pixels);
        expect(h.count('a', 'ConstellationFieldFetch'), loads);
        await h.switchViewer();
        await h.refreshBob();
        await _list(h);
        expect(_offset(tester), 0);
        expect(find.text('Bob contact 00'), findsOneWidget);
      });
    },
  );

  testWidgets(
    'The new viewer opens an unfiltered List with an empty search box',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        await _list(h);
        final search = find.byKey(const Key('constellation.text.search'));
        await tester.enterText(search, 'Alice contact 01');
        await h.pump();
        expect(
          tester.widget<SearchBar>(search).controller!.text,
          'Alice contact 01',
        );
        expect(find.text('Alice contact 00'), findsNothing);
        await h.switchViewer();
        await h.refreshBob();
        await _list(h);
        expect(tester.widget<SearchBar>(search).controller!.text, isEmpty);
        expect(find.text('Bob contact 00'), findsOneWidget);
        expect(find.text('Bob contact 01'), findsOneWidget);
      });
    },
  );

  testWidgets('The legend is collapsed for the next viewer', (tester) async {
    final h = FieldViewerSession(tester);
    await h.run(() async {
      bool expanded() => tester
          .widget<ConstellationAppBarRow>(find.byType(ConstellationAppBarRow))
          .legendExpanded;
      await tester.tap(find.byKey(const Key('constellation.app_bar.legend')));
      await h.pump();
      expect(expanded(), isTrue);
      await h.switchViewer();
      expect(expanded(), isFalse);
    });
  });

  testWidgets(
    'Switching dismisses the expanded private note editor and the next sheet opens at peek',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        bool collapsed() => tester
            .widget<FieldCollapsingAppBar>(find.byType(FieldCollapsingAppBar))
            .collapsed;
        h.field.selectPhantom('a-private');
        await h.pump();
        expect(find.byType(PhantomContextPanel), findsOneWidget);
        await tester.tap(find.byKey(const Key('field.context_sheet.handle')));
        await h.pump();
        expect(collapsed(), isTrue);
        await scrollPersonSheetTo(tester, personNoteField);
        expect(
          tester.widget<TextField>(personNoteField).controller!.text,
          'Alice private note',
        );
        await tester.enterText(personNoteField, 'Unsent directions');
        await h.pump();
        expect(find.text('Unsent directions'), findsOneWidget);
        await h.switchViewer();
        void noNotes() {
          expect(
            find.text('Unsent directions', skipOffstage: false),
            findsNothing,
          );
          expect(
            find.text('Alice private note', skipOffstage: false),
            findsNothing,
          );
          expect(find.text('a private person'), findsNothing);
        }

        noNotes();
        expect(find.byType(PhantomContextPanel), findsNothing);
        expect(h.field.state.selectedPhantomId, isNull);
        expect(collapsed(), isFalse);
        _expectBob(h);
        h.field.selectPhantom('b-private');
        await h.pump();
        expect(find.byType(PhantomContextPanel), findsOneWidget);
        expect(collapsed(), isFalse);
        expect(
          tester.widget<TextField>(personNoteField).controller!.text,
          isEmpty,
        );
        noNotes();
        await _list(h);
        noNotes();
      }, compact: true);
    },
  );

  testWidgets('Switching exits composition and removes the former audience', (
    tester,
  ) async {
    final h = FieldViewerSession(tester);
    await h.run(() async {
      // Only verified forward candidates form the audience.
      h.people = Completer<List<Profile>>()
        ..complete(const [Profile(id: 'a-0')]);
      final composer = h.context.read<ConstellationComposerCubit>()
        ..start(BeaconKind.post, Offset.zero);
      await h.pump();
      expect(h.field.state.isComposing, isTrue);
      expect(composer.state.eligible, contains('a-0'));
      expect(find.byType(ConstellationComposerSheet), findsOneWidget);
      await h.switchViewer();
      expect(find.byType(ConstellationComposerSheet), findsNothing);
      expect(h.field.state.isComposing, isFalse);
      _expectBob(h);
    });
  });

  testWidgets(
    'A late favourite leaves the next viewer with disabled Undo and no restorable snapshot',
    (tester) async {
      final h = FieldViewerSession(tester);
      await h.run(() async {
        final gate = h.alice.snapshotGate = Completer<void>();
        var finished = false;
        unawaited(
          h.field.saveFavouriteLayout().then((_) {
            finished = true;
          }),
        );
        await h.pump();
        expect(h.alice.favourite, isNotNull);
        expect(finished, isFalse);
        await h.switchViewer();
        gate.complete();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await h.pump();
        expect(finished, isTrue);
        await h.refreshBob();
        h.context.read<ConstellationSelectionCubit>().enterArranging();
        await h.pump();
        expect(
          tester
              .widget<IconButton>(
                find.byKey(const Key('constellation.arranging.undo')),
              )
              .onPressed,
          isNull,
        );
        unawaited(
          showConstellationLayoutHistorySheet(h.context, cubit: h.field),
        );
        await h.pump();
        expect(h.count('b', 'ConstellationLayoutSnapshots'), greaterThan(0));
        expect(find.byType(ConstellationLayoutHistorySheet), findsOneWidget);
        expect(
          find.text(L10n.of(h.context)!.constellationFavouriteLayout),
          findsNothing,
        );
        expect(find.byType(ConstellationLayoutThumbnail), findsNothing);
        _expectBob(h);
      });
    },
  );
}

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));
Finder get _rows => find.descendant(
  of: find.byType(ConstellationTextView),
  matching: find.byType(ListView),
);
double _offset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(of: _rows, matching: find.byType(Scrollable)).first,
    )
    .position
    .pixels;
Future<void> _list(FieldViewerSession h) async {
  h.field.setViewMode(ConstellationViewMode.text);
  await h.pump();
  expect(_rows, findsOneWidget);
}

void _expectBob(FieldViewerSession h) {
  final state = h.field.state;
  expect({
    ...state.keptPeerIds,
    ...state.expandedPersonIds,
  }, isNot(contains(startsWith('a-'))));
  expect(state.activePlacementTarget, isNull);
  expect(
    state.field,
    isNotNull,
    reason: 'The new viewer must load a Field without leaving the tab',
  );
  expect(state.field!.peers.map((p) => p.id), everyElement(startsWith('b-')));
  expect(state.field!.peers.map((p) => p.id), contains('b-0'));
  expect(state.field!.phantoms.map((p) => p.id), ['b-private']);
  expect(state.selectedPersonId, isNull);
  expect(state.selectedPhantomId, isNull);
  expect(state.selectedRequestId, isNull);
  final audience = h.context.read<ConstellationComposerCubit>().state;
  expect({
    ...audience.selected,
    ...audience.eligible,
  }, isNot(contains(startsWith('a-'))));
  expect(h.field.viewerId, 'b');
}
