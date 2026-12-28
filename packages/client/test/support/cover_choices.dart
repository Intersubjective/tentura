// The icon and color choices of a cover, as a screen reader meets them. Usable
// from the browser suite too, so no dart:io here.

import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The names a screen reader gives the cover choices, in both languages.
const coverIconNames = {
  'en': ['Gear', 'Sparkle', 'Sun', 'Heart', 'Music'],
  'ru': ['Шестерёнка', 'Искра', 'Солнце', 'Сердце', 'Музыка'],
};
const coverColorNames = {
  'en': ['Blue', 'Green', 'Orange', 'Purple', 'Yellow'],
  'ru': ['Синий', 'Зелёный', 'Оранжевый', 'Фиолетовый', 'Жёлтый'],
};

SemanticsData? _spokenBy(Element element) {
  if (element is! RenderObjectElement) return null;
  final node = element.renderObject.debugSemantics;
  if (node == null || node.isMergedIntoParent || !node.attached) return null;
  return node.getSemanticsData();
}

/// The button a screen reader calls exactly one of [names].
Finder spokenButton(Set<String> names) => find.byElementPredicate((element) {
  final data = _spokenBy(element);
  return data != null &&
      data.flagsCollection.isButton &&
      (names.contains(data.label.trim()) ||
          data.label.trim().isEmpty && names.contains(data.tooltip.trim()));
}, description: 'a button called ${names.join(' or ')}');

/// The icons and colors announced as chosen, in the open sheet.
Set<String> chosenCover(WidgetTester tester, [String language = 'en']) => {
  for (final name in [
    ...coverIconNames[language]!,
    ...coverColorNames[language]!,
  ])
    if (isAnnouncedChosen(tester, name)) name,
};

bool isAnnouncedChosen(WidgetTester tester, String name) {
  final option = spokenButton({name});
  expect(option, findsOneWidget, reason: 'The sheet should offer $name');
  final flags = _spokenBy(option.evaluate().single)!.flagsCollection;
  return flags.isSelected == Tristate.isTrue ||
      flags.isChecked == CheckedState.isTrue;
}

/// Every button on screen that announces whether it is chosen.
Set<String> choiceNames(WidgetTester tester) => {
  for (final element in tester.allElements)
    if (_spokenBy(element) case final data?
        when data.flagsCollection.isButton &&
            (data.flagsCollection.isSelected != Tristate.none ||
                data.flagsCollection.isChecked != CheckedState.none))
      data.label.trim().isEmpty ? data.tooltip.trim() : data.label.trim(),
};

/// The tap area of the option called [name].
Size coverTapArea(WidgetTester tester, String name) =>
    (spokenButton({name}).evaluate().single as RenderObjectElement)
        .renderObject
        .debugSemantics!
        .rect
        .size;

/// Whether the keyboard focus is on the option called [name].
bool isAnnouncedFocused(WidgetTester tester, String name) {
  final option = spokenButton({name});
  expect(option, findsOneWidget, reason: 'The sheet should offer $name');
  return _spokenBy(option.evaluate().single)!.flagsCollection.isFocused ==
      Tristate.isTrue;
}
