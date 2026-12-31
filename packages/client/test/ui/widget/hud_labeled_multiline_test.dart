import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/beacon_hud_row_lead.dart';
import 'package:tentura/ui/widget/hud_labeled_multiline.dart';

void main() {
  Future<void> pumpHudRow(
    WidgetTester tester, {
    required String text,
    VoidCallback? onShowDetail,
    VoidCallback? onEdit,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: HudLabeledMultiline(
                leadingIcon: BeaconHudRowIcons.now,
                semanticsLabel: 'NOW',
                text: text,
                mutedColor: Colors.grey,
                onShowDetail: onShowDetail,
                onEdit: onEdit,
                editSemanticLabel: 'Edit current line',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('short text hides show more suffix', (tester) async {
    await pumpHudRow(
      tester,
      text: 'Short line',
      onShowDetail: () {},
    );

    expect(find.text('show more'), findsNothing);
  });

  testWidgets('long text shows show more suffix', (tester) async {
    await pumpHudRow(
      tester,
      text:
          'This is a very long current line that should exceed two lines when rendered in the HUD multiline widget at a narrow width.',
      onShowDetail: () {},
    );

    expect(find.text('show more'), findsOneWidget);
  });

  testWidgets('content tap fires onShowDetail', (tester) async {
    var detailTaps = 0;
    await pumpHudRow(
      tester,
      text: 'Tap me for details',
      onShowDetail: () => detailTaps++,
    );

    await tester.tap(find.text('Tap me for details'));
    await tester.pumpAndSettle();

    expect(detailTaps, 1);
  });

  testWidgets('lead icon and subline taps fire onShowDetail', (tester) async {
    var detailTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TenturaResponsiveScope(
          child: Scaffold(
            body: SizedBox(
              width: 320,
              child: HudLabeledMultiline(
                leadingIcon: BeaconHudRowIcons.now,
                semanticsLabel: 'NOW',
                text: 'Current focus',
                subline: 'Blocked: credentials',
                mutedColor: Colors.grey,
                onShowDetail: () => detailTaps++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(BeaconHudRowIcons.now));
    await tester.pumpAndSettle();
    expect(detailTaps, 1);

    await tester.tap(find.text('Blocked: credentials'));
    await tester.pumpAndSettle();
    expect(detailTaps, 2);
  });

  testWidgets('edit tap fires onEdit without detail callback', (tester) async {
    var editTaps = 0;
    var detailTaps = 0;
    await pumpHudRow(
      tester,
      text: 'Editable line',
      onShowDetail: () => detailTaps++,
      onEdit: () => editTaps++,
    );

    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();

    expect(editTaps, 1);
    expect(detailTaps, 0);
  });

  // The default test font draws every glyph 1 em wide, so a 288 dp body holds
  // about 20, 15 and 10 characters per line at text scales 1, 1.3 and 2.
  const shortText = 'Short line';
  const mediumText = 'Meet at the gate';
  const longText = 'Bring the spare keys to the gate';
  const scales = [1.0, 1.3, 2.0];

  Future<void> pumpScaledRow(
    WidgetTester tester, {
    required String text,
    double scale = 1,
    double width = 320,
    TextDirection direction = TextDirection.ltr,
    VoidCallback? onShowDetail,
    VoidCallback? onEdit,
    bool includeLead = true,
    ValueListenable<double>? liveScale,
  }) async {
    final textScale = liveScale ?? ValueNotifier<double>(scale);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: textScale,
          builder: (context, value, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(value)),
            child: child!,
          ),
          child: Directionality(textDirection: direction, child: child!),
        ),
        home: TenturaResponsiveScope(
          child: Scaffold(
            // As in the app, the row sits in a column: its height is its own.
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: width,
                  child: HudLabeledMultiline(
                    leadingIcon: BeaconHudRowIcons.now,
                    semanticsLabel: 'NOW',
                    text: text,
                    mutedColor: Colors.grey,
                    onShowDetail: onShowDetail,
                    onEdit: onEdit,
                    editSemanticLabel: 'Edit current line',
                    includeLead: includeLead,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Rect iconRect(WidgetTester tester) =>
      tester.getRect(find.byIcon(BeaconHudRowIcons.now));

  Rect rowRect(WidgetTester tester) =>
      tester.getRect(find.byType(HudLabeledMultiline));

  ({int lines, bool cut}) rendered(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
    final tops = paragraph
        .getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: text.length),
        )
        .map((box) => box.top.round())
        .toSet();
    return (lines: tops.length, cut: paragraph.didExceedMaxLines);
  }

  void expectIconCentred(WidgetTester tester, String text, String reason) {
    expect(
      iconRect(tester).center.dy,
      moreOrLessEquals(tester.getRect(find.text(text)).center.dy, epsilon: 0.5),
      reason: reason,
    );
  }

  void expectIconTopAligned(WidgetTester tester, String text, String reason) {
    expect(
      iconRect(tester).top,
      moreOrLessEquals(tester.getRect(find.text(text)).top + 1, epsilon: 0.5),
      reason: reason,
    );
  }

  /// The hint and the icon alignment must describe the text actually painted.
  void expectRowMatchesPaintedText(
    WidgetTester tester,
    String text,
    String reason,
  ) {
    final painted = rendered(tester, text);
    expect(
      find.text('show more'),
      painted.cut ? findsOneWidget : findsNothing,
      reason: reason,
    );
    if (painted.lines == 1 && !painted.cut) {
      expectIconCentred(tester, text, reason);
    } else {
      expectIconTopAligned(tester, text, reason);
    }
  }

  for (final scale in scales) {
    group('HUD row at text scale $scale', () {
      testWidgets('centres the icon on a one-line short text', (tester) async {
        await pumpScaledRow(tester, text: shortText, scale: scale);

        expect(rendered(tester, shortText), (lines: 1, cut: false));
        expect(find.text('show more'), findsNothing);
        expectIconCentred(tester, shortText, 'one line');
        if (scale == 1) expect(rowRect(tester).height, 24);
      });

      testWidgets('lays out a medium text by the lines it really takes', (
        tester,
      ) async {
        await pumpScaledRow(tester, text: mediumText, scale: scale);

        expect(find.text('show more'), findsNothing);
        if (scale == 1) {
          expect(rendered(tester, mediumText), (lines: 1, cut: false));
          expectIconCentred(tester, mediumText, 'one line');
          expect(rowRect(tester).height, 24);
        } else {
          expect(rendered(tester, mediumText), (lines: 2, cut: false));
          expectIconTopAligned(tester, mediumText, 'two lines');
        }
      });

      testWidgets('offers show more exactly when a long text is cut', (
        tester,
      ) async {
        await pumpScaledRow(tester, text: longText, scale: scale);

        expect(rendered(tester, longText), (lines: 2, cut: scale != 1));
        expect(
          find.text('show more'),
          scale == 1 ? findsNothing : findsOneWidget,
        );
        expectIconTopAligned(tester, longText, 'two lines');
      });

      testWidgets('show more is inside the row and opens the detail', (
        tester,
      ) async {
        // At scale 1 the long text still fits two lines; repeat it to cut it.
        final text = scale == 1 ? '$longText $longText' : longText;
        var detailTaps = 0;
        await pumpScaledRow(
          tester,
          text: text,
          scale: scale,
          onShowDetail: () => detailTaps++,
        );

        expect(find.text('show more'), findsOneWidget);
        final row = rowRect(tester);
        final hint = tester.getRect(find.text('show more'));
        expect(row.contains(hint.topLeft), isTrue);
        expect(hint.right, lessThanOrEqualTo(row.right));
        expect(hint.bottom, lessThanOrEqualTo(row.bottom));

        await tester.tap(find.text('show more'));
        await tester.pumpAndSettle();
        expect(detailTaps, 1);
        expect(tester.takeException(), isNull);
      });

      testWidgets('body-only variant offers show more when its text is cut', (
        tester,
      ) async {
        await pumpScaledRow(
          tester,
          text: longText,
          scale: scale,
          width: 288,
          includeLead: false,
        );

        expect(
          find.text('show more'),
          scale == 1 ? findsNothing : findsOneWidget,
        );
      });

      for (final withEdit in [false, true]) {
        final edit = withEdit ? 'with' : 'without';

        testWidgets(
          'hint and icon follow the painted text across widths, $edit edit',
          (tester) async {
            for (var width = 240.0; width <= 360; width += 2) {
              for (final text in [shortText, mediumText, longText]) {
                await pumpScaledRow(
                  tester,
                  text: text,
                  scale: scale,
                  width: width,
                  onEdit: withEdit ? () {} : null,
                );
                expectRowMatchesPaintedText(tester, text, '$width dp, "$text"');
              }
            }
          },
        );

        testWidgets(
          'hint and icon follow the painted text right-to-left, $edit edit',
          (tester) async {
            for (final text in [shortText, mediumText, longText]) {
              await pumpScaledRow(
                tester,
                text: text,
                scale: scale,
                direction: TextDirection.rtl,
                onEdit: withEdit ? () {} : null,
              );
              expectRowMatchesPaintedText(tester, text, '"$text"');
            }
          },
        );
      }
    });
  }

  testWidgets('HUD row follows a live text scale change and returns to the '
      'same geometry', (tester) async {
    // The tree is pumped once; afterwards only the ambient text scale changes,
    // so the row is updated only if it listens to that scale itself.
    final scale = ValueNotifier<double>(1);
    addTearDown(scale.dispose);
    await pumpScaledRow(tester, text: longText, liveScale: scale);
    final element = tester.element(find.byType(HudLabeledMultiline));
    final initialRow = rowRect(tester);
    final initialIcon = iconRect(tester);
    expect(find.text('show more'), findsNothing);

    scale.value = 2;
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(HudLabeledMultiline)), same(element));
    expect(find.text('show more'), findsOneWidget);
    expectIconTopAligned(tester, longText, 'two lines');
    expect(tester.takeException(), isNull);

    scale.value = 1;
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(HudLabeledMultiline)), same(element));
    expect(find.text('show more'), findsNothing);
    expect(rowRect(tester), initialRow);
    expect(iconRect(tester), initialIcon);
    expect(tester.takeException(), isNull);
  });
}
