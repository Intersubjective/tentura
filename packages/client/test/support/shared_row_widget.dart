// Which widget is a list row, found without naming it: the innermost widget
// class declared under lib/ around the row's ListTile, together with the
// source location that constructs that ListTile. Two lists use the same row
// only when both agree, so a wrapper common to two separately written rows
// does not count.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Widget classes declared by the app, design system included.
final Set<String> _appWidgets = () {
  final declaration = RegExp(
    r'class\s+(\w+)(?:<[^{]*>)?\s+extends\s+(?:Stateless|Stateful)Widget\b',
  );
  return {
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart'))
        for (final m in declaration.allMatches(file.readAsStringSync()))
          m.group(1)!,
  };
}();

typedef RowWidget = ({String type, String listTileBuiltAt});

/// Where the source constructs [element]'s widget, as recorded by the widget
/// creation tracking that `flutter test` compiles in.
String _builtAt(Element element) {
  final json = element.toDiagnosticsNode().toJsonMap(
    InspectorSerializationDelegate(service: WidgetInspectorService.instance),
  );
  final location = json['creationLocation'];
  expect(location, isA<Map<String, Object?>>(), reason: 'creation tracking');
  final map = location! as Map<String, Object?>;
  return '${map['file']}:${map['line']}:${map['column']}';
}

/// The row widget drawing [rowText]. Fails when no app widget sits between
/// its ListTile and the list (the row is built inline by the screen or sheet).
RowWidget rowWidgetOf(WidgetTester tester, Finder rowText) {
  expect(rowText, findsOneWidget);
  final tile = tester.element(
    find.ancestor(of: rowText, matching: find.byType(ListTile)).first,
  );
  String? type;
  tile.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is Scrollable) return false;
    final name = widget.runtimeType.toString().split('<').first;
    if (!_appWidgets.contains(name)) return true;
    type = name;
    return false;
  });
  expect(type, isNotNull, reason: 'the row is drawn by a row widget');
  return (type: type!, listTileBuiltAt: _builtAt(tile));
}
