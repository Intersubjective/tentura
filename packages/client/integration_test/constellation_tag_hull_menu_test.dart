import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:force_directed_graphview/force_directed_graphview.dart'
    show GraphView;
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_hull_layer.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/fixtures/field_choose_caller.dart';
import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';
import 'support/field_tag_menu.dart';

const _inspection = 'fieldHullInspection';
const _result = 'fieldHullResult';
const _input = 'fieldHullInput';
const _name = 'Sailing';

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_inspection)) return _inspect();
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (size, locale) in const [
    (Size(375, 667), kLocalePreferenceRu),
    (Size(320, 568), kLocalePreferenceRu),
    (Size(1280, 800), kLocalePreferenceEn),
  ]) {
    testWidgets(
      'Reloaded Field $size $locale: blue tag, Browse pan and menu, Choose and label activation',
      (tester) async {
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final fixture = await bootstrapWitnessFixture(
          runId: uniqueRunId('field-hull-menu'),
        );
        await loginAs(tester, fixture.aliceEmail);
        final settings = GetIt.I<SettingsCubit>();
        final previous = settings.state.localePreference;
        addTearDown(() => settings.setLocalePreference(previous));
        await settings.setLocalePreference(locale);
        final tags = GetIt.I<PeopleTagsCase>();
        final tag = await tags.createTag(name: _name, color: 5);
        final members = [fixture.bobUserId, fixture.carolUserId];
        await tags.applyMembership([
          for (final id in members)
            PersonTagMemberOp(tagId: tag.id, personId: id, add: true),
        ]);
        for (final (index, id) in members.indexed) {
          await upsertConstellationAnchor(
            targetKind: 'PERSON',
            targetId: id,
            xUnits: index == 0 ? -0.6 : 0.6,
            yUnits: 1.2,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBounded(tester);

        // As in the Field filter recovery journey, keep the driver alive and
        // hard-reload a separate document *after* applying the viewport size.
        final frame = web.HTMLIFrameElement()
          ..style.cssText =
              'position:fixed;top:0;left:0;border:0;z-index:1000;'
              'width:${size.width}px;height:${size.height}px'
          ..src = Uri.base
              .replace(
                queryParameters: {
                  _inspection: jsonEncode({
                    'viewer': fixture.aliceUserId,
                    'tag': tag.id,
                    'bob': members.first,
                    'carol': members.last,
                  }),
                },
                fragment: kPathConstellation,
              )
              .toString();
        web.document.body!.appendChild(frame);
        addTearDown(() => frame.parentNode?.removeChild(frame));
        final child = frame.contentWindow!;
        String? read(String key) =>
            child.getProperty<JSString?>(key.toJS)?.toDart;
        await pumpUntil(
          tester,
          () => read(_result) == 'ready',
          label: 'sized Field document',
          timeout: const Duration(seconds: 45),
        );
        child.location.reload();
        final deadline = DateTime.now().add(const Duration(seconds: 90));
        var sent = 0;
        String? report;
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 80));
          report = read(_result);
          if (report != null && report != 'ready') break;
          final input = read(_input);
          if (input == null) continue;
          final event = jsonDecode(input) as Map<String, dynamic>;
          final step = event['step'] as int;
          if (step <= sent) continue;
          sent = step;
          // The driver dispatches real Chrome input, not a pixel comparison.
          if ((event['x'], event['y']) case (final num x, final num y)) {
            frame.style
              ..left =
                  '${x < web.window.innerWidth ? 0 : web.window.innerWidth ~/ 2 - x}px'
              ..top =
                  '${y < web.window.innerHeight ? 0 : web.window.innerHeight ~/ 2 - y}px';
          }
          final bounds = frame.getBoundingClientRect();
          await binding
              .takeScreenshot(
                (event['pan'] as String?) ??
                    (event['x'] == null
                        ? 'activate-field-rule'
                        : 'tap-reloaded-field-preview'),
                {
                  if (event['code'] case final String code) 'code': code,
                  'device': size.width < 600 ? 'touch' : 'mouse',
                  if (event['x'] case final num x)
                    'x': (bounds.left + x).round(),
                  if (event['y'] case final num y)
                    'y': (bounds.top + y).round(),
                },
              )
              .timeout(const Duration(seconds: 15));
          child.setProperty('hullInputDone'.toJS, step.toJS);
        }
        expect(
          report,
          isNot(anyOf(isNull, 'ready')),
          reason: 'the reloaded Field reports its result',
        );
        final result = jsonDecode(report!) as Map<String, dynamic>;
        expect(result['error'], isNull, reason: '$result');
        expect(result['navigation'], 'reload');
        expect(result['width'], size.width);
        expect(result['height'], size.height);
        expect(result['locale'], locale);
        expect(result['chip'], 5);
        expect(result['hull'], 5);
        expect(result['confirmed'], [fixture.carolUserId]);
        expect(result['menus'], 4);
        expect(result['memberships'], isEmpty);
        expect(result['anchors'], locale == kLocalePreferenceEn ? 1 : 0);
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}

// Runs outside the test binding in the reloaded document. Report failures
// back to the driver instead of letting it wait for an unreported exception.
Future<void> _inspect() async {
  final nav =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (nav.type != 'reload') {
    web.window.setProperty(_result.toJS, 'ready'.toJS);
    return;
  }
  void publish(String key, Object value) =>
      web.window.setProperty(key.toJS, jsonEncode(value).toJS);
  final network = BrowserGraphqlTransportProbe()..install();
  try {
    final args = (jsonDecode(Uri.base.queryParameters[_inspection]!) as Map)
        .cast<String, String>();
    final bob = args['bob']!;
    final carol = args['carol']!;
    final id = args['tag']!;
    await app.main();
    final live = LiveWidgetController(WidgetsBinding.instance);
    Future<void> wait(String label, bool Function() ready) async {
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      do {
        await live.pump(const Duration(milliseconds: 80));
        if (ready()) return;
      } while (DateTime.now().isBefore(deadline));
      throw StateError('Expected $label');
    }

    var step = 0;
    Future<void> input(Offset? point, {String? code, String? pan}) async {
      publish(_input, {
        'step': ++step,
        'x': point?.dx,
        'y': point?.dy,
        'code': code,
        'pan': pan,
      });
      await wait(
        'browser input $step',
        () =>
            web.window
                .getProperty<JSNumber?>('hullInputDone'.toJS)
                ?.toDartInt ==
            step,
      );
      await live.pump(const Duration(milliseconds: 450));
    }

    final body = find.byType(ConstellationBody);
    ConstellationCubit? current() =>
        body.evaluate().firstOrNull?.read<ConstellationCubit>();
    await wait(
      'isolated viewer',
      () =>
          current()?.viewerId == args['viewer'] &&
          current()?.fieldPersonById(bob) != null,
    );
    final field = current()!
      ..setViewMode(ConstellationViewMode.map)
      ..dismissFieldHoldHint();
    final graph = field.graphController;
    final context = live.element(body);
    final selection = maybeConstellationSelection(context)!;
    final locale = Localizations.localeOf(context).languageCode;
    final size = MediaQuery.sizeOf(context);
    final chip = fieldTagChip(_name);
    await wait(
      'reloaded chip and members',
      () =>
          chip.evaluate().isNotEmpty &&
          graph.getPositionOrNullForId('fp:$bob') != null &&
          graph.getPositionOrNullForId('fp:$carol') != null,
    );
    await live.pump(const Duration(milliseconds: 900));
    // Fitting two distant pins on a narrow phone can shrink the entire
    // disc into the node's minimum touch target. Centre Bob at normal zoom.
    graph.fitToRect(
      Rect.fromCircle(
        center: graph.getPositionOrNullForId('fp:$bob')!,
        radius: 96,
      ),
      padding: 0,
      minScale: 1,
      maxScale: 1,
    );
    await live.pump(const Duration(milliseconds: 350));
    final layer = find.byType(ConstellationTagHullLayer);
    ConstellationTagHullLayer hulls() =>
        live.widget<ConstellationTagHullLayer>(layer);
    final hullColor = hulls().tags.singleWhere((t) => t.id == id).color;
    final chipColor = live.widget<PersonTagChip>(chip).colorIndex;
    if (chipColor != 5 || hullColor != 5) {
      throw StateError('reloaded swatches: chip=$chipColor hull=$hullColor');
    }
    final viewer = find.byType(InteractiveViewer);
    Offset project(Offset scene) =>
        live.getTopLeft(viewer) + graph.sceneToViewportLocal(scene);
    final position = graph.getPositionOrNullForId('fp:$bob')!;
    // Two members paint separate discs. QA peers can have another marker
    // or a name above Bob. Pick an empty patch once and reuse it after pan.
    bool isEmptyAt(Offset scene) {
      final view = live.widget<GraphView<Object?, Object?>>(
        find.byWidgetPredicate((w) => w is GraphView<Object?, Object?>),
      );
      // Include a margin for the rounding of browser input to whole pixels.
      final local = graph.sceneToViewportLocal(scene);
      for (final dx in [-2.0, 0.0, 2.0]) {
        for (final dy in [-2.0, 0.0, 2.0]) {
          final point = graph.viewportLocalToScene(local + Offset(dx, dy));
          if ((point - position).distance >= kConstellationTagHullPadding ||
              view.nodeTapHitTester!(point, field.orderedNodeIdsForPaint()) !=
                  null ||
              field.mapNodeAtSceneCentre(point) != null) {
            return false;
          }
        }
      }
      return true;
    }

    final interior =
        [
          for (final direction in const [
            Offset(0, -1),
            Offset(.6, -.8),
            Offset(-.6, -.8),
            Offset(1, 0),
            Offset(-1, 0),
            Offset(.8, .6),
            Offset(-.8, .6),
          ])
            position + direction * (kConstellationTagHullPadding * .88),
        ].firstWhere(
          (p) =>
              live.getRect(viewer).deflate(8).contains(project(p)) &&
              isEmptyAt(p),
        );
    Offset emptyPoint() {
      if (!isEmptyAt(interior)) {
        throw StateError('hull point now overlaps a node');
      }
      return project(interior);
    }

    network.clear();
    final start = emptyPoint();
    final otherPosition = graph.getPositionOrNullForId('fp:$carol');
    final device = size.width < 600 ? 'touch' : 'mouse';
    await input(start, pan: 'start-field-pan');
    final before = project(interior);
    final lifted = hulls().liftedTagId;
    await input(start, pan: 'finish-field-pan');
    final travel = project(interior) - before;
    if ((travel - const Offset(16, 8)).distance > 1 ||
        lifted != null ||
        hulls().liftedTagId != null) {
      throw StateError(
        '$device drag should pan by (16, 8) without lift: $travel',
      );
    }
    if (tagMenuFaces.evaluate().isNotEmpty ||
        graph.getPositionOrNullForId('fp:$bob') != position ||
        graph.getPositionOrNullForId('fp:$carol') != otherPosition ||
        network.applies.isNotEmpty ||
        network.entries.any((e) => e['operation'] == 'PersonTagMembersApply')) {
      throw StateError(
        '$device pan moved a person, wrote data or opened a menu',
      );
    }
    final caller = ConstellationAnchorTarget.person(carol);
    // Field currently exposes Choose to callers as a transaction, not a
    // routed picker. Observe the actual screen's browser history round trip.
    final original = {caller};
    final url = web.window.location.href;
    final previous = selection.state;
    final result = beginFieldChoose(selection, original);
    await wait(
      'Choose owns Back',
      () => web.window.history.state.dartify() == '',
    );
    await live.pump(const Duration(milliseconds: 300));
    await input(emptyPoint());
    final pending = pendingFieldPicks(selection);
    if (tagMenuFaces.evaluate().isNotEmpty ||
        pending == null ||
        pending.length != 1 ||
        !pending.contains(caller)) {
      throw StateError('incidental hull tap in Choose: $pending');
    }
    confirmFieldChoose(selection);
    final confirmed = await result.timeout(const Duration(seconds: 3));
    await wait(
      'Field restored on confirmation',
      () =>
          web.window.history.state.dartify() != '' &&
          web.window.location.href == url &&
          current() == field &&
          selection.state == previous,
    );
    if (confirmed == null ||
        confirmed.length != 1 ||
        !confirmed.contains(caller) ||
        original.length != 1 ||
        !original.contains(caller)) {
      throw StateError('unexpected Choose result: $confirmed for $original');
    }
    await live.pump(const Duration(milliseconds: 350));
    var menus = 0;
    Future<void> checkMenu({bool close = true}) async {
      await wait(
        '$_name menu with members',
        () =>
            tagMenuTitle(_name).evaluate().length == 1 &&
            tagMenuFaces.evaluate().length == 1,
      );
      menus++;
      if (close) {
        Navigator.of(live.element(tagMenuFaces)).pop();
        await live.pump(const Duration(milliseconds: 500));
      }
    }

    await input(emptyPoint());
    await checkMenu();
    final label = fieldHullLabel(_name);
    await wait(
      'reachable tag label',
      () => label.hitTestable().evaluate().length == 1,
    );
    await input(live.getCenter(label));
    await checkMenu();
    for (final code in ['Enter', 'Space']) {
      await wait(
        'menu dismissed before $code',
        () => tagMenuFaces.evaluate().isEmpty,
      );
      final focus = Focus.of(live.element(label));
      web.window.focus();
      focus.requestFocus();
      await wait('focused label before $code', () => focus.hasPrimaryFocus);
      await input(null, code: code);
      await checkMenu(close: code == 'Enter' || locale != kLocalePreferenceEn);
    }
    if (network.applies.isNotEmpty) throw StateError('browsing wrote anchors');
    if (locale == kLocalePreferenceEn) {
      await input(live.getCenter(find.text('Move area')));
      await wait(
        'area lifted in Arrange',
        () => selection.state.arranging && hulls().liftedTagId == id,
      );
      await input(project(interior) + const Offset(80, 36));
      await wait(
        'completed area write',
        () => network.applies.any((entry) => entry['completed'] == true),
      );
      await live.pump(const Duration(seconds: 2));
    }
    publish(_result, {
      'navigation': nav.type,
      'width': size.width,
      'height': size.height,
      'locale': locale,
      'chip': chipColor,
      'hull': hullColor,
      'menus': menus,
      'confirmed': confirmed.map((t) => t.id).toList(),
      'anchors': network.applies.length,
      'memberships': network.entries
          .where((e) => e['operation'] == 'PersonTagMembersApply')
          .toList(),
    });
  } catch (error, stack) {
    publish(_result, {'error': '$error\n$stack'});
  } finally {
    network.dispose();
  }
}
