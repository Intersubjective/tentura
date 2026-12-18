import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_tag_lens_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_lens_panel.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_view_header.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:web/web.dart' as web;

import 'browser_graphql_transport_probe.dart';

const _inspection = 'fieldViewerInspection';
const _snapshot = 'fieldViewerSnapshot';
const _oldDocument = 'data-field-before-reload';

bool get isFieldInspection => Uri.base.queryParameters.containsKey(_inspection);

// Like the People reload test, run the real app in a separate document. A
// sized frame also gives the child the requested CSS viewport on desktop.
Future<void> launchFieldInspection() async {
  // The driver already has A's live Field open. Don't open a third copy
  // against the same browser database while the session is changing.
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    web.window.setProperty(_snapshot.toJS, 'ready'.toJS);
    return;
  }
  final magnets = Uri.base.queryParameters[_inspection] == 'magnets';
  final probe = magnets || Uri.base.queryParameters[_inspection] == 'trust'
      ? (BrowserGraphqlTransportProbe()..install())
      : null;
  final String result;
  try {
    await app.main();
    result = await _captureFieldSnapshot(magnets: magnets, probe: probe)
        .timeout(const Duration(seconds: 55));
  } on Object catch (error, stack) {
    web.window.setProperty(
      _snapshot.toJS,
      jsonEncode({'error': 'Field inspection failed: $error\n$stack'}).toJS,
    );
    return;
  }
  web.window.setProperty(_snapshot.toJS, result.toJS);
}

