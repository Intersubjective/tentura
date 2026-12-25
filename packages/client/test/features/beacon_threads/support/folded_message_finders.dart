// What a reader can see of a long chat message, independent of how the text is
// folded (line limit, clipped box or a shortened string).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// `Line 01` … `Line NN`, each on its own line.
String numberedLines(int count, {int from = 1}) => [
  for (var i = from; i < from + count; i++) numberedLine(i),
].join('\n');

String numberedLine(int i) => 'Line ${i.toString().padLeft(2, '0')}';

/// Every paragraph inside [scope].
Iterable<(Element, RenderParagraph)> _paragraphs(Finder scope) sync* {
  for (final element
      in find
          .descendant(of: scope, matching: find.byType(RichText))
          .evaluate()) {
    final render = element.renderObject;
    if (render is RenderParagraph) yield (element, render);
  }
}

String plainTextOf(RenderParagraph paragraph) =>
    paragraph.text.toPlainText(includePlaceholders: false);

/// Screen rect of the character at [offset], or null when it is not on show:
/// past the line limit, or outside a box between the paragraph and [scope].
Rect? _visibleCharRect(
  RenderParagraph paragraph,
  int offset,
  RenderObject scope,
) {
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: offset, extentOffset: offset + 1),
  );
  if (boxes.isEmpty) return null;
  final local = boxes.first.toRect();
  final rect = Rect.fromPoints(
    paragraph.localToGlobal(local.topLeft),
    paragraph.localToGlobal(local.bottomRight),
  );
  RenderObject? node = paragraph;
  while (node != null) {
    if (node is RenderBox &&
        !(node.localToGlobal(Offset.zero) & node.size)
            .inflate(0.5)
            .contains(rect.center)) {
      return null;
    }
    if (identical(node, scope)) break;
    node = node.parent;
  }
  return rect;
}

/// The paragraph inside [scope] that holds [marker].
RenderParagraph paragraphWith(Finder scope, String marker) {
  final matches = [
    for (final (_, paragraph) in _paragraphs(scope))
      if (plainTextOf(paragraph).contains(marker)) paragraph,
  ];
  expect(matches, hasLength(1), reason: 'one paragraph shows "$marker"');
  return matches.single;
}

/// Screen rect of the first character of [marker] as a reader sees it in
/// [scope]; null when that text is not on show.
Rect? visibleTextRect(WidgetTester tester, Finder scope, String marker) {
  final root = tester.renderObject(scope);
  for (final (_, paragraph) in _paragraphs(scope)) {
    final offset = plainTextOf(paragraph).indexOf(marker);
    if (offset < 0) continue;
    final rect = _visibleCharRect(paragraph, offset, root);
    if (rect != null) return rect;
  }
  return null;
}

/// Which of the numbered lines `1..count` are on show in [scope].
List<int> visibleNumberedLines(
  WidgetTester tester,
  Finder scope,
  int count,
) => [
  for (var i = 1; i <= count; i++)
    if (visibleTextRect(tester, scope, numberedLine(i)) != null) i,
];

List<int> firstLines(int count) => [for (var i = 1; i <= count; i++) i];

/// One screen rect per laid-out line of [body] that is on show in [scope].
List<Rect> visibleBodyLineRects(
  WidgetTester tester,
  Finder scope,
  String body,
) {
  final root = tester.renderObject(scope);
  final head = body.substring(0, body.length < 3 ? body.length : 3);
  final lines = <Rect>[];
  for (final (_, paragraph) in _paragraphs(scope)) {
    final text = plainTextOf(paragraph);
    if (!text.startsWith(head)) continue;
    for (var i = 0; i < text.length; i++) {
      if (text[i].trim().isEmpty || text[i] == '…') continue;
      final rect = _visibleCharRect(paragraph, i, root);
      if (rect == null) continue;
      final line = lines.indexWhere((l) => (l.top - rect.top).abs() < 4);
      if (line < 0) {
        lines.add(rect);
      } else {
        lines[line] = lines[line].expandToInclude(rect);
      }
    }
  }
  return lines;
}

/// The fold control labelled exactly [label].
Finder foldControl(String label) => find.text(label, findRichText: true);

/// A tap that outlives the bubble's double-tap window.
Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

/// Types of this app's own widgets that enclose [of] but not [outside]: what
/// renders [of] itself, without the line or bubble around it. Widget classes
/// are recognised by their declaration under `lib/`, whatever they are called.
Set<String> appWidgetsRendering(Finder of, {required Finder outside}) {
  final declared = _appClassNames();
  final beyond = outside.evaluate().first;
  final names = <String>{};
  of.evaluate().first.visitAncestorElements((element) {
    var encloses = false;
    beyond.visitAncestorElements((ancestor) {
      encloses = identical(ancestor, element);
      return !encloses;
    });
    if (encloses) return false;
    final name = element.widget.runtimeType.toString().split('<').first;
    if (declared.contains(name)) names.add(name);
    return true;
  });
  return names;
}

Set<String> _appClassNames() => {
  for (final file in Directory('lib').listSync(recursive: true))
    if (file is File && file.path.endsWith('.dart'))
      for (final match in RegExp(
        r'^(?:abstract |final |base |sealed )*class (\w+)',
        multiLine: true,
      ).allMatches(file.readAsStringSync()))
        match.group(1)!,
};

/// Whether the paragraphs of [scope], from the one holding [first] to the one
/// holding [last], read as exactly [body]: as one paragraph or several.
void expectWholeBody(
  Finder scope,
  String body, {
  required String first,
  required String last,
}) {
  final texts = [for (final (_, p) in _paragraphs(scope)) plainTextOf(p)];
  final from = texts.indexWhere((t) => t.contains(first));
  final to = texts.lastIndexWhere((t) => t.contains(last));
  expect(from, isNonNegative, reason: '"$first" is shown');
  expect(to, greaterThanOrEqualTo(from), reason: '"$last" is shown');
  final parts = texts.sublist(from, to + 1);
  expect(body, anyOf(parts.join(), parts.join('\n')));
}
