// The group of quiet forwards on a small phone, in Russian and with large
// text: nothing overflows, and everything to read or press is on screen.

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/statement_app_harness.dart';
import '../../support/typography_expectations.dart';
import 'activity_forward_removal_support.dart';
import 'activity_quiet_group_support.dart';

const _alexandra = (
  id: 'Ualexandra001',
  name: 'Александра Константинопольская',
);
const _maximilian = (
  id: 'Umaximilian01',
  name: 'Максимилиан Преображенский-Рождественский',
);

/// Moves the page down, and then up again, until [target] can be pressed.
Future<void> _reveal(Viewer viewer, Finder target) async {
  for (final (drags, step) in [(20, -150.0), (40, 150.0)]) {
    for (var drag = 0; drag < drags; drag++) {
      if (target.hitTestable().evaluate().isNotEmpty) return;
      await viewer.tester.dragFrom(const Offset(24, 350), Offset(0, step));
      await viewer.app.settle(rounds: 2);
    }
  }
  fail('Never on screen: ${target.describeMatch(Plurality.one)}');
}

void _expectReadable(Viewer viewer, Finder text) {
  final place = viewer.tester.getRect(text);
  expect(place.left, greaterThanOrEqualTo(0));
  expect(place.right, lessThanOrEqualTo(smallPhone.width));
  final paragraph = viewer.tester.renderObject<RenderParagraph>(text);
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'cut off');
}

void main() {
  setUpAll(loadBundledBodyFont);

  quietGroupTest(
    'The group with two long names and their controls fits a 375×667 screen '
    'with 1.3× Russian text',
    locale: const Locale('ru'),
    size: smallPhone,
    textScale: 1.3,
    quiets: [manualQuiet(_alexandra), manualQuiet(_maximilian)],
    items: () => [
      quietRequest(1, from: const [_alexandra]),
      quietPost(2, from: const [_maximilian]),
    ],
    body: (viewer, group) async {
      const title =
          'Тихо: Александра Константинопольская, '
          'Максимилиан Преображенский-Рождественский · 2';
      expect(viewer.tester.takeException(), isNull);
      await _reveal(viewer, find.textContaining('Тихо: ', findRichText: true));
      group.expectHeader(title);
      _expectReadable(viewer, group.header);

      await group.toggle();

      expect(viewer.tester.takeException(), isNull);
      group.expectHeader(title);
      _expectReadable(viewer, group.header);
      for (final person in [_alexandra, _maximilian]) {
        final control = group.controlOf(person);
        await _reveal(viewer, control);
        expect(control, findsOneWidget, reason: person.name);
        _expectReadable(viewer, control);
      }
      for (final item in viewer.server.items) {
        final title = viewer.title(item);
        await _reveal(viewer, title);
        final place = viewer.tester.getRect(title.first);
        expect(place.left, greaterThanOrEqualTo(0));
        expect(place.right, lessThanOrEqualTo(smallPhone.width));
      }
      expect(viewer.tester.takeException(), isNull);
    },
  );
}