Future<String> _captureFieldSnapshot({
  required bool magnets,
  required BrowserGraphqlTransportProbe? probe,
}) async {
  // The caller bounds the whole capture; this only paces the magnet wait.
  final deadline = DateTime.now().add(const Duration(seconds: 55));
  final body = find.byType(ConstellationBody);
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final context = body.evaluate().firstOrNull;
    if (context == null) continue;
    final field = context.read<ConstellationCubit>();
    if (field.shownField == null || field.state.composition == null) continue;
    // A cold boot restores local data before the online refresh and the
    // visibility transaction finish. Inspect the settled Field, not the
    // first frame of the initial transition.
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!context.mounted || field.isClosed || field.shownField == null) {
      continue;
    }
    if (Uri.base.queryParameters[_inspection] == 'people') {
      field.setViewMode(ConstellationViewMode.map);
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted || field.graphController.isLayoutSettling) continue;
      final viewport = MediaQuery.sizeOf(context);
      final scene = field.graphController.renderSnapshot;
      final snapshot = jsonEncode({
        'width': viewport.width,
        'height': viewport.height,
        'viewer': field.viewerId,
        'locale': Localizations.localeOf(context).languageCode,
        'positions': {
          for (final person in field.shownField!.peers)
            if (scene.resolvePosition('fp:${person.id}') case final point?)
              person.id: [point.x, point.y],
        },
      });
      runApp(const SizedBox.shrink());
      await WidgetsBinding.instance.endOfFrame;
      await GetIt.I.reset();
      web.window.setProperty(_snapshot.toJS, snapshot.toJS);
      return;
    }
    if (magnets) {
      // A settled, empty response is also meaningful: report missing drops
      // rather than waiting for a pair of chips that will never arrive.
      final loaded = probe!.entries
          .where(
            (e) =>
                e['operation'] == 'ConstellationTagMagnets' &&
                e['completed'] == true &&
                e['failed'] == false,
          )
          .lastOrNull;
      if (loaded == null) continue;
      final saved =
          ((loaded['response'] as Map)['data']
                  as Map)['constellationTagMagnets']
              as List;
      field.setViewMode(ConstellationViewMode.map);
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) continue;
      final chips = find
          .descendant(
            of: find.byType(ConstellationTagMagnetLayer),
            matching: find.byType(PersonTagChip),
          )
          .hitTestable();
      if (chips.evaluate().length < saved.length &&
          DateTime.now().isBefore(
            deadline.subtract(const Duration(seconds: 5)),
          )) {
        continue;
      }
      final viewport = MediaQuery.sizeOf(context);
      final snapshot = jsonEncode({
        'width': viewport.width,
        'height': viewport.height,
        'viewer': field.viewerId,
        'locale': Localizations.localeOf(context).languageCode,
        'saved': saved.length,
        'chips': [
          for (final e in chips.evaluate()) (e.widget as PersonTagChip).name,
        ],
        'positions': {
          for (final MapEntry(:key, :value) in field.tagMagnets.entries)
            key: [value.dx, value.dy],
        },
      });
      probe.dispose();
      runApp(const SizedBox.shrink());
      await WidgetsBinding.instance.endOfFrame;
      await GetIt.I.reset();
      return snapshot;
    }
    if (probe != null) {
      final read = probe.fieldReads
          .where(
            (entry) =>
                entry['operation'] == 'ConstellationFieldFetch' &&
                entry['completed'] == true &&
                entry['failed'] == false,
          )
          .lastOrNull;
      if (read == null) continue;
      final response = read['response'] as Map;
      final data = response['data'] as Map;
      final peers = (data['constellationField'] as Map)['peers'] as List;
      final shown = field.shownField!.peers.map((p) => p.id).toSet();
      final trusted = [
        for (final peer in peers.cast<Map<String, Object?>>())
          if (shown.contains(peer['id']) &&
              (peer['autoTagKinds'] as List?)?.contains(1) == true)
            peer['id'],
      ];
      field.setViewMode(ConstellationViewMode.map);
      // The lens is screen-scoped. Select the same chip in the new document
      // rather than assuming that a filter is persisted across sessions.
      final lens = context.read<ConstellationTagLensCubit>();
      if (!lens.state.selectedAuto.contains(ConstellationAutoTagKind.iTrust)) {
        lens.toggleAuto(ConstellationAutoTagKind.iTrust);
      }
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      if (!context.mounted) continue;
      final viewport = MediaQuery.sizeOf(context);
      final inspection = <String, Object>{
        'width': viewport.width,
        'height': viewport.height,
        'locale': Localizations.localeOf(context).languageCode,
        'viewer': field.viewerId,
        'trusted': trusted,
        // Use the Field's contact names (including private aliases), but
        // choose the expected IDs only from the visible wire membership.
        'names': {for (final p in field.fieldPeople) p.id: p.name},
      };
      try {
        inspection.addAll(await _inspectTrustTag(L10n.of(context)!));
      } catch (error) {
        inspection['error'] = error.toString();
      }
      final snapshot = jsonEncode(inspection);
      probe.dispose();
      runApp(const SizedBox.shrink());
      await WidgetsBinding.instance.endOfFrame;
      await GetIt.I.reset();
      return snapshot;
    }
    final overlay = find.byType(PhantomContextPanel).evaluate().isNotEmpty;
    field.setViewMode(ConstellationViewMode.text);
    await WidgetsBinding.instance.endOfFrame;
    final list = find.descendant(
      of: find.byType(ConstellationTextView),
      matching: find.byType(ListView),
    );
    final scroll = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .evaluate()
        .firstOrNull;
    if (scroll == null) continue;
    // Wait for the list rows to rebuild after the graph-to-List change.
    await WidgetsBinding.instance.endOfFrame;
    await WidgetsBinding.instance.endOfFrame;
    if (!context.mounted || !scroll.mounted) continue;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!context.mounted || !scroll.mounted) continue;
    final search =
        find
                .byKey(const Key('constellation.text.search'))
                .evaluate()
                .single
                .widget
            as SearchBar;
    final viewport = MediaQuery.sizeOf(context);
    final snapshot = jsonEncode({
      'width': viewport.width,
      'height': viewport.height,
      'locale': Localizations.localeOf(context).languageCode,
      'viewer': field.viewerId,
      'ids': field.shownField!.mapPlaceholders.map((p) => p.id).toList(),
      'selected': field.state.selectedPhantomId,
      'overlay':
          overlay || find.byType(PhantomContextPanel).evaluate().isNotEmpty,
      'text': find
          .byType(Text, skipOffstage: false)
          .evaluate()
          .map((e) => (e.widget as Text).data)
          .whereType<String>()
          .toList(),
      'query': search.controller!.text,
      'pixels': ((scroll as StatefulElement).state as ScrollableState)
          .position
          .pixels,
      'canUndo': field.canUndoArrangement,
    });
    // Close the connection to the shared worker before removing the frame.
    runApp(const SizedBox.shrink());
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await GetIt.I.reset();
    return snapshot;
  }
}

