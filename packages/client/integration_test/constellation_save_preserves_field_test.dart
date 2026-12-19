import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/constellation_filters.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_tag_magnet_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/linear_pi_active.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/constellation/constellation_geometry.dart';

import '../test/features/constellation/fixtures/shape_preview.dart';
import 'constellation_interactive_flows_test.dart'
    show reloadFieldWithTwoContacts;
import 'support/e2e_test_helpers.dart';
import 'support/field_viewer_reload.dart';

Future<void> main() async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'saving an arranged node and pressing Done preserves the browser Field',
    (tester) async {
      e2eDrainExceptions = false;
      await launchApp(app.main);
      await pumpBounded(tester);
      final fixture = await bootstrapFixture(runId: uniqueRunId('field-save'));
      await loginAs(tester, fixture.authorEmail);
      await userSubscribe(fixture.helperUserId);
      final request = await createPublishedBeacon(
        title: uniqueRequestTitle('Field arrangement'),
      );
      await forwardBeaconTo(
        beaconId: request,
        recipientId: fixture.helperUserId,
      );
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: fixture.helperUserId,
        xUnits: 1,
        yUnits: 1,
      );
      await openConstellation(tester);
      await reloadConstellation(tester);
      final cubit = readConstellationCubit(tester);
      await cubit.setShowClosed(true);
      cubit.setFilterTiming(const TimingFilterUndated());
      await selectConstellationPersonNode(tester, fixture.helperUserId);
      await pumpBounded(tester, frames: 120);
      await tester.tap(find.byKey(const Key('constellation.camera.arrange')));
      await pumpBounded(tester, frames: 24);
      final selection = maybeConstellationSelection(
        tester.element(find.byType(ConstellationBody)),
      )!;
      final target = ConstellationAnchorTarget.person(fixture.helperUserId);
      selection.toggle(target);
      cubit.graphController.zoomBy(1.1);
      await pumpBounded(tester, frames: 24);
      expect(selection.state.arranging, isTrue);
      expect(selection.state.contains(target), isTrue);
      final before = cubit.state;
      expect(before.status, isA<StateIsSuccess>());
      expect(before.selectedPersonId, fixture.helperUserId);
      final oldAnchor = before.confirmedProjection!.anchors.singleWhere(
        (anchor) => anchor.target == target,
      );
      final camera = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .clone();
      final emissions = <ConstellationState>[];
      final subscription = cubit.stream.listen(emissions.add);
      addTearDown(subscription.cancel);

      await dragConstellationAnchorViaGraph(
        tester: tester,
        target: target,
        dragDelta: const Offset(60, 40),
      );
      await pumpUntil(
        tester,
        () => cubit.state.confirmedProjection!.anchors.any(
          (anchor) =>
              anchor.target == target && anchor.position != oldAnchor.position,
        ),
        label: 'server acknowledgement of the moved person',
        timeout: const Duration(seconds: 30),
      );
      final saved = cubit.state.confirmedProjection!.anchors.singleWhere(
        (anchor) => anchor.target == target,
      );
      expect(saved.revision.compareTo(oldAnchor.revision), greaterThan(0));
      expect(cubit.isAnchored(target), isTrue);
      expect(find.byType(LinearPiActive), findsNothing);
      expect(find.byType(TenturaCircularProgress), findsNothing);

      // Saving must keep the arrangement selection until Done. The inspected
      // person is separate and must remain selected after Done.
      final rings = find.byKey(const Key('constellation.selection.rings'));
      expect(selection.state.contains(target), isTrue);
      expect(rings, findsOneWidget);
      final done = find.byKey(const Key('constellation.arranging.done'));
      expect(done.hitTestable(), findsOneWidget);
      await tester.tap(done);
      // The web sentinel traverses browser history asynchronously. Let its
      // popstate and any subsequent route/store publications finish as well.
      final visibleStates = <ConstellationState>[];
      var sawLoadingIndicator = false;
      for (var frame = 0; frame < 120; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        sawLoadingIndicator |=
            find.byType(LinearPiActive).evaluate().isNotEmpty ||
            find.byType(TenturaCircularProgress).evaluate().isNotEmpty;
        if (find.byType(ConstellationBody).evaluate().isNotEmpty) {
          visibleStates.add(readConstellationCubit(tester).state);
        }
      }
      expect(selection.state.arranging, isFalse);
      final after = readConstellationCubit(tester).state;
      expect(after.status, isA<StateIsSuccess>());
      expect(after.field, isNotNull);
      expect(
        after.field!.loadedAt,
        before.field!.loadedAt,
        reason: 'Done must keep the existing Field snapshot after the save',
      );
      expect(
        after.selectedPersonId,
        before.selectedPersonId,
        reason: 'Done must preserve the selected person',
      );
      expect(after.filters, before.filters);
      expect(after.membershipFilters, before.membershipFilters);
      expect(after.loadGeneration, before.loadGeneration);
      expect(emissions, isNotEmpty);
      expect(visibleStates, isNotEmpty);
      expect(
        sawLoadingIndicator,
        isFalse,
        reason: 'Done must not flash the Field loading indicator',
      );
      for (final state in [...emissions, ...visibleStates]) {
        expect(state.status, isA<StateIsSuccess>());
        expect(state.field, isNotNull);
        expect(state.selectedPersonId, before.selectedPersonId);
        expect(state.filters, before.filters);
        expect(state.membershipFilters, before.membershipFilters);
      }
      final afterSelection = maybeConstellationSelection(
        tester.element(find.byType(ConstellationBody)),
      )!;
      expect(afterSelection.state, ConstellationMultiSelection.empty);
      expect(rings, findsNothing);
      expect(find.byType(LinearPiActive), findsNothing);
      expect(find.byType(TenturaCircularProgress), findsNothing);
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .transformationController!
            .value,
        camera,
      );
      expect(
        after.composition!.anchorOverlay.anchors
            .singleWhere(
              (anchor) => anchor.target == target,
            )
            .position,
        saved.position,
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  registerGroupPlacementUndo();
  ShapeViewport.values.forEach(registerFavouriteRestoreAfterFreshLogin);
  ShapeViewport.values.forEach(registerShapeApplyReload);
}

