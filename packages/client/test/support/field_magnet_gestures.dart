import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_control.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_layer.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';

Finder fieldRowChip(String name) => find.descendant(
  of: find.byType(ConstellationTagRow),
  matching: find.ancestor(
    of: find.text(name),
    matching: find.byType(PersonTagChip),
  ),
);

double tagRowScrollOffset(WidgetTester tester, Finder chip) =>
    Scrollable.of(tester.element(chip), axis: Axis.horizontal).position.pixels;

Future<void> holdTagWithinSlop(WidgetTester tester, Finder chip) async {
  expect(chip.hitTestable(), findsOneWidget);
  final press = await tester.startGesture(tester.getCenter(chip));
  await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  await press.moveBy(const Offset(0, kTouchSlop / 2));
  await press.up();
}

// The row, hull and magnet all display the same name.
Finder fieldMagnet(String name) => find.descendant(
  of: find.byType(ConstellationTagMagnetLayer),
  matching: find.text(name),
);

Finder magnetControl(Finder label) => find.ancestor(
  of: label,
  matching: find.byType(ConstellationTagMagnetControl),
);

/// Pan the canvas, not the label, and bring it back with the same finger.
Future<void> panMagnetAwayAndBack(
  WidgetTester tester,
  Finder label,
  String removeLabel,
  Offset Function() anchorInViewport,
) async {
  final layer = tester.getRect(find.byType(ConstellationTagMagnetLayer));
  final remove = find.descendant(
    of: magnetControl(label),
    matching: find.byTooltip(removeLabel),
  );
  expect(label.hitTestable(), findsOneWidget);
  expect(remove.hitTestable(), findsOneWidget);
  final viewport = Offset.zero & layer.size;
  expect(viewport.contains(anchorInViewport()), isTrue);
  final start = layer.bottomCenter - const Offset(0, 40);
  final pan = await tester.startGesture(start);
  // Cross the touch threshold before measuring the outward pan.
  await pan.moveBy(const Offset(0, -25));
  await tester.pump();
  var hidden = false;
  final distance = layer.height - 85;
  for (final sign in [-1, 1]) {
    for (var step = 0; step < 12; step++) {
      await pan.moveBy(Offset(0, sign * distance / 12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    if (sign == -1) {
      expect(anchorInViewport().dy, lessThan(-50));
      hidden =
          label.hitTestable().evaluate().isEmpty &&
          remove.hitTestable().evaluate().isEmpty &&
          (magnetControl(label).evaluate().isEmpty ||
              !layer.overlaps(tester.getRect(magnetControl(label))));
    }
  }
  await tester.pump(const Duration(milliseconds: 250));
  await pan.up();
  expect(viewport.contains(anchorInViewport()), isTrue);
  await tester.pump(const Duration(milliseconds: 250));
  expect(label.hitTestable(), findsOneWidget);
  expect(remove.hitTestable(), findsOneWidget);
  expect(
    hidden,
    isTrue,
    reason:
        'panning the anchor above the map must take both the label and Remove offscreen',
  );
}

/// Returns the still-down pointer so callers can release, cancel or pinch.
Future<TestGesture> dragFieldTag(
  WidgetTester tester,
  Finder source,
  Offset to, {
  PointerDeviceKind kind = PointerDeviceKind.touch,
  bool hold = false,
}) async {
  expect(source.hitTestable(), findsOneWidget);
  final start = tester.getCenter(source);
  final gesture = await tester.startGesture(start, kind: kind);
  if (hold) {
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
  }
  for (var i = 1; i <= 12; i++) {
    await gesture.moveTo(Offset.lerp(start, to, i / 12)!);
    await tester.pump(const Duration(milliseconds: 16));
  }
  return gesture;
}

Future<void> chooseMagnetAction(
  WidgetTester tester,
  Finder source,
  String label, {
  bool secondary = false,
}) async {
  if (secondary) {
    await tester.tap(
      source,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
  } else {
    final button = find.descendant(
      of: magnetControl(source),
      matching: find.byWidgetPredicate(
        (w) => w is IconButton && w.tooltip == label,
      ),
    );
    expect(
      find.descendant(of: button, matching: find.byIcon(Icons.more_vert)),
      findsOneWidget,
    );
    final target = tester.element(button);
    bool focused() {
      final owner = FocusManager.instance.primaryFocus?.context;
      var inside = owner == target;
      owner?.visitAncestorElements((element) {
        inside = inside || element == target;
        return !inside;
      });
      return inside;
    }

    for (var i = 0; i < 80 && !focused(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(focused(), isTrue, reason: 'Tab must reach $label');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  }
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  final item = find.descendant(
    of: find.bySubtype<PopupMenuItem<dynamic>>(),
    matching: find.text(label),
  );
  expect(item.hitTestable(), findsOneWidget);
  await tester.tap(item);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
}