// The reloaded document runs a live app, not the driver's test binding.
Future<Map<String, Object>> _inspectTrustTag(L10n l10n) async {
  final live = LiveWidgetController(WidgetsBinding.instance);
  Future<void> tap(Finder control) async {
    final target = control.hitTestable();
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (target.evaluate().isEmpty) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Cannot tap $control in the reloaded Field');
      }
      await live.pump(const Duration(milliseconds: 50));
    }
    await live.tap(target.first);
    await live.pump(const Duration(milliseconds: 300));
  }

  List<String> textIn(Finder scope) => live
      .widgetList<Text>(find.descendant(of: scope, matching: find.byType(Text)))
      .map((text) => text.data ?? text.textSpan!.toPlainText())
      .toList();

  final panel = find.byType(ConstellationTagLensPanel);
  final summary = textIn(panel);
  final requests = live.widget<ConstellationTagLensPanel>(panel).requestCount;
  await tap(find.text(l10n.constellationTagViewOpen));
  final header = find.byType(ConstellationTagViewHeader);
  final overflow = find.byKey(const Key('constellation-tag-view-overflow'));
  if (overflow.evaluate().isNotEmpty) await tap(overflow);
  await tap(find.text(l10n.constellationTagViewFind));
  final results = find.descendant(
    of: header,
    matching: find.byKey(const Key('constellation-tag-view-find-results')),
  );
  return {
    'summary': summary,
    'requests': requests,
    'header': textIn(header),
    'memberIds': [
      for (final p in live.widget<ConstellationTagViewHeader>(header).members)
        p.id,
    ],
    'resultsOpen': results.evaluate().isNotEmpty,
    'rows': textIn(results),
  };
}

class FieldViewerReload {
  FieldViewerReload(
    this.size,
    this.locale, {
    bool inspectPeople = false,
    bool inspectTrust = false,
    bool inspectMagnets = false,
  }) {
    _frame
      ..style.cssText =
          'position:fixed;top:0;left:0;border:0;pointer-events:none;width:${size.width}px;height:${size.height}px'
      ..src = Uri.base
          .replace(
            queryParameters: {
              _inspection: inspectPeople
                  ? 'people'
                  : inspectMagnets
                  ? 'magnets'
                  : inspectTrust
                  ? 'trust'
                  : '1',
            },
            fragment: kPathConstellation,
          )
          .toString();
    web.document.body!.appendChild(_frame);
  }
  final Size size;
  final String locale;
  final _frame = web.HTMLIFrameElement();
  void close() => _frame.remove();

  Future<String> _read({Duration? handshakeTimeout}) async {
    final deadline = handshakeTimeout == null
        ? null
        : DateTime.now().add(handshakeTimeout);
    while (_frame.isConnected &&
        (deadline == null || DateTime.now().isBefore(deadline))) {
      final child = _frame.contentWindow!;
      if (child.document.documentElement?.hasAttribute(_oldDocument) == false) {
        final json = child.getProperty<JSString?>(_snapshot.toJS);
        if (json != null) return json.toDart;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    fail(
      'Field inspection did not report from ${_frame.src}',
    );
  }

  Future<Map<String, dynamic>> reload(String viewer) async {
    expect(await _read(handshakeTimeout: const Duration(seconds: 60)), 'ready');
    final child = _frame.contentWindow!;
    expect(child.innerWidth, size.width);
    expect(child.innerHeight, size.height);
    child.document.documentElement!.setAttribute(_oldDocument, '');
    child.location.reload();
    // The browser runner bounds the cold navigation and app boot. Once the
    // app starts, the child owns the inspection deadline and reports either
    // the snapshot or its failure. A competing deadline here counts startup
    // against the child's inspection time and can expire before it can report.
    final data = jsonDecode(await _read()) as Map<String, dynamic>;
    if (data['error'] case final String error) fail(error);
    expect(data['width'], size.width);
    expect(data['height'], size.height);
    expect(data['locale'], locale);
    expect(data['viewer'], viewer);
    return data;
  }

  Future<void> reloadAndCheckViewer(
    String viewer,
    List<String> ids,
    String note,
  ) async {
    final data = await reload(viewer);
    expect((data['ids'] as List).where(ids.contains), isEmpty);
    expect(data['selected'], isNull);
    expect(data['overlay'], isFalse);
    expect(data['text'], isNot(contains(note)));
    expect(data['text'], isNot(contains(startsWith('Private contact'))));
    expect(data['query'], isEmpty);
    expect(data['pixels'], 0);
    expect(data['canUndo'], isFalse);
  }
}
