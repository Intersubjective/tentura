import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/forward_screen_wire_harness.dart';

void main() {
  testWidgets(
    '1440x900: a mouse resting on a name shows no overlay, the list scrolls and the row selects',
    (tester) async {
      final wire = ForwardScreenWire(
        people: [
          for (var i = 0; i < 40; i++)
            wireForwardPerson(
              'U${i.toString().padLeft(11, '0')}',
              'Person ${i.toString().padLeft(2, '0')}',
              score: 100.0 - i,
            ),
        ],
      );
      await wire.run(tester, size: kWideForwardSurface, () async {
        const id = 'U00000000001';
        final name = find.text('Person 01');
        List<String?> texts() => [
          for (final text in tester.widgetList<Text>(find.byType(Text)))
            text.data,
        ];
        final before = texts();
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(name));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(texts(), before);

        final at = tester.getCenter(name);
        final top = tester.getTopLeft(name).dy;
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: at,
            kind: PointerDeviceKind.mouse,
            scrollDelta: const Offset(0, 40),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(name).dy, lessThan(top));

        await mouse.moveTo(tester.getCenter(name));
        await tester.pump(const Duration(seconds: 1));
        await mouse.down(tester.getCenter(name));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(wire.cubit.state.selectedIds, {id});
        expect(tester.takeException(), isNull);
      });
    },
  );
}
