import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// The Post form shows the lifetime as a row with its current value; the
/// choice opens in a sheet.

const _hours = [6, 24, 72];

String _label(WidgetTester tester, int hours) {
  final l10n = L10n.of(tester.element(find.byType(PostCreateScreen)))!;
  return switch (hours) {
    6 => l10n.postCreateLifetime6h,
    24 => l10n.postCreateLifetime24h,
    _ => l10n.postCreateLifetime3d,
  };
}

final _row = find.byKey(PostCreateScreen.lifetimeRowKey);

/// Scrolls the lifetime row into view; it is the first of the form's last
/// card.
Future<void> revealPostLifetime(WidgetTester tester) async {
  if (_row.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      _row,
      120,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
      maxScrolls: 20,
    );
  }
  await Scrollable.ensureVisible(tester.element(_row), alignment: 0.5);
  await _frames(tester);
}

/// The lifetime, in hours, that the form's row shows.
int shownPostLifetime(WidgetTester tester) {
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

/// Picks [hours] in the lifetime sheet, which closes on the choice.
Future<void> choosePostLifetime(WidgetTester tester, int hours) async {
  final picker = await openPostLifetimeSheet(tester);
  await tester.tap(
    find.descendant(of: picker, matching: find.text(_label(tester, hours))),
  );
  await _frames(tester);
  expect(find.byType(SegmentedButton<int>), findsNothing);
  expect(shownPostLifetime(tester), hours);
}

/// Bounded: a composer under test may keep an indicator running.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}
