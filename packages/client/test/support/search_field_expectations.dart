import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Find the public widget by type name while it is still being introduced,
// so these migration tests can run against the old hosts as well.
void expectSharedSearch(Finder field) => expect(
  find.ancestor(
    of: field,
    matching: find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == 'TenturaSearchField',
      description: 'the shared search field',
    ),
    matchRoot: true,
  ),
  findsOneWidget,
);

Finder searchEditable(Finder field) => find.descendant(
  of: field,
  matching: find.byType(EditableText),
  matchRoot: true,
);

void expectSearchLabel(WidgetTester tester, Finder field, String label) {
  final semantics = tester
      .getSemantics(searchEditable(field))
      .getSemanticsData();
  expect(semantics.flagsCollection.isTextField, isTrue);
  expect(semantics.label, label);
}

/// Capture the empty state up front, but check it after exercising Clear so a
/// legacy button that only exists with text can still exercise the reset path.
class SearchClearJourney {
  SearchClearJourney(this.tester, this.field, {this.label = 'Clear search'}) {
    _initial = _snapshot();
  }

  final WidgetTester tester;
  final Finder field;
  final String label;
  late final _ClearSnapshot _initial;

  Finder get _tooltip => find.descendant(
    of: field,
    matching: find.byTooltip(label),
  );

  _ClearSnapshot _snapshot() {
    final tooltipCount = _tooltip.evaluate().length;
    final buttons = find.ancestor(
      of: _tooltip,
      matching: find.byType(IconButton),
    );
    final elements = buttons.evaluate().toList();
    final button = elements.length == 1
        ? elements.single.widget as IconButton
        : null;
    return (
      elements: elements,
      tooltipCount: tooltipCount,
      enabled: button?.onPressed != null,
      glyph: switch (button?.icon) {
        Icon(:final icon) => icon,
        _ => null,
      },
    );
  }

  Future<void> tap({PointerDeviceKind kind = PointerDeviceKind.touch}) async {
    _populated = _snapshot();
    expect(_tooltip, findsOneWidget);
    await tester.tap(_tooltip, kind: kind);
  }

  late final _ClearSnapshot _populated;

  void expectReset() => resetExpectation()();

  // Capture the reset now when the journey continues with more typing.
  VoidCallback resetExpectation() {
    final text = tester
        .widget<EditableText>(searchEditable(field))
        .controller
        .text;
    final cleared = _snapshot();
    return () {
      expect(text, isEmpty);
      expect(
        _initial.elements,
        hasLength(1),
        reason: 'Clear stays mounted when empty',
      );
      expect(
        [_initial.tooltipCount, _populated.tooltipCount, cleared.tooltipCount],
        [1, 1, 1],
      );
      expect(_populated.elements, _initial.elements);
      expect(cleared.elements, _initial.elements);
      expect(
        [_initial.enabled, _populated.enabled, cleared.enabled],
        [false, true, false],
      );
      expect([
        _initial.glyph,
        _populated.glyph,
        cleared.glyph,
      ], everyElement(Icons.clear));
      expectSharedSearch(field);
    };
  }
}

typedef _ClearSnapshot = ({
  List<Element> elements,
  int tooltipCount,
  bool enabled,
  IconData? glyph,
});
