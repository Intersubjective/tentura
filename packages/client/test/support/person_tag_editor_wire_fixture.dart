import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

import 'constellation_tag_hull_drag_harness.dart';
import 'remote_wire_harness.dart';

const blueTagName = 'Sailing';
const blueTagId = 'tag-sailing';

// The read response is derived from the serialized writes, never from the
// expected swatch or member. A tag gets on the map only after assignment.
final class PersonTagWireServer {
  PersonTagWireServer({bool existing = false}) {
    if (existing) tag = _row(blueTagName, 2);
  }

  Map<String, dynamic>? tag;
  final members = <String>{};

  Map<String, dynamic> _row(String name, int color) => {
    '__typename': 'PersonTag',
    'id': blueTagId,
    'name': name,
    'glyph': 'S',
    'color': color,
    'ord': 1,
    'count': 0,
    'countOffField': 0,
  };

  Map<String, dynamic> respond(WireSent request) {
    final vars = request.variables;
    switch (request.operationName) {
      case 'PersonTagCreate':
        tag = _row(vars['name'] as String, vars['color'] as int? ?? 0);
        return {'__typename': 'mutation_root', 'personTagCreate': tag};
      case 'PersonTags':
        return {
          '__typename': 'query_root',
          'personTags': [
            if (tag case final row?) {...row, 'count': members.length},
          ],
        };
      case 'PersonTagMemberships':
        return {
          '__typename': 'query_root',
          'personTagMemberships': [
            if (tag != null)
              {
                '__typename': 'PersonTagMembership',
                'tagId': blueTagId,
                'personIds': members.toList(),
                'inherited': <dynamic>[],
              },
          ],
        };
      case 'PersonTagMembersApply':
        for (final op in (vars['ops'] as List).cast<Map<String, dynamic>>()) {
          if (op['tagId'] != blueTagId) continue;
          final id = op['personId'] as String;
          if (op['op'] == 'add') {
            members.add(id);
          } else if (op['op'] == 'remove') {
            members.remove(id);
          }
        }
        return {'__typename': 'mutation_root', 'personTagMembersApply': true};
      default:
        throw StateError('Unexpected tag operation: ${request.operationName}');
    }
  }
}

Future<void> tapTagAction(WidgetTester tester, Finder action) async {
  expect(action, findsOneWidget);
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> createBlueTag(
  WidgetTester tester,
  HullDragHarness h,
  Finder action,
) async {
  await tapTagAction(tester, action);
  final dialog = find.byType(AlertDialog);
  expect(dialog, findsOneWidget);
  final choices = find.descendant(of: dialog, matching: find.byType(TagGlyph));
  expect(
    tester.widgetList<TagGlyph>(choices).map((w) => w.colorIndex),
    orderedEquals(List.generate(8, (i) => i)),
  );
  await tester.enterText(
    find.byKey(const ValueKey('tag-editor-name')),
    blueTagName,
  );
  await tapTagAction(tester, choices.at(5));
  expect(tester.widget<TagGlyph>(choices.at(5)).glyph, '✓');
  await tapTagAction(tester, find.byKey(const ValueKey('tag-editor-save')));
  await flushHullDragWrites(tester);
  final created = h.sent.where((r) => r.operationName == 'PersonTagCreate');
  expect(created, hasLength(1));
  expect(created.single.variables['name'], blueTagName);
  expect(created.single.variables['color'], 5);
  expect(dialog, findsNothing);
}