/// Opens the Arrange overflow menu and taps the row labelled [label].
Future<void> _arrangeMenuAction(WidgetTester tester, String label) async {
  final body = find.byType(ConstellationBody);
  final selection = maybeConstellationSelection(tester.element(body))!;
  if (!selection.state.arranging) {
    await tapConstellationControl(
      tester,
      find.byKey(const Key('constellation.camera.arrange')),
    );
    await pumpSettleBounded(tester);
  }
  await tapConstellationControl(
    tester,
    find.byKey(const Key('constellation.arranging.more')),
  );
  await pumpSettleBounded(tester);
  final row = find.text(label);
  await pumpUntilVisible(tester, row, label: 'Arrange menu row $label');
  await tester.ensureVisible(row);
  await pumpSettleBounded(tester);
  await tester.tap(row, warnIfMissed: false);
  await pumpSettleBounded(tester);
}

/// A favourite saved in one session and restored after a fresh login brings
/// back only the anchors: the camera, the people tags and the tag magnets of
/// the new session stay as they were. Another viewer sees no favourite.
void registerFavouriteRestoreAfterFreshLogin(ShapeViewport viewport) {
  final ShapeViewport(:size, :locale) = viewport;
  testWidgets(
    'Restore favourite after a fresh login moves only anchors and is '
    'invisible to another viewer at $size $locale',
    (tester) async {
      final previousExceptionPolicy = e2eDrainExceptions;
      e2eDrainExceptions = false;
      addTearDown(() => e2eDrainExceptions = previousExceptionPolicy);
      // Exercise the first launch at the same size as the fresh sessions.
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
      await launchApp(app.main);
      final fixture = await bootstrapFixture(
        runId: uniqueRunId('favourite-fresh'),
      );
      await loginAs(tester, fixture.authorEmail);
      final settings = GetIt.I<SettingsCubit>();
      final previous = settings.state.localePreference;
      addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
      await settings.setLocalePreference(locale);
      final target = ConstellationAnchorTarget.person(fixture.helperUserId);
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: target.id,
        xUnits: 1,
        yUnits: 1,
      );
      final tagId = await createPersonTagWithMembers(
        name: uniqueRunId('Fav'),
        personIds: [fixture.helperUserId],
      );
      await GetIt.I<ConstellationTagMagnetCase>().save(
        tagId: tagId,
        xUnits: -2,
        yUnits: 2,
      );
      expect(
        tester.takeException(),
        isNull,
        reason: 'Initial launch, sign-in and fixture setup at $size ($locale)',
      );

      Future<ConstellationCubit> freshSession(String email) async {
        await logout(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBounded(tester, frames: 8);
        await launchApp(app.main);
        await pumpBounded(tester, frames: 12);
        await loginAs(tester, email);
        await GetIt.I<PeopleTagsCase>().load();
        await openConstellation(tester);
        final context = tester.element(find.byType(ConstellationBody));
        expect(MediaQuery.sizeOf(context), size);
        expect(Localizations.localeOf(context).languageCode, locale);
        final field = readConstellationCubit(tester);
        await pumpUntil(
          tester,
          () =>
              field.fieldInitialFrameCompletedForTest &&
              !field.graphController.isLayoutSettling,
          label: 'framed Field',
        );
        field.dismissFieldHoldHint();
        await pumpSettleBounded(tester);
        return field;
      }

      ConstellationAnchorPosition? anchorOf(ConstellationCubit field) => field
          .state
          .confirmedProjection
          ?.anchors
          .where((a) => a.target == target)
          .firstOrNull
          ?.position;
      L10n l10n() => L10n.of(tester.element(find.byType(ConstellationBody)))!;
      Matrix4 camera() => tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .clone();
      ({Map<String, String> tags, Set<String> tagged}) tags() {
        final people = GetIt.I<PeopleTagsCase>();
        return (
          tags: {for (final t in people.tags) t.id: t.name},
          tagged: people.taggedIds,
        );
      }

      Future<Map<String, (double, double)>> savedMagnets() async => {
        for (final m in await GetIt.I<ConstellationTagMagnetCase>().list())
          m.tagId: (m.xUnits, m.yUnits),
      };

      // Session one: save the favourite through the Arrange menu.
      var cubit = await freshSession(fixture.authorEmail);
      final favourite = anchorOf(cubit);
      expect(favourite, isNotNull);
      await _arrangeMenuAction(tester, l10n().constellationSaveFavourite);
      await pumpUntil(tester, () {
        return cubit.canUndoArrangement;
      }, label: 'favourite save acknowledged');
      final listed = await cubit.listLayoutSnapshots();
      expect(listed.where((s) => s.kind == 0), hasLength(1));

      // The contact moves after the save, as from another device.
      await upsertConstellationAnchor(
        targetKind: 'PERSON',
        targetId: target.id,
        xUnits: -3,
        yUnits: 2.5,
      );

      // Session two: reload, log in again and restore the favourite.
      cubit = await freshSession(fixture.authorEmail);
      expect(anchorOf(cubit), isNot(favourite));
      final cameraBefore = camera();
      final tagsBefore = tags();
      final magnetsBefore = Map.of(cubit.tagMagnets);
      final savedMagnetsBefore = await savedMagnets();
      expect(tagsBefore.tags, contains(tagId));
      expect(tagsBefore.tagged, contains(fixture.helperUserId));
      expect(magnetsBefore, contains(tagId));
      final revision = cubit.state.confirmedProjection!.revision;

      await _arrangeMenuAction(tester, l10n().constellationRestoreFavourite);
      await pumpUntil(
        tester,
        () =>
            cubit.state.confirmedProjection?.revision != revision &&
            !cubit.state.hasPendingPlacementWrite,
        label: 'favourite restore acknowledged',
      );
      await pumpSettleBounded(tester);

      expect(anchorOf(cubit), favourite, reason: 'the anchor comes back');
      expect(camera(), cameraBefore, reason: 'the camera is not reset');
      final tagsAfter = tags();
      expect(tagsAfter.tags, tagsBefore.tags, reason: 'tags are kept');
      expect(tagsAfter.tagged, tagsBefore.tagged);
      expect(cubit.tagMagnets, magnetsBefore, reason: 'magnets stay put');
      expect(await savedMagnets(), savedMagnetsBefore);

      // Another viewer: no favourite, no Favourite row, Restore does nothing.
      final other = await freshSession(fixture.helperEmail);
      expect(
        (await other.listLayoutSnapshots()).where((s) => s.kind == 0),
        isEmpty,
      );
      final otherAnchors = other.state.confirmedProjection?.anchors.toList();
      final otherRevision = other.state.confirmedProjection?.revision;
      await _arrangeMenuAction(tester, l10n().constellationLayoutHistory);
      expect(find.text(l10n().constellationFavouriteLayout), findsNothing);
      // Close the sheet as the browser Back button does.
      await tester.binding.handlePopRoute();
      await pumpSettleBounded(tester);
      await _arrangeMenuAction(tester, l10n().constellationRestoreFavourite);
      await pumpBounded(tester, frames: 60);
      expect(other.state.confirmedProjection?.revision, otherRevision);
      expect(other.state.confirmedProjection?.anchors.toList(), otherAnchors);
      expect(
        (await other.listLayoutSnapshots()).where((s) => s.kind == 0),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

/// The wire test owns the 400+1 boundary. Here two mutually trusted contacts
/// suffice to exercise a real touch drag, settlement and persisted inverse.
void registerGroupPlacementUndo() {
  for (final (window, locale) in [
    (const Size(320, 568), kLocalePreferenceRu),
    (const Size(375, 667), kLocalePreferenceRu),
    (const Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Group placement undo restores both contacts after reload at $window $locale',
      (tester) async {
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final first = await bootstrapFixture(runId: uniqueRunId('group-first'));
        final second = await bootstrapFixture(
          runId: uniqueRunId('group-second'),
          authorEmail: first.authorEmail,
        );
        await loginAs(tester, first.authorEmail);
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(
          () => GetIt.I<SettingsCubit>().setLocalePreference(previous),
        );
        await settings.setLocalePreference(locale);
        final targets = [
          ConstellationAnchorTarget.person(first.helperUserId),
          ConstellationAnchorTarget.person(second.helperUserId),
        ];
        for (final target in targets) {
          await upsertConstellationAnchor(
            targetKind: 'PERSON',
            targetId: target.id,
            xUnits: target == targets.first ? -1 : 1,
            yUnits: 0.5,
          );
        }
        addTearDown(tester.view.resetPhysicalSize);
        Future<ConstellationCubit> reload() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await pumpBounded(tester, frames: 8);
          tester.view.physicalSize = window * tester.view.devicePixelRatio;
          await launchApp(app.main);
          await pumpBounded(tester, frames: 12);
          await openConstellation(tester);
          final context = tester.element(find.byType(ConstellationBody));
          expect(MediaQuery.sizeOf(context), window);
          expect(Localizations.localeOf(context).languageCode, locale);
          final field = readConstellationCubit(tester);
          expect(field.viewerId, first.authorUserId);
          return field;
        }

        final cubit = await reload();
        Map<ConstellationAnchorTarget, ConstellationAnchorPosition> positions(
          ConstellationCubit field,
        ) => {
          for (final a in field.state.confirmedProjection!.anchors)
            if (targets.contains(a.target)) a.target: a.position,
        };
        final before = positions(cubit);
        expect(before, hasLength(2));
        expect(cubit.canUndoArrangement, isFalse);
        await tapConstellationControl(
          tester,
          find.byKey(const Key('constellation.camera.arrange')),
        );
        final selection = maybeConstellationSelection(
          tester.element(find.byType(ConstellationBody)),
        )!..addAll(targets);
        await pumpBounded(tester, frames: 24);
        final inFlightUndo = <bool>[];
        final subscription = cubit.placementChanges.listen((outbox) {
          if (targets.every((t) => outbox.targets[t]?.inFlight != null)) {
            inFlightUndo.add(cubit.canUndoArrangement);
          }
        });
        addTearDown(subscription.cancel);
        await dragConstellationAnchorViaGraph(
          tester: tester,
          target: targets.first,
          dragDelta: const Offset(36, 36),
        );
        await pumpUntil(tester, () {
          final current = positions(cubit);
          return cubit.canUndoArrangement &&
              current.length == 2 &&
              targets.every((t) => current[t] != before[t]);
        }, label: 'both dragged contacts acknowledged');
        await subscription.cancel();
        selection.clearTargets();
        await pumpBounded(tester, frames: 12);
        final undo = find.byKey(const Key('constellation.arranging.undo'));
        expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
        await tapConstellationControl(tester, undo);
        await pumpUntil(
          tester,
          () =>
              cubit.canRedoArrangement && !cubit.state.hasPendingPlacementWrite,
          label: 'both inverse writes acknowledged',
        );
        expect(positions(cubit), before);
        expect(cubit.canUndoArrangement, isFalse);
        final fresh = await reload();
        expect(fresh, isNot(same(cubit)));
        expect(positions(fresh), before);
        expect(inFlightUndo, isNotEmpty);
        expect(
          inFlightUndo,
          everyElement(isFalse),
          reason: 'Undo is not available before acknowledgement',
        );
        expect(tester.takeException(), isNull);
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}

/// The save and Undo journeys share these sizes, but each shape journey
/// gets a fresh account and a new document after each input method.
enum ShapeViewport {
  narrowRu(Size(320, 568), kLocalePreferenceRu),
  phoneRu(Size(375, 667), kLocalePreferenceRu),
  desktopEn(Size(1280, 800), kLocalePreferenceEn);

  const ShapeViewport(this.size, this.locale);
  final Size size;
  final String locale;
}

/// flutter drive has no test-name filter. The focused runners under support/
/// register just one case from this suite for a matching Chrome window.
Future<void> runShapeApplyOnly(ShapeViewport viewport) async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerShapeApplyReload(viewport);
}

/// Focused runner for the favourite restore journey at one window size.
Future<void> runFavouriteRestoreOnly(ShapeViewport viewport) async {
  if (isFieldInspection) return launchFieldInspection();
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerFavouriteRestoreAfterFreshLogin(viewport);
}

void registerShapeApplyReload(ShapeViewport viewport) {
  final ShapeViewport(:size, :locale) = viewport;
  testWidgets(
    'Shape Apply by keyboard and tap survives document reload at $size $locale',
    (tester) async {
      final (first, second) = await reloadFieldWithTwoContacts(
        tester,
        size,
        locale,
      );
      final body = tester.element(find.byType(ConstellationBody));
      expect(MediaQuery.sizeOf(body), size);
      expect(Localizations.localeOf(body).languageCode, locale);
      final cubit = readConstellationCubit(tester)..dismissFieldHoldHint();
      final selection = body.read<ConstellationSelectionCubit>();
      await pumpSettleBounded(tester);
      Future<void> tap(String key) async {
        final button = find.byKey(Key(key));
        await pumpUntilVisible(tester, button.hitTestable());
        await tester.tap(button);
        await pumpSettleBounded(tester);
      }

      await tap('constellation.camera.arrange');
      for (final keyboard in [true, false]) {
        selection.addAll([first, second]);
        await pumpSettleBounded(tester);
        await tap('constellation.selection.arrange');
        if (!keyboard) {
          // Force a projection to the storage boundary, not just another
          // in-bounds round trip through two equivalent coordinate systems.
          const left =
              kConstellationCanvasCentre +
              kConstellationCoordinateMinUnits * kConstellationRingUnitPixels;
          selection.editSector(
            selection.state.sector!.copyWith(
              centre: (x: left + 1, y: kConstellationCanvasCentre),
              direction: math.pi,
            ),
          );
          await pumpSettleBounded(tester);
        }
        await tester.ensureVisible(shapeApply);
        if (keyboard) await focusShapeApply(tester);
        await pumpSettleBounded(tester);
        final ghosts = paintedShapeTargets(tester, cubit, [first, second]);
        final revision = cubit.state.confirmedProjection!.revision;
        for (final e in ghosts.entries) {
          expect((drawnNode(cubit, e.key) - e.value).distance, greaterThan(1));
        }
        if (keyboard) {
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        } else {
          await tester.tap(shapeApply);
        }
        await pumpUntil(
          tester,
          () =>
              selection.state.sector == null &&
              !cubit.state.hasPendingPlacementWrite &&
              cubit.state.confirmedProjection?.revision != revision,
          label: 'shape acknowledged',
        );
        await pumpSettleBounded(tester);
        final inspection = FieldViewerReload(size, locale, inspectPeople: true);
        try {
          final data = await inspection.reload(cubit.viewerId);
          final positions = data['positions'] as Map<String, dynamic>;
          for (final e in ghosts.entries) {
            final xy = (positions[e.key.id] as List).cast<num>();
            final reloaded = Offset(xy.first.toDouble(), xy.last.toDouble());
            expect(
              (reloaded - e.value).distance,
              lessThan(1),
              reason:
                  '${e.key.id} after ${keyboard ? "keyboard" : "tap"} Apply and reload',
            );
            expect(
              (drawnNode(cubit, e.key) - e.value).distance,
              lessThan(1),
              reason: '${e.key.id} after Apply',
            );
          }
        } finally {
          inspection.close();
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
