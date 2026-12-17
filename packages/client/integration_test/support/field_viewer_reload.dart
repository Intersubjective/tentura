import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_state.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_text_view.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/main.dart' as app;
import 'package:web/web.dart' as web;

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
  final String result;
  try {
    await app.main();
    result = await _captureFieldSnapshot().timeout(
      const Duration(seconds: 55),
    );
  } on Object catch (error, stack) {
    web.window.setProperty(
      _snapshot.toJS,
      jsonEncode({'error': 'Field inspection failed: $error\n$stack'}).toJS,
    );
    return;
  }
  web.window.setProperty(_snapshot.toJS, result.toJS);
}

Future<String> _captureFieldSnapshot() async {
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
    if (!context.mounted || field.isClosed || field.shownField == null)
      continue;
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

class FieldViewerReload {
  FieldViewerReload(this.size, this.locale) {
    _frame
      ..style.cssText =
          'position:fixed;top:0;left:0;border:0;pointer-events:none;width:${size.width}px;height:${size.height}px'
      ..src = Uri.base
          .replace(
            queryParameters: {_inspection: '1'},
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

  Future<void> reloadAndCheckViewer(
    String viewer,
    List<String> ids,
    String note,
  ) async {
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
