import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/search_field_expectations.dart';

const _sizes = {'375x667': Size(375, 667), 'desktop': Size(1280, 800)};
const _locales = [Locale('ru'), Locale('en')];

bool _fieldHasFocus(WidgetTester tester, Finder field) =>
    tester.widget<EditableText>(searchEditable(field)).focusNode.hasFocus;

IconButton _clearButton(WidgetTester tester, String clear) =>
    tester.widget<IconButton>(
      find.ancestor(
        of: find.byTooltip(clear),
        matching: find.byType(IconButton),
      ),
    );

Widget _app(Locale locale, Widget body) => MaterialApp(
  builder: (_, child) => TenturaResponsiveScope(child: child!),
  locale: locale,
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  theme: TenturaTheme.light(),
  home: Scaffold(body: body),
);

Future<void> _useSize(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Type, clear via ×, type again without touching the field.
Future<void> _typeClearType(
  WidgetTester tester, {
  required L10n l10n,
  required PointerDeviceKind pointer,
}) async {
  final field = find.byType(TextField);
  final clear = l10n.capabilitySearchClear;
  final journey = SearchClearJourney(tester, field, label: clear);
  expectSearchLabel(tester, field, 'Search');

  // Empty: the × is there, disabled, with its label.
  expect(find.byTooltip(clear), findsOneWidget);
  expect(_clearButton(tester, clear).onPressed, isNull);

  await tester.showKeyboard(field);
  tester.testTextInput.enterText('Calls');
  await tester.pumpAndSettle();
  expect(_clearButton(tester, clear).onPressed, isNotNull);

  expectSearchLabel(tester, field, 'Search');
  await journey.tap(kind: pointer);
  await tester.pumpAndSettle();
  expect(tester.widget<TextField>(field).controller!.text, isEmpty);
  // Still mounted, now disabled; the field still has the typing focus.
  expect(find.byTooltip(clear), findsOneWidget);
  expect(_clearButton(tester, clear).onPressed, isNull);
  expect(_fieldHasFocus(tester, field), isTrue);

  final reset = journey.resetExpectation();

  // Typing again reaches the field with no click on it.
  tester.testTextInput.enterText('Money');
  await tester.pumpAndSettle();
  expect(_fieldHasFocus(tester, field), isTrue);
  expect(
    tester.widget<TextField>(field).controller!.text,
    'Money',
  );
  expect(tester.takeException(), isNull);
  reset();
}

Future<void> _expectOwnSemanticsNode(WidgetTester tester, L10n l10n) async {
  final field = find.byType(TextField);
  final clearGlyph = find.descendant(
    of: field,
    matching: find.byIcon(Icons.clear),
  );
  expect(clearGlyph, findsOneWidget);
  final editable = tester.getSemantics(searchEditable(field));
  expect(editable.getSemanticsData().flagsCollection.isTextField, isTrue);

  // The closest explicit semantics boundary wraps the field; when empty (#1646)
  // the clear control stays mounted but is omitted from the semantics tree.
  final container = find
      .ancestor(
        of: field,
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.container,
        ),
      )
      .first;
  expect(container, findsOneWidget);
  final node = tester.getSemantics(container);
  final flags = <SemanticsNode>[];
  void walk(SemanticsNode n) {
    flags.add(n);
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(node);
  expect(flags, contains(editable));
  expect(
    flags.where((n) => n.getSemanticsData().flagsCollection.isTextField),
    hasLength(1),
  );
  expect(
    flags.where(
      (n) => n.getSemanticsData().tooltip == l10n.capabilitySearchClear,
    ),
    isEmpty,
  );

  await tester.showKeyboard(field);
  tester.testTextInput.enterText('Calls');
  await tester.pumpAndSettle();
  final clear = find.ancestor(
    of: clearGlyph,
    matching: find.byType(IconButton),
  );
  final clearNode = tester.getSemantics(clear);
  expect(editable, isNot(same(clearNode)));
  flags.clear();
  walk(node);
  expect(flags, containsAll([editable, clearNode]));
  expect(
    flags.where(
      (n) => n.getSemanticsData().tooltip == l10n.capabilitySearchClear,
    ),
    hasLength(1),
  );
  expectSharedSearch(field);
}

Future<void> openSharedSearch(
  WidgetTester tester,
  Locale locale,
  Size size,
) async {
  await _useSize(tester, size);
  await tester.pumpWidget(
    _app(
      locale,
      TenturaSearchField(hintText: 'Search', onChanged: (_) {}),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Shared search', () {
    for (final locale in _locales) {
      for (final size in _sizes.entries) {
        final l10n = lookupL10n(locale);
        final tag = '${locale.languageCode} ${size.key}';
        final pointer = size.key == 'desktop'
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch;

        testWidgets('$tag: type, clear via ×, type again keeps focus and '
            'accepts the new query', (tester) async {
          final semantics = tester.ensureSemantics();
          await openSharedSearch(tester, locale, size.value);
          await _typeClearType(tester, l10n: l10n, pointer: pointer);
          semantics.dispose();
        });

        testWidgets('$tag: the search is its own semantics node', (
          tester,
        ) async {
          final semantics = tester.ensureSemantics();
          await openSharedSearch(tester, locale, size.value);
          await _expectOwnSemanticsNode(tester, l10n);
          semantics.dispose();
        });
      }
    }
  });
}
