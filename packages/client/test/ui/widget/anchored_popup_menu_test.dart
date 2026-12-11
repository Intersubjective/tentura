import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/widget/show_anchored_popup_menu.dart';

import '../../support/popup_menu_geometry.dart';

void main() {
  testWidgets(
    'a pointer menu opens at the pointer and returns the choice or null',
    (
      tester,
    ) async {
      const pointer = Offset(200, 300);
      await tester.binding.setSurfaceSize(const Size(800, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final results = <int?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  results.add(
                    await showPointerPopupMenu<int>(
                      context: context,
                      globalPosition: pointer,
                      items: const [
                        PopupMenuItem(value: 7, child: Text('Keep')),
                        PopupMenuItem(value: 9, child: Text('Archive')),
                      ],
                    ),
                  );
                },
                child: const Text('Open actions'),
              ),
            ),
          ),
        ),
      );

      Future<void> open() async {
        await tester.tap(find.text('Open actions'));
        await tester.pumpAndSettle();
        expect(find.text('Keep'), findsOneWidget);
        expectPopupAtPointer(
          popupMenuRect(tester, find.text('Archive')),
          pointer,
        );
      }

      await open();
      expect(results, isEmpty);
      await tester.tap(find.text('Archive'));
      await tester.pumpAndSettle();
      expect(results, [9]);

      await open();
      expect(results, [9]);
      await tester.tapAt(const Offset(700, 500));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsNothing);
      expect(results, [9, null]);
    },
  );
}
