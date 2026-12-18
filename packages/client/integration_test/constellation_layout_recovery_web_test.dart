import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_layout_history_sheet.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_rearrange_preview_bar.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/fixtures/field_layout_recovery_controls.dart';
import '../test/support/field_toolbar_checks.dart';
import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

const _inspection = 'layoutRecoveryInspection';
const _result = 'layoutRecoveryResult';
const _input = 'layoutRecoveryInput';

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_inspection)) {
    await _inspectReloadedField();
    return;
  }
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (size, locale) in const [
    (Size(320, 568), kLocalePreferenceRu),
    (Size(375, 667), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Unselected layout recovery after document reload at $size $locale',
      (tester) async {
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final fixture = await bootstrapWitnessFixture(
          runId: uniqueRunId('layout-recovery'),
        );
        await loginAs(tester, fixture.aliceEmail);
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(() => settings.setLocalePreference(previous));
        await settings.setLocalePreference(locale);
        for (final (id, x) in [
          (fixture.carolUserId, -2.0),
          (fixture.bobUserId, 2.0),
        ]) {
          await upsertConstellationAnchor(
            targetKind: 'PERSON',
            targetId: id,
            xUnits: x,
            yUnits: 0,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpSettleBounded(tester);

        final device = size.width < 600 ? 'touch' : 'mouse';
        final frame = web.HTMLIFrameElement()
          ..style.cssText =
              'position:fixed;top:0;left:0;border:0;z-index:1000;'
              'width:${size.width}px;height:${size.height}px'
          ..src = Uri.base
              .replace(
                queryParameters: {
                  _inspection: jsonEncode({
                    'viewer': fixture.aliceUserId,
                    'person': fixture.carolUserId,
                    'other': fixture.bobUserId,
                    'device': device,
                  }),
                },
                fragment: kPathConstellation,
              )
              .toString();
        web.document.body!.appendChild(frame);
        addTearDown(() => frame.remove());
        final child = frame.contentWindow!;
        String? read(String key) =>
            child.getProperty<JSString?>(key.toJS)?.toDart;
        await pumpUntil(
          tester,
          () => read(_result) == 'ready',
          label: 'Field document loaded before reload',
        );
        expect(child.innerWidth, size.width);
        expect(child.innerHeight, size.height);
        const marker = 'data-layout-recovery-before-reload';
        child.document.documentElement!.setAttribute(marker, '');
        child.location.reload();
        await pumpUntil(
          tester,
          () => child.document.documentElement?.hasAttribute(marker) == false,
          label: 'new document after reloading the emulated Field',
        );

        final deadline = DateTime.now().add(const Duration(seconds: 100));
        var sent = 0;
        String? report;
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
          report = read(_result);
          if (report != null && report != 'ready') break;
          final request = read(_input);
          if (request == null) continue;
          final action = jsonDecode(request) as Map<String, dynamic>;
          if (action['step'] == sent) continue;
          sent = action['step'] as int;
          if (action['command'] case final String command) {
            await binding
                .takeScreenshot(command)
                .timeout(const Duration(seconds: 15));
            continue;
          }
          // A phone-sized driver can host a wider reloaded document. Move
          // the iframe beneath the pointer without resizing its viewport.
          final x = action['x'] as num;
          final y = action['y'] as num;
          final host = web.window;
          frame.style
            ..left = '${x < host.innerWidth ? 0 : host.innerWidth ~/ 2 - x}px'
            ..top = '${y < host.innerHeight ? 0 : host.innerHeight ~/ 2 - y}px';
          final bounds = frame.getBoundingClientRect();
          await binding
              .takeScreenshot('tap-reloaded-field-preview', {
                'device': device,
                'x': (bounds.left + x).round(),
                'y': (bounds.top + y).round(),
              })
              .timeout(const Duration(seconds: 15));
        }
        expect(
          report,
          isNot(anyOf(isNull, 'ready')),
          reason: 'Reloaded Field did not report its journey',
        );
        final result = jsonDecode(report!) as Map<String, dynamic>;
        expect(result['navigation'], 'reload');
        expect(result['width'], size.width);
        expect(result['height'], size.height);
        expect(result['locale'], locale);
        expect(result['viewer'], fixture.aliceUserId);
        expect(
          result['error'],
          isNull,
          reason: 'Reloaded Field recovery journey',
        );
        expect(result['finished'], isTrue);
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}

/// The sibling document runs the app normally; the host only relays trusted
/// Chrome input and observes the result. No Flutter test viewport is injected.
Future<void> _inspectReloadedField() async {
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    web.window.setProperty(_result.toJS, 'ready'.toJS);
    return;
  }
  void publish(String key, Object value) =>
      web.window.setProperty(key.toJS, jsonEncode(value).toJS);
  void check(bool valid, String explanation) {
    if (!valid) throw StateError(explanation);
  }

  final result = <String, Object?>{'navigation': navigation.type};
  final probe = BrowserGraphqlTransportProbe()..install();
  try {
    final params =
        jsonDecode(Uri.base.queryParameters[_inspection]!)
            as Map<String, dynamic>;
    await app.main();
    final live = LiveWidgetController(WidgetsBinding.instance);
    Future<void> waitFor(String label, bool Function() ready) async {
      final deadline = DateTime.now().add(const Duration(seconds: 12));
      do {
        await live.pump(const Duration(milliseconds: 75));
        if (ready()) return;
      } while (DateTime.now().isBefore(deadline));
      throw StateError('Timed out waiting for $label');
    }

    final body = find.byType(ConstellationBody);
    final person = ConstellationAnchorTarget.person(params['person'] as String);
    final other = ConstellationAnchorTarget.person(params['other'] as String);
    ConstellationCubit? loaded() =>
        body.evaluate().firstOrNull?.read<ConstellationCubit>();
    await waitFor('isolated viewer and both QA anchors after reload', () {
      final field = loaded();
      return field?.viewerId == params['viewer'] &&
          field!.isAnchored(person) &&
          field.isAnchored(other);
    });
    final cubit = loaded()!;
    final context = live.element(body);
    final size = MediaQuery.sizeOf(context);
    final copy = L10n.of(context)!;
    final selection = maybeConstellationSelection(context)!;
    result.addAll({
      'width': size.width,
      'height': size.height,
      'locale': Localizations.localeOf(context).languageCode,
      'viewer': cubit.viewerId,
    });
    cubit.dismissFieldHoldHint();
    final touch = params['device'] == 'touch';
    var step = 0;
    Future<void> tap(Finder control, String label) async {
      await waitFor(label, () => control.evaluate().length == 1);
      await live.ensureVisible(control);
      await waitFor(
        'reachable $label',
        () => control.hitTestable().evaluate().length == 1,
      );
      final view = web.document.querySelector('flutter-view')!;
      final bounds = view.getBoundingClientRect();
      final point = live.getCenter(control);
      final x = (bounds.left + point.dx).round();
      final y = (bounds.top + point.dy).round();
      final events = touch
          ? ['touchstart', 'touchend']
          : ['pointerdown', 'pointerup'];
      final received = <String>[];
      final record = ((web.Event event) {
        if (!event.isTrusted) return;
        if (touch) {
          final contact = (event as web.TouchEvent).changedTouches.item(0);
          if (contact == null ||
              contact.clientX.round() != x ||
              contact.clientY.round() != y)
            return;
        } else {
          final pointer = event as web.PointerEvent;
          if (pointer.pointerType != 'mouse' ||
              pointer.clientX != x ||
              pointer.clientY != y)
            return;
        }
        received.add(event.type);
      }).toJS;
      for (final event in events) {
        view.addEventListener(event, record, true.toJS);
      }
      try {
        publish(_input, {'step': ++step, 'x': x, 'y': y});
        await waitFor(
          'trusted ${params['device']} events on $label',
          () => listEquals(received, events),
        );
      } finally {
        for (final event in events) {
          view.removeEventListener(event, record, true.toJS);
        }
      }
    }

    void keys(String command) =>
        publish(_input, {'step': ++step, 'command': command});
    Map<String, Offset> positions() {
      final scene = cubit.graphController.renderSnapshot;
      return {
        for (final id in scene.topology.nodesById.keys)
          if (scene.resolvePosition(id) case final p?) id: Offset(p.x, p.y),
      };
    }

    Map<ConstellationAnchorTarget, ConstellationAnchorPosition> anchors() => {
      for (final anchor in cubit.state.confirmedProjection!.anchors)
        anchor.target: anchor.position,
    };
    final history = GetIt.I<ConstellationPlacementCase>().history;
    Object stack() => (
      history.length,
      history.nextUndo,
      history.nextRedo,
      cubit.canUndoArrangement,
      cubit.canRedoArrangement,
    );
    Iterable<Map<String, dynamic>> mutations() => probe.entries.where(
      (entry) => (entry['query'] as String).trimLeft().startsWith('mutation'),
    );
    void expectUnselected() {
      check(selection.state.isEmpty, 'Field selection must be empty');
      check(selection.state.sector == null, 'No sector may be selected');
      check(!selection.state.selecting, 'Select mode must be off');
    }

    Future<void> recovery() => tap(layoutRecovery, 'Layout recovery');
    await tap(find.byKey(TestIds.key(TestIds.constellationFitAll)), 'Fit all');
    expectUnselected();
    await tap(fieldArrange, 'camera Arrange');
    await waitFor(
      'Arranging with Undo and Redo',
      () =>
          selection.state.arranging &&
          arrangementUndo.hitTestable().evaluate().length == 1 &&
          arrangementRedo.hitTestable().evaluate().length == 1,
    );
    check(
      live.widget<IconButton>(arrangementUndo).onPressed == null,
      'Undo must be disabled on a fresh Field',
    );
    check(
      live.widget<IconButton>(arrangementRedo).onPressed == null,
      'Redo must be disabled on a fresh Field',
    );
    await recovery();
    for (final label in recoveryLabels(copy)) {
      await waitFor(label, () => find.text(label).evaluate().length == 1);
    }
    check(
      automaticLayoutEntry(copy).evaluate().length == 1,
      'Expected one entry for automatic layout actions alongside Layout history',
    );
    await tap(find.text(copy.constellationSaveFavourite), 'Save favourite');
    await waitFor(
      'favourite saved',
      () => mutations().any(
        (entry) =>
            entry['operation'] == 'ConstellationLayoutSnapshotSave' &&
            entry['completed'] == true &&
            entry['failed'] == false,
      ),
    );

    final initial = anchors();
    final depthBeforeDrag = history.length;
    final graphId = 'fp:${person.id}';
    final start = positions()[graphId]!;
    // Set up two acknowledged gestures through the normal Field placement
    // path, then use the visible buttons. Both history directions are live
    // when Cancel and text undo are tested (not an empty-stack no-op).
    for (final (index, delta) in [
      const Offset(45, 28),
      const Offset(90, 56),
    ].indexed) {
      final before = anchors()[person];
      cubit.beginDragExisting(target: person);
      await cubit.onExistingNodeDrop(
        target: person,
        sceneCentre: start + delta,
      );
      await waitFor(
        'placement ${index + 1} acknowledged',
        () =>
            !cubit.state.hasPendingPlacementWrite &&
            anchors()[person] != before &&
            history.length == depthBeforeDrag + index + 1,
      );
    }
    final movedTwice = anchors();
    await tap(arrangementUndo, 'Undo');
    await waitFor(
      'Undo acknowledgement',
      () =>
          history.length == depthBeforeDrag + 1 &&
          cubit.canRedoArrangement &&
          !cubit.state.hasPendingPlacementWrite &&
          !mapEquals(anchors(), movedTwice),
    );
    final moved = anchors();
    await tap(arrangementRedo, 'Redo');
    await waitFor(
      'Redo acknowledgement',
      () =>
          history.length == depthBeforeDrag + 2 &&
          !cubit.state.hasPendingPlacementWrite &&
          mapEquals(anchors(), movedTwice),
    );
    await tap(arrangementUndo, 'Undo again');
    await waitFor(
      'both Undo and Redo available',
      () =>
          history.length == depthBeforeDrag + 1 &&
          cubit.canUndoArrangement &&
          cubit.canRedoArrangement &&
          !cubit.state.hasPendingPlacementWrite &&
          mapEquals(anchors(), moved),
    );
    await live.pump(const Duration(milliseconds: 400));
    final beforePreview = positions();
    check(
      !mapEquals(moved, initial),
      'The gesture must change the layout before testing Cancel',
    );
    expectUnselected();
    final originalStack = stack();
    probe.clear();
    void expectUnchanged() {
      check(
        stack() == originalStack,
        'Undo/Redo flags, depth and entries must stay unchanged',
      );
      check(
        mapEquals(anchors(), moved),
        'Confirmed anchors must stay unchanged',
      );
      check(
        mutations().isEmpty,
        'Unexpected GraphQL mutations: ${mutations().map((entry) => entry['operation']).toList()}',
      );
    }

    await recovery();
    await tap(find.text(copy.constellationLayoutHistory), 'Layout history');
    final sheet = find.byType(ConstellationLayoutHistorySheet);
    await tap(
      find.widgetWithText(ListTile, copy.constellationFavouriteLayout),
      'favourite snapshot',
    );
    await waitFor(
      'history preview positions',
      () => !mapEquals(positions(), beforePreview),
    );
    expectUnchanged();
    await tap(
      find.descendant(of: sheet, matching: find.text(copy.buttonCancel)),
      'Cancel history',
    );
    await waitFor(
      'history closed and original positions restored',
      () => sheet.evaluate().isEmpty && mapEquals(positions(), beforePreview),
    );
    expectUnchanged();

    await recovery();
    await tap(automaticLayoutEntry(copy), 'automatic layout submenu');
    for (final label in automaticLayoutLabels(copy)) {
      final command = find.text(label);
      await waitFor(label, () => command.evaluate().length == 1);
      await live.ensureVisible(command);
      check(
        command.hitTestable().evaluate().length == 1,
        '$label must be reachable in the automatic layout menu',
      );
    }
    await tap(
      find.text(copy.constellationRearrangeEveryone),
      'Rearrange everyone',
    );
    final preview = find.byType(ConstellationRearrangePreviewBar);
    await waitFor(
      'automatic preview moves people',
      () =>
          preview.evaluate().isNotEmpty &&
          !mapEquals(positions(), beforePreview),
    );
    expectUnchanged();
    await tap(
      find.descendant(of: preview, matching: find.text(copy.buttonCancel)),
      'Cancel automatic preview',
    );
    await waitFor(
      'preview closed and original positions restored',
      () => preview.evaluate().isEmpty && mapEquals(positions(), beforePreview),
    );
    expectUnchanged();
    expectUnselected();

    await tap(fieldExit, 'Exit Arranging');
    await waitFor('Arranging exited', () => !selection.state.arranging);
    Future<void> checkTextOnly(Finder input, String surface) async {
      EditableText? editor() =>
          input.evaluate().singleOrNull?.widget as EditableText?;
      await waitFor(
        '$surface input focused',
        () => editor()?.focusNode.hasFocus == true,
      );
      check(
        editor()!.controller.text.isEmpty,
        '$surface must start with an empty query',
      );
      await live.pump(const Duration(milliseconds: 600));
      keys('type-field-query');
      await waitFor(
        '$surface native text edit',
        () => editor()?.controller.text == 'a',
      );
      await live.pump(const Duration(milliseconds: 600));
      keys('undo-field-edit');
      await waitFor(
        '$surface Ctrl+Z edits only text',
        () => editor()?.controller.text == '',
      );
      expectUnchanged();
      keys('redo-field-edit');
      await waitFor(
        '$surface Ctrl+Shift+Z edits only text',
        () => editor()?.controller.text == 'a',
      );
      expectUnchanged();
    }

    await tap(fieldButton('search'), 'Field search');
    await checkTextOnly(fieldSearchInput, 'Field search');
    final searchRoute = ModalRoute.of(live.element(fieldSearchInput));
    final searchBack = find.byElementPredicate(
      (element) =>
          element.widget is BackButton && ModalRoute.of(element) == searchRoute,
      description: 'the Field search route’s Back button',
    );
    await tap(searchBack, 'Back from Field search');
    await waitFor(
      'Field search dismissed',
      () => fieldSearchInput.evaluate().isEmpty,
    );
    final viewSwitch = fieldButton('view_mode');
    await tap(
      live.widget(viewSwitch) is IconButton
          ? viewSwitch
          : find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics &&
                  widget.properties.identifier ==
                      TestIds.constellationAppBarViewModeText,
              description: 'the List segment of the Field view switch',
            ),
      'List view',
    );
    final listSearch = find.byKey(const Key('constellation.text.search'));
    final listEditor = find.descendant(
      of: listSearch,
      matching: find.byType(EditableText),
    );
    await tap(listEditor, 'List search');
    await checkTextOnly(listEditor, 'List search');
    expectUnselected();
    result['finished'] = true;
  } on Object catch (error, stack) {
    result['error'] = '$error\n$stack';
  } finally {
    probe.dispose();
    publish(_result, result);
  }
}
