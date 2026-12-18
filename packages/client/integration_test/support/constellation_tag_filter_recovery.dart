import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/domain/constellation_field_unread_glow.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';
import 'package:tentura/features/constellation/ui/widget/field_hidden_items_sheet_frame.dart';
import 'package:tentura/features/people_tags/domain/entity/people_tags_entities.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'browser_graphql_transport_probe.dart';
import 'browser_history.dart';
import 'e2e_test_helpers.dart';

const _inspection = 'fieldTagFilterInspection';
const _result = 'fieldTagFilterResult';
const _input = 'fieldTagFilterInput';
const _marker = 'data-field-tag-filter-before-reload';

bool get isTagFilterInspection =>
    Uri.base.queryParameters.containsKey(_inspection);

final _advanced = find.byKey(ConstellationTagRow.modeToggleKey);
Finder _id(String id) => find.byKey(TestIds.key(id));
Finder _key(String key) => find.byKey(Key(key));

void registerTagFilterRecoveryTests() {
  for (final (size, locale, device) in const [
    (Size(320, 568), kLocalePreferenceRu, 'touch'),
    (Size(375, 667), kLocalePreferenceRu, 'touch'),
    (Size(1280, 800), kLocalePreferenceEn, 'mouse'),
  ]) {
    testWidgets(
      'After browser reload, tag rules and hidden-item recovery work at $size $locale',
      (tester) async {
        e2eDrainExceptions = false;
        await launchApp(app.main);
        final fixture = await bootstrapWitnessFixture(
          runId: uniqueRunId('field-tag-filter'),
        );
        final title = uniqueRequestTitle('Borrow a ladder');
        await loginAs(tester, fixture.eveEmail);
        // An owned Request is eligible for the Field without relying on the
        // forwarding author's membership or visibility.
        final request = await createPublishedBeacon(title: title);
        await GetIt.I<ConstellationFieldHideCase>().hide(
          targetKind: ConstellationFieldTargetKind.request.wireValue,
          targetId: request,
        );
        final tags = GetIt.I<PeopleTagsCase>();
        final a = await tags.createTag(name: 'Tools');
        final b = await tags.createTag(name: 'Neighbours');
        await tags.applyMembership([
          for (final tag in [a, b])
            PersonTagMemberOp(
              tagId: tag.id,
              personId: fixture.carolUserId,
              add: true,
            ),
        ]);
        final settings = GetIt.I<SettingsCubit>();
        final previousLocale = settings.state.localePreference;
        addTearDown(() => settings.setLocalePreference(previousLocale));
        await settings.setLocalePreference(locale);
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBounded(tester);

        // The live app boots in a separate, sized document. Resizing the test
        // binding or running app.main twice in the driver page is not a reload.
        final frame = web.HTMLIFrameElement()
          ..style.cssText =
              'position:fixed;top:0;left:0;border:0;z-index:1000;'
              'width:${size.width}px;height:${size.height}px'
          ..src = Uri.base
              .replace(
                queryParameters: {
                  _inspection: jsonEncode({
                    'viewer': fixture.eveUserId,
                    'author': fixture.carolUserId,
                    'title': title,
                    'request': request,
                    'device': device,
                    'a': a.id,
                    'b': b.id,
                    'aName': a.name,
                    'bName': b.name,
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
          label: 'sized Field document ready to reload',
          timeout: const Duration(seconds: 45),
        );
        expect(child.innerWidth, size.width);
        expect(child.innerHeight, size.height);
        child.document.documentElement!.setAttribute(_marker, '');
        child.location.reload();
        final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
        final deadline = DateTime.now().add(const Duration(seconds: 100));
        var sent = 0;
        String? report;
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
          if (child.document.documentElement?.hasAttribute(_marker) != false) {
            continue;
          }
          report = read(_result);
          if (report != null && report != 'ready') break;
          final input = read(_input);
          if (input == null) continue;
          final event = jsonDecode(input) as Map<String, dynamic>;
          final step = event['step'] as int;
          if (step <= sent) continue;
          sent = step;
          // Chrome's host viewport can be smaller than the sized app frame.
          // Pan the frame to dispatch an in-viewport event without changing
          // the reloaded document's viewport or using synthetic Flutter taps.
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
                switch (event['kind']) {
                  'keyboard' => 'activate-field-rule',
                  _ => 'tap-reloaded-field-preview',
                },
                {
                  'device': device,
                  if (event['x'] case final num x)
                    'x': (bounds.left + x).round(),
                  if (event['y'] case final num y)
                    'y': (bounds.top + y).round(),
                },
              )
              .timeout(const Duration(seconds: 15));
        }
        expect(
          report,
          isNot(anyOf(isNull, 'ready')),
          reason: 'Reloaded Field did not report a journey result',
        );
        final result = jsonDecode(report!) as Map<String, dynamic>;
        expect(
          result['error'],
          isNull,
          reason: 'Reloaded Field journey: $result',
        );
        expect(result['navigation'], 'reload');
        expect(result['width'], size.width);
        expect(result['height'], size.height);
        expect(result['locale'], locale);
        expect(result['viewer'], fixture.eveUserId);
        expect(
          result['writes'],
          isEmpty,
          reason: 'lens controls and tag layout are read-only',
        );
        expect(result['failures'], isEmpty);
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}

/// Runs in the reloadable browser document, without the test binding.
Future<void> inspectTagFilterAfterReload() async {
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    web.window.setProperty(_result.toJS, 'ready'.toJS);
    return;
  }
  void publish(String key, Object value) =>
      web.window.setProperty(key.toJS, jsonEncode(value).toJS);
  final probe = BrowserGraphqlTransportProbe()..install();
  try {
    final fixture = (jsonDecode(Uri.base.queryParameters[_inspection]!) as Map)
        .cast<String, String>();
    await app.main();
    final live = LiveWidgetController(WidgetsBinding.instance);
    Future<void> wait(String label, bool Function() condition) async {
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      do {
        await live.pump(const Duration(milliseconds: 80));
        if (condition()) return;
      } while (DateTime.now().isBefore(deadline));
      throw StateError('Timed out waiting for $label at ${browserRoute()}');
    }

    var step = 0;
    Future<void> tap(Finder control) async {
      await wait('$control in tree', () => control.evaluate().length == 1);
      await live.ensureVisible(control);
      await wait(
        'reachable $control',
        () => control.hitTestable().evaluate().length == 1,
      );
      final bounds = web.document
          .querySelector('flutter-view')!
          .getBoundingClientRect();
      final point = live.getCenter(control);
      publish(_input, {
        'step': ++step,
        'kind': 'pointer',
        'x': bounds.left + point.dx,
        'y': bounds.top + point.dy,
      });
      await live.pump(const Duration(milliseconds: 450));
    }

    final body = find.byType(ConstellationBody);
    ConstellationCubit? currentField() =>
        body.evaluate().firstOrNull?.read<ConstellationCubit>();
    await wait('live Field for the isolated viewer', () {
      final field = currentField();
      return field?.viewerId == fixture['viewer'] &&
          field?.fieldPersonById(fixture['author']!) != null;
    });
    final field = currentField()!
      ..setViewMode(ConstellationViewMode.map)
      ..dismissFieldHoldHint();
    final context = live.element(body);
    final l10n = L10n.of(context)!;
    final size = MediaQuery.sizeOf(context);
    final locale = Localizations.localeOf(context).languageCode;
    final request = fixture['request']!;
    if (field.requestById(request) != null) {
      throw StateError('Request should start hidden');
    }

    final filters = _key('constellation.app_bar.filters');
    if (filters.hitTestable().evaluate().isNotEmpty) {
      await tap(filters);
    } else {
      await tap(_key('constellation.app_bar.more'));
      await tap(_key('constellation.app_bar.more.filters'));
    }
    await tap(_id(TestIds.constellationHiddenByYouRow));
    final item = find.ancestor(
      of: find.text(fixture['title']!),
      matching: find.byType(HiddenItemRow),
    );
    await tap(
      find.descendant(
        of: item,
        matching: _id(TestIds.constellationHiddenByYouShow),
      ),
    );
    await wait(
      'restored Request leaves the hidden sheet after the server acknowledges it',
      () =>
          item.evaluate().isEmpty &&
          probe.entries.any(
            (entry) =>
                entry['operation'] == 'FieldUnhide' &&
                (entry['variables'] as Map)['targetId'] == request &&
                entry['completed'] == true &&
                entry['failed'] == false &&
                (entry['response'] as Map)['errors'] == null &&
                ((entry['response'] as Map)['data'] as Map)['fieldUnhide'] ==
                    true,
          ),
    );
    Navigator.of(
      live.element(find.text(l10n.constellationHiddenByYouTitle)),
    ).pop();
    await live.pump(const Duration(milliseconds: 350));
    Navigator.of(live.element(find.text(l10n.constellationFiltersTitle))).pop();
    await live.pump(const Duration(milliseconds: 350));

    await wait(
      'restored Request returns to the loaded Field map',
      () => field.graphController.renderSnapshot.topology.nodesById.containsKey(
        constellationFieldBeaconGraphId(request),
      ),
    );

    await wait(
      'completed Field request in the transport probe',
      () => probe.fieldReads.any(
        (entry) => entry['completed'] == true && entry['failed'] == false,
      ),
    );
    probe.clear();
    final lens = context.read<ConstellationTagLensCubit>();
    final graph = field.graphController;
    final a = fixture['a']!;
    final b = fixture['b']!;
    final failures = <String>[];
    void check(bool passed, String message) {
      if (!passed) failures.add(message);
    }

    Finder chip(String key) => find.descendant(
      of: find.byType(ConstellationTagRow),
      matching: find.text(fixture[key]!),
    );
    bool showing(Finder finder) => finder.hitTestable().evaluate().length == 1;
    void rule(ConstellationTagFilterMode expected, String label) {
      check(
        lens.state.mode == expected,
        'expected rule $expected, found ${lens.state.mode}',
      );
      check(showing(find.text(label)), 'active rule should show $label');
    }

    check(_advanced.evaluate().isEmpty, 'no Advanced control with no tags');
    await tap(chip('aName'));
    await wait('first tag selected', () => lens.state.selectedOwn.contains(a));
    check(_advanced.evaluate().isEmpty, 'no Advanced control with one tag');
    await tap(chip('bName'));
    await wait('second tag selected', () => lens.state.selectedOwn.contains(b));
    rule(ConstellationTagFilterMode.or, l10n.constellationTagModeOr);

    // Test keyboard activation from the button's own focus node. Tab order
    // across the entire Field is not part of this test.
    bool onAdvanced(FocusNode? node) {
      var inside = false;
      node?.context?.visitAncestorElements((element) {
        inside = element.widget.key == ConstellationTagRow.modeToggleKey;
        return !inside;
      });
      return inside;
    }

    final focus = FocusManager.instance.rootScope.descendants
        .where(
          (node) =>
              !node.skipTraversal && node.canRequestFocus && onAdvanced(node),
        )
        .lastOrNull;
    if (focus == null) throw StateError('Advanced is not keyboard focusable');
    // Focus the iframe's browser window as well as Flutter's control.
    web.window.focus();
    focus.requestFocus();
    await wait(
      'Advanced focus',
      () => onAdvanced(FocusManager.instance.primaryFocus),
    );
    publish(_input, {'step': ++step, 'kind': 'keyboard'});
    await wait(
      'Enter switches to intersection',
      () => lens.state.mode == ConstellationTagFilterMode.and,
    );
    rule(ConstellationTagFilterMode.and, l10n.constellationTagModeAnd);

    final author = fixture['author']!;
    final nodeId = 'fp:$author';
    Map<String, Offset?> scene() => {
      for (final id in graph.renderSnapshot.topology.nodesById.keys)
        id: graph.getPositionOrNullForId(id),
    };
    await wait(
      'settled main Field',
      () =>
          field.fieldInitialFrameCompletedForTest &&
          !graph.isLayoutSettling &&
          graph.getPositionOrNullForId(nodeId) != null,
    );
    final main = scene();
    final open = find.text(l10n.constellationTagViewOpen);
    final exit = _key('constellation-tag-view-exit');
    await tap(open);
    await wait(
      'tag view opens and settles for $size',
      () =>
          field.state.tagView != null &&
          !graph.isLayoutSettling &&
          graph.getPositionOrNullForId(nodeId) != null,
    );
    final temporary = scene();
    await tap(exit);
    await wait(
      'main Field returns',
      () => field.state.tagView == null && !graph.isLayoutSettling,
    );
    check(
      mapEquals(scene(), main),
      'return must preserve all main Field positions',
    );
    check(
      setEquals(lens.state.selectedOwn, {a, b}) &&
          lens.state.mode == ConstellationTagFilterMode.and,
      'return must preserve both tags and intersection',
    );
    await tap(open);
    await wait(
      'same tag view opens again and settles for $size',
      () =>
          field.state.tagView != null &&
          !graph.isLayoutSettling &&
          graph.getPositionOrNullForId(nodeId) != null,
    );
    check(
      mapEquals(scene(), temporary),
      're-entering must restore the temporary layout',
    );
    await tap(exit);
    await wait(
      'main Field returns again',
      () => field.state.tagView == null && !graph.isLayoutSettling,
    );

    await tap(_advanced);
    await wait(
      'pointer switches to union',
      () => lens.state.mode == ConstellationTagFilterMode.or,
    );
    await tap(_advanced);
    await wait(
      'pointer switches to intersection',
      () => lens.state.mode == ConstellationTagFilterMode.and,
    );
    await tap(chip('bName'));
    await wait(
      'only one tag remains',
      () => !lens.state.selectedOwn.contains(b),
    );
    check(_advanced.evaluate().isEmpty, 'Advanced disappears with one tag');
    check(
      lens.state.mode == ConstellationTagFilterMode.or,
      'one tag must reset intersection',
    );
    await tap(chip('bName'));
    await wait(
      'second tag reselected',
      () => lens.state.selectedOwn.contains(b),
    );
    rule(ConstellationTagFilterMode.or, l10n.constellationTagModeOr);

    // Clear/Select all and drag are covered against recording stores by the
    // tag-view widget test. The browser probe covers this real lens journey.
    await live.pump(const Duration(milliseconds: 500));
    final mutations = RegExp(
      r'\b(?:PersonTagMembersApply|PersonTagRestore|ConstellationAnchors\w+|ConstellationLayout\w+|ConstellationTagMagnet\w+)\b',
    );
    publish(_result, {
      'navigation': navigation.type,
      'width': size.width,
      'height': size.height,
      'locale': locale,
      'viewer': field.viewerId,
      'failures': failures,
      'writes': [
        for (final entry in probe.entries)
          if ((entry['query'] as String).trimLeft().startsWith('mutation') &&
              mutations.hasMatch(entry['operation'] as String))
            entry['operation'],
      ],
    });
  } catch (error, stack) {
    publish(_result, {'error': '$error\n$stack'});
  } finally {
    probe.dispose();
  }
}
