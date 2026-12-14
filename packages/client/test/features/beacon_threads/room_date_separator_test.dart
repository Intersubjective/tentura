import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_date_separator.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets(
      'The day divider is a noninteractive inset pill in ${brightness.name}',
      (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.dark
                  ? TenturaTheme.dark()
                  : TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: const Locale('en'),
              home: Scaffold(body: RoomDateSeparator(date: DateTime.now())),
            ),
          );
          final divider = find.byType(RoomDateSeparator);
          final context = tester.element(divider);
          final label = find.descendant(
            of: divider,
            matching: find.text(L10n.of(context)!.beaconRoomDateToday),
          );
          expect(label, findsOneWidget);
          final labelNode = tester.getSemantics(label);
          expect(labelNode.flagsCollection.isButton, isFalse);
          expect(
            labelNode.getSemanticsData().hasAction(SemanticsAction.tap),
            isFalse,
          );
          // An interactive shell wrapping a plain Text also violates the contract.
          final button = find.descendant(
            of: divider,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.button == true,
            ),
          );
          expect(button, findsNothing);

          final pill = find
              .ancestor(
                of: label,
                matching: find.descendant(
                  of: divider,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is DecoratedBox || widget is Material,
                    description: 'painted day pill',
                  ),
                ),
              )
              .first;
          final radius = tester.getSize(pill).height / 2;
          final direction = Directionality.of(context);
          void expectPillRadius(BorderRadiusGeometry borderRadius) {
            final corners = borderRadius.resolve(direction);
            expect(corners.topLeft.x, greaterThanOrEqualTo(radius));
            expect(corners.topLeft.y, greaterThanOrEqualTo(radius));
            expect(corners, BorderRadius.all(corners.topLeft));
          }

          void expectPillShape(ShapeBorder? shape) {
            switch (shape) {
              case StadiumBorder(:final side):
                expect(side, BorderSide.none);
              case RoundedRectangleBorder(:final side, :final borderRadius):
                expect(side, BorderSide.none);
                expectPillRadius(borderRadius);
              default:
                fail('The date must be painted as a pill, got $shape');
            }
          }

          switch (tester.widget<Widget>(pill)) {
            case DecoratedBox(
              decoration: BoxDecoration(
                :final color,
                :final borderRadius,
                :final border,
              ),
            ):
              expect(border?.dimensions ?? EdgeInsets.zero, EdgeInsets.zero);
              expect(color, context.tt.inset);
              expectPillRadius(borderRadius ?? BorderRadius.zero);
            case DecoratedBox(
              decoration: ShapeDecoration(:final color, :final shape),
            ):
              expectPillShape(shape);
              expect(color, context.tt.inset);
            case Material(:final color, :final shape):
              expectPillShape(shape);
              expect(color, context.tt.inset);
            default:
              fail('The date must be painted as a pill');
          }
          final expectedStyle = TenturaText.labelMedium(context.tt.textMuted);
          final text = tester.widget<Text>(label);
          final style = DefaultTextStyle.of(
            tester.element(label),
          ).style.merge(text.style);
          expect(style.color, expectedStyle.color);
          expect(style.fontSize, expectedStyle.fontSize);
          expect(style.fontWeight, expectedStyle.fontWeight);
          expect(style.height, expectedStyle.height);
        } finally {
          semantics.dispose();
        }
      },
    );
  }
}
