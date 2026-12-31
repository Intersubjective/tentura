// Layout, sizing, copy and type rules of the Forward screen
// (docs/tentura-design-system.md), over the real path: only HTTP is faked.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/forward/ui/widget/forward_send_form.dart';
import 'package:tentura/features/forward/ui/widget/forward_tag_picker.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

const _clara = 'Uclara0000001';
const _hugo = 'Uhugo00000001';
const _ivy = 'Uivy000000001';
const _claraName = 'Clara Featherstonehaugh-Oswald';
const _hugoName = 'Hugo Janssen';

ForwardScreenWire _wire() => ForwardScreenWire(
  people: [
    wireForwardPerson(_hugo, _hugoName, score: 90),
    wireForwardPerson(_clara, _claraName, score: 80),
    wireForwardPerson(_ivy, 'Ivy Park', score: 70),
  ],
);

final _footer = find.byKey(TestIds.key(TestIds.forwardSubmit));
final _send = find.byKey(TestIds.key(TestIds.forwardSendFormSubmit));

Future<void> _pick(WidgetTester tester, List<String> ids) async {
  for (final id in ids) {
    await revealInForwardList(tester, forwardCheckbox(id));
    await tester.tap(forwardCheckbox(id));
    await tester.pumpAndSettle();
  }
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(_footer);
  await tester.pumpAndSettle();
  expect(find.byType(ForwardSendForm), findsOneWidget);
}

/// How many lines the text is laid out on.
int _lines(RenderParagraph paragraph) => paragraph
    .getBoxesForSelection(
      TextSelection(
        baseOffset: 0,
        extentOffset: paragraph.text.toPlainText().length,
      ),
    )
    .map((box) => box.top.round())
    .toSet()
    .length;

RenderParagraph _paragraph(WidgetTester tester, Finder within, String text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(
        of: within,
        matching: find.text(text, findRichText: true),
      ),
    );

