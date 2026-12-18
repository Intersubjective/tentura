import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_magnet_control.dart';

import '../../support/field_magnet_gestures.dart';
import '../../support/popup_menu_geometry.dart';

void main() {
  testWidgets(
    'a cancelled hold neither drops nor opens a menu and Tab still reaches the action',
    (tester) async {
      final drops = <Offset>[];
      var actions = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ConstellationTagMagnetControl(
                actionLabel: 'Place as magnet',
                onAction: () => actions++,
                onDrop: drops.add,
                child: const Text('Workshop'),
              ),
            ),
          ),
        ),
      );
      final chip = find.text('Workshop');
      final pointer = await tester.startGesture(tester.getCenter(chip));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(find.bySubtype<PopupMenuItem<dynamic>>(), findsNothing);
      expect(drops, isEmpty);
      expect(actions, 0);
      await chooseMagnetAction(tester, chip, 'Place as magnet');
      expect(actions, 1);
      expect(drops, isEmpty);
    },
  );

  for (final (trigger, longPress, draggable) in [
    ('a magnet right-click', false, false),
    ('a magnet long-press', true, false),
    ('a hold and release on a draggable tag', true, true),
  ]) {
    testWidgets('$trigger opens its action at the pointer', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var actions = 0;
      final drops = <Offset>[];
      final label = draggable ? 'Place as magnet' : 'Remove magnet';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 410,
                  top: 276,
                  child: ConstellationTagMagnetControl(
                    actionLabel: label,
                    onAction: () => actions++,
                    onDrop: draggable ? drops.add : null,
                    child: const SizedBox(
                      width: 100,
                      height: 48,
                      child: Center(child: Text('Workshop')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      const pointer = Offset(460, 300);
      Future<void> openMenu() async {
        if (draggable) {
          final hold = await tester.startGesture(pointer);
          await tester.pump(
            kLongPressTimeout + const Duration(milliseconds: 1),
          );
          expect(
            find.text(label),
            findsNothing,
            reason: 'the menu waits for release',
          );
          expect(drops, isEmpty);
          await hold.up();
        } else if (longPress) {
          await tester.longPressAt(pointer);
        } else {
          await tester.tapAt(
            pointer,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        }
        await tester.pumpAndSettle();
      }

      final item = find.text(label);
      await openMenu();
      final menu = popupMenuRect(tester, item);
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      expect(item, findsNothing);
      expect(actions, 0);

      await openMenu();
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(actions, 1);
      expect(drops, isEmpty);
      expectPopupAtPointer(menu, pointer);
    });
  }
}
