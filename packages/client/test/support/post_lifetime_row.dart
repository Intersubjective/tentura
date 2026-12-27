import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The Post form shows the lifetime as a row with its current value, whose
/// choice opens in a sheet; on a wide window the choice itself is in the form.

const _hours = [6, 24, 72];

String _label(WidgetTester tester, int hours) {
  final l10n = L10n.of(tester.element(find.byType(PostCreateScreen)))!;
  return switch (hours) {
    6 => l10n.postCreateLifetime6h,
    24 => l10n.postCreateLifetime24h,
    _ => l10n.postCreateLifetime3d,
  };
}

final _row = find.byKey(PostCreateScreen.lifetimeRowKey, skipOffstage: false);
final _choice = find.byType(SegmentedButton<int>, skipOffstage: false);

bool get _inForm => _row.evaluate().isEmpty;

/// Scrolls the lifetime into view; it is the first of the form's last card.
Future<void> revealPostLifetime(WidgetTester tester) async {
  await Scrollable.ensureVisible(
    tester.element(_inForm ? _choice : _row),
    alignment: 0.5,
  );
  await _frames(tester);
}

/// The lifetime, in hours, that the form shows.
int shownPostLifetime(WidgetTester tester) {
  if (_inForm) {
    return tester.widget<SegmentedButton<int>>(_choice).selected.single;
  }
  final value = tester
      .widget<Text>(
        find.byKey(PostCreateScreen.lifetimeValueKey, skipOffstage: false),
      )
      .data;
  return _hours.singleWhere((hours) => _label(tester, hours) == value);
}

/// Opens the lifetime sheet and returns its segmented button.
Future<Finder> openPostLifetimeSheet(WidgetTester tester) async {
  await revealPostLifetime(tester);
  await tester.tap(_row);
  await _frames(tester);
  final picker = find.byType(SegmentedButton<int>);
  expect(picker, findsOneWidget);
  return picker;
}

/// Picks [hours]; the sheet, if there is one, closes on the choice.
Future<void> choosePostLifetime(WidgetTester tester, int hours) async {
  final inForm = _inForm;
  if (inForm) await revealPostLifetime(tester);
  final picker = inForm ? _choice : await openPostLifetimeSheet(tester);
  await tester.tap(
    find.descendant(of: picker, matching: find.text(_label(tester, hours))),
  );
  await _frames(tester);
  if (!inForm) expect(find.byType(SegmentedButton<int>), findsNothing);
  expect(shownPostLifetime(tester), hours);
}

/// Bounded: a composer under test may keep an indicator running.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