/// The painted outline or fill of a button, without its touch margin.
Size _painted(WidgetTester tester, Finder button) => tester.getSize(
  find.descendant(of: button, matching: find.byType(Material)).first,
);

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('1440x900, text scale 1.3: both picked people can be read and '
      'edited at once, none cut off', (tester) async {
    final wire = _wire()..authoredByViewer = true;
    wire.involvement['forwardedToIds'] = [_ivy];
    wire.tags['Neighbours'] = [_hugo];
    await wire.run(
      tester,
      size: kWideForwardSurface,
      locale: const Locale('en'),
      textScale: 1.3,
      () async {
        await _pick(tester, [_hugo, _clara]);
        final first = find.byKey(ForwardSendForm.recipientKey(_hugo));
        await tester.ensureVisible(first);
        await tester.pumpAndSettle();

        final window = Offset.zero & kWideForwardSurface;
        for (final id in [_hugo, _clara]) {
          final row = find.byKey(ForwardSendForm.recipientKey(id));
          final viewport = tester.getRect(
            find.ancestor(of: row, matching: find.byType(Scrollable)).first,
          );
          final visible = viewport.intersect(window).inflate(0.5);
          final rect = tester.getRect(row);
          expect(
            visible.contains(rect.topLeft) &&
                visible.contains(rect.bottomRight),
            isTrue,
            reason: 'row $id $rect is cut by its viewport $viewport',
          );
          expect(
            find.byKey(ForwardSendForm.noteButtonKey(id)).hitTestable(),
            findsOneWidget,
          );
          expect(
            find.byKey(ForwardSendForm.removeKey(id)).hitTestable(),
            findsOneWidget,
          );
        }
        expect(_send.hitTestable(), findsOneWidget, reason: 'stays pinned');
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final count in [1, 2]) {
    testWidgets('375x667 RU, text scale 1.3: the «Next» button for $count '
        'picked stays on one line', (tester) async {
      final wire = _wire();
      await wire.run(tester, textScale: 1.3, () async {
        await _pick(tester, [_hugo, _ivy].sublist(0, count));
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: _footer,
            matching: find.textContaining('Далее', findRichText: true),
          ),
        );
        expect(label.text.toPlainText(), contains('$count'));
        expect(_lines(label), 1);
        expect(label.didExceedMaxLines, isFalse);
        expect(
          label.size.width,
          greaterThanOrEqualTo(
            label.getMaxIntrinsicWidth(double.infinity) - 0.5,
          ),
          reason: 'the whole label is shown',
        );
        expect(
          find.byKey(TestIds.key(TestIds.forwardClearSelection)).hitTestable(),
          findsOneWidget,
          reason: 'clearing stays in reach',
        );
        expect(_footer.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });
  }

  // At 1440x900 the send form is in the 360 px left panel, where its rows are
  // 328 px wide. The long name needs 247 px on one line, and beside the avatar
  // and the remove button there is about 2 px less even with «Note» moved out
  // of the way, so there alone it may take two lines. The squeeze makes three.
  const en = Locale('en');
  const ru = Locale('ru');
  for (final (size, locale, scale, id, name, maxLines) in [
    (const Size(375, 667), en, 1.0, _clara, _claraName, 1),
    (const Size(375, 667), ru, 1.3, _hugo, _hugoName, 1),
    (kWideForwardSurface, en, 1.0, _clara, _claraName, 2),
    (kWideForwardSurface, ru, 1.3, _hugo, _hugoName, 1),
  ]) {
    testWidgets(
      '${size.width.round()}x${size.height.round()} '
      '${locale.languageCode}, text scale $scale: the «Note» button does not squeeze «$name» in the send form',
      (
        tester,
      ) async {
        final wire = _wire();
        await wire.run(
          tester,
          size: size,
          textScale: scale,
          locale: locale,
          () async {
            await _pick(tester, [id]);
            if (size.width < 600) await _openSheet(tester);
            final row = find.byKey(ForwardSendForm.recipientKey(id));
            expect(
              _lines(_paragraph(tester, row, name)),
              lessThanOrEqualTo(maxLines),
            );
            expect(
              find.byKey(ForwardSendForm.noteButtonKey(id)).hitTestable(),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          },
        );
      },
    );
  }

  testWidgets('375x667 RU: the «Note» button has the compact side padding', (
    tester,
  ) async {
    final wire = _wire();
    await wire.run(tester, () async {
      await _pick(tester, [_hugo]);
      await _openSheet(tester);
      final button = find.byKey(ForwardSendForm.noteButtonKey(_hugo));
      final tt = tester.element(button).tt;
      final label = find.descendant(of: button, matching: find.byType(Text));
      expect(
        _painted(tester, button).width - tester.getSize(label).width,
        inInclusiveRange(
          tt.buttonHPaddingCompact * 2 - 0.5,
          tt.buttonHPaddingCompact * 2 + 0.5,
        ),
      );
    });
  });

  for (final (size, locale) in [
    (const Size(375, 667), const Locale('ru')),
    (kWideForwardSurface, const Locale('en')),
  ]) {
    testWidgets('${size.width.round()}x${size.height.round()} '
        '${locale.languageCode}: the send button shows no count in '
        'parentheses', (tester) async {
      final wire = _wire();
      await wire.run(tester, size: size, locale: locale, () async {
        await _pick(tester, [_hugo, _ivy]);
        void expectNoParentheses(Finder button) {
          // The painted paragraphs: this also reads Text.rich and RichText.
          final shown = tester
              .renderObjectList<RenderParagraph>(
                find.descendant(of: button, matching: find.byType(RichText)),
              )
              .map((paragraph) => paragraph.text.toPlainText())
              .join(' ');
          expect(shown.trim(), isNotEmpty);
          expect(shown, isNot(matches(RegExp(r'\(\s*\d+\s*\)'))));
        }

        if (size.width < 600) {
          expectNoParentheses(_footer);
          await _openSheet(tester);
        }
        expectNoParentheses(_send);
      });
    });
  }

  testWidgets('375x667 RU: the «Tags» button is as high as other buttons, '
      'with and without a chosen tag', (tester) async {
    final wire = _wire();
    wire.tags['Соседи'] = [_hugo];
    await wire.run(tester, () async {
      final button = find.byKey(ForwardTagsButton.buttonKey);
      final height = tester.element(button).tt.buttonHeight;
      expect(_painted(tester, button).height, height);

      wire.cubit.toggleTagFilter('T-Соседи', {_hugo});
      await tester.pumpAndSettle();
      expect(wire.cubit.state.tagFilter, isNotEmpty);
      expect(_painted(tester, button).height, height);
    });
  });

  for (final (size, locale, dark) in [
    (const Size(375, 667), const Locale('ru'), false),
    (const Size(375, 667), const Locale('ru'), true),
    (kWideForwardSurface, const Locale('en'), false),
    (kWideForwardSurface, const Locale('en'), true),
  ]) {
    testWidgets('${size.width.round()}x${size.height.round()} '
        '${locale.languageCode}, ${dark ? 'dark' : 'light'} theme: the '
        'primary Forward actions are outlined with brand ink, not filled', (
      tester,
    ) async {
      final wire = _wire();
      await wire.run(
        tester,
        size: size,
        locale: locale,
        theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
        () async {
          void expectOutlined(Finder button) {
            final context = tester.element(button);
            final scheme = Theme.of(context).colorScheme;
            expect(
              scheme.brightness,
              dark ? Brightness.dark : Brightness.light,
            );
            expect(
              find.descendant(
                of: button,
                matching: find.byType(OutlinedButton),
                matchRoot: true,
              ),
              findsOneWidget,
            );
            final material = tester.widget<Material>(
              find
                  .descendant(of: button, matching: find.byType(Material))
                  .first,
            );
            expect(material.color?.a ?? 0, 0, reason: 'no fill');
            final label = tester.renderObject<RenderParagraph>(
              find.descendant(of: button, matching: find.byType(RichText)).last,
            );
            expect(label.text.style?.color, scheme.primary);
            expect(label.text.style?.fontSize, 14);
            expect(label.text.style?.fontWeight, FontWeight.w600);
            expect(
              _painted(tester, button).height,
              greaterThanOrEqualTo(context.tt.buttonHeight),
            );
          }

          await _pick(tester, [_hugo, _ivy]);
          if (size.width < 600) {
            expectOutlined(_footer);
            await _openSheet(tester);
          }
          expectOutlined(_send);
          expect(tester.takeException(), isNull);
        },
      );
    });
  }

  testWidgets('1440x900: a Request that fails to load keeps the column of the '
      'loaded screen', (tester) async {
    final wire = _wire();
    wire.errors['ForwardCandidatesFetch'] = const {
      'message': 'Request not found',
    };
    await wire.run(
      tester,
      size: kWideForwardSurface,
      locale: const Locale('en'),
      () async {
        final panel = find.byType(ScreenLoadErrorPanel);
        expect(panel, findsOneWidget);
        // The line under the top bar, the topmost one on the screen.
        Rect topBarDivider() => find
            .byType(TenturaHairlineDivider)
            .evaluate()
            .map((element) {
              final box = element.renderObject! as RenderBox;
              return box.localToGlobal(Offset.zero) & box.size;
            })
            .reduce((a, b) => a.top <= b.top ? a : b);
        final errorDivider = topBarDivider();
        final details = tester.getRect(
          find.descendant(of: panel, matching: find.text('Details')),
        );
        final detailsRow = tester.getRect(
          find.descendant(of: panel, matching: find.byType(ListTile)),
        );

        wire.errors.clear();
        await tester.tap(
          find.descendant(of: panel, matching: find.byType(FilledButton)),
        );
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        final loaded = topBarDivider();

        expect(errorDivider.left, loaded.left);
        expect(errorDivider.right, loaded.right);
        for (final rect in [details, detailsRow]) {
          expect(rect.left, greaterThanOrEqualTo(loaded.left));
          expect(rect.right, lessThanOrEqualTo(loaded.right));
        }
      },
    );
  });

  for (final (size, locale, scale) in [
    (const Size(375, 667), const Locale('ru'), 1.0),
    (const Size(375, 667), const Locale('ru'), 1.3),
    (kWideForwardSurface, const Locale('en'), 1.0),
    (kWideForwardSurface, const Locale('en'), 1.3),
  ]) {
    testWidgets('${size.width.round()}x${size.height.round()} '
        '${locale.languageCode}, text scale $scale: the search label over a field in use is at '
        'least 14 px', (tester) async {
      final wire = _wire();
      await wire.run(
        tester,
        size: size,
        locale: locale,
        textScale: scale,
        () async {
          final search = find.byType(TenturaSearchField);
          final label = tester.widget<TenturaSearchField>(search).hintText;
          final input = find.descendant(
            of: search,
            matching: find.byType(EditableText),
          );
          await tester.tap(input);
          await tester.pumpAndSettle();
          expect(tester.widget<EditableText>(input).focusNode.hasFocus, isTrue);

          void expectLegible(String state) {
            final texts = find.descendant(
              of: search,
              matching: find.text(label, findRichText: true),
            );
            var checked = 0;
            for (final element in texts.evaluate()) {
              var opacity = 1.0;
              element.visitAncestorElements((ancestor) {
                final widget = ancestor.widget;
                if (widget is AnimatedOpacity) opacity *= widget.opacity;
                if (widget is Opacity) opacity *= widget.opacity;
                return widget is! TenturaSearchField;
              });
              if (opacity == 0) continue;
              checked++;
              final paragraph = element.renderObject! as RenderParagraph;
              // What the eye sees: the style size under the paint transform.
              final scale = paragraph.getTransformTo(null).storage[0];
              expect(
                paragraph.text.style!.fontSize! * scale,
                greaterThanOrEqualTo(14 - 0.01),
                reason: state,
              );
            }
            expect(
              checked,
              greaterThan(0),
              reason: '$state: the field still shows its name',
            );
          }

          expectLegible('focused');
          await tester.enterText(input, 'a');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          expectLegible('filled, not focused');
        },
      );
    });
  }
}
