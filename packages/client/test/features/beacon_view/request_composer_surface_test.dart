import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../beacon_threads/support/compact_composer.dart';
import 'beacon_view_screen_harness.dart';
import 'request_composer_surface_expectations.dart';
import 'request_tabs_scroll_scenario.dart' show seedRequestRoom;

void main() {
  setUpAll(loadBundledBodyFont);
  setUp(resetBeaconSplitNowPaneWidth);
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final brightness in Brightness.values) {
    testWidgets(
      'the ${brightness.name} Discussion composer has clearance on the page '
      'and inside the resizable pane card',
      (tester) async {
        await usePhoneSurface(tester);
        const locale = Locale('ru');
        final room = await seedRequestRoom(tester, messageCount: 1);
        final harness = await pumpBeaconViewHarness(
          tester,
          size: kPhoneSurface,
          locale: locale,
          brightness: brightness,
          beaconState: beaconViewHarnessAuthorState(),
          threadsState: beaconViewHarnessThreadsState(),
          viewTab: kBeaconViewTabThreads,
          host: room.host,
          roomRepo: room.repo,
        );
        final composer = find.byType(BeaconRoomComposer);
        final card = find.ancestor(
          of: composer,
          matching: find.byType(TenturaTechCard),
        );
        await tester.pumpAndSettle();
        expectRequestHint(tester, locale);
        expectCompactBar(tester);

        for (final size in [kPhoneSurface, const Size(800, 900)]) {
          await resizeBeaconViewHarness(tester, harness, size);
          await tester.pumpAndSettle();
          expect(card, findsNothing, reason: 'Discussion at $size has no card');
          final scaffold = tester.element(
            find
                .ancestor(
                  of: composer,
                  matching: find.byType(Scaffold),
                )
                .first,
          );
          expect(Theme.of(scaffold).brightness, brightness);
          expect(MediaQuery.viewInsetsOf(scaffold).bottom, 0);
          expect(MediaQuery.viewPaddingOf(scaffold).bottom, 0);
          expectComposerBackground(
            tester,
            host: scaffold,
            background: Theme.of(scaffold).scaffoldBackgroundColor,
          );
          expect(inputField(tester).controller!.text, isEmpty);
          expect(
            tester.getRect(find.byType(BasicChatBody)).bottom -
                tester.getRect(roomInput).bottom,
            greaterThanOrEqualTo(8),
            reason: 'An empty composer has bottom clearance at $size',
          );
        }

        await resizeBeaconViewHarness(
          tester,
          harness,
          kBeaconViewHarnessExpanded,
        );
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        final pane = tester.widget<TenturaTechCard>(card);
        expect(pane.borderOverride, tester.element(card).tt.paneBorder);
        expect(pane.radius, TenturaRadii.pane);

        Finder inRequest(Finder matching) => find.descendant(
          of: find.byType(BeaconViewScreen),
          matching: matching,
        );
        final handle = inRequest(find.byType(TenturaVerticalResizeHandle));
        expect(handle, findsOneWidget);
        final cardRect = tester.getRect(card);

        final rail = inRequest(find.byType(NavigationRail));
        final detail = inRequest(find.byType(PaneScaffoldMessenger));
        final handleRect = tester.getRect(handle);
        final detailRect = tester.getRect(detail);
        expect(
          handleRect.center.dx,
          inInclusiveRange(cardRect.right, detailRect.left),
        );
        final railRect = tester.getRect(rail);
        final lines = _verticalPaintInGutters(
          inRequest(
            find.byWidgetPredicate(
              (widget) => widget is ColoredBox || widget is DecoratedBox,
            ),
          ),
          beforeCard: Rect.fromLTRB(
            railRect.right,
            cardRect.top,
            cardRect.left,
            cardRect.bottom,
          ),
          afterCard: Rect.fromLTRB(
            cardRect.right,
            cardRect.top,
            detailRect.left,
            cardRect.bottom,
          ),
          card: tester.element(card),
        );
        expect(
          lines,
          hasLength(2),
          reason: 'Only the rail and resize lines belong beside the card',
        );
        final railLine = lines.singleWhere(
          (line) => line.center.dx < cardRect.left,
        );
        expect(railLine.width, lessThanOrEqualTo(2));
        expect(railLine.center.dx, closeTo(railRect.right, TenturaSpacing.row));
        final splitLine = lines.singleWhere(
          (line) => line.center.dx >= cardRect.right,
        );
        expect(handleRect.contains(splitLine.center), isTrue);

        expect(inputField(tester).controller!.text, isEmpty);
        final inputRect = tester.getRect(roomInput);
        final outline = RRect.fromRectAndRadius(
          cardRect,
          const Radius.circular(TenturaRadii.pane),
        );
        final l10n = L10n.of(tester.element(composer))!;
        final controls = {
          'input': roomInput,
          'attach': find.byTooltip(l10n.beaconRoomAttachMenuTooltip),
          'emoji': roomEmoji,
          'send': roomSend,
        };
        for (final entry in controls.entries) {
          expect(entry.value, findsOneWidget);
          final rect = tester.getRect(entry.value);
          expect(rect.isEmpty, isFalse, reason: '${entry.key} occupies space');
          expect(
            [
              rect.topLeft,
              rect.topRight,
              rect.bottomLeft,
              rect.bottomRight,
            ].every(outline.contains),
            isTrue,
            reason: '${entry.key} is entirely inside the rounded card',
          );
        }

        final scaffold = find
            .ancestor(of: composer, matching: find.byType(Scaffold))
            .first;
        expect(MediaQuery.viewInsetsOf(tester.element(scaffold)).bottom, 0);
        expect(
          cardRect.bottom - inputRect.bottom,
          greaterThanOrEqualTo(16),
          reason: 'An empty composer leaves a bottom gutter inside its card',
        );

        final handleCenter = tester.getCenter(handle);
        await tester.drag(handle, const Offset(-60, 0));
        await tester.pumpAndSettle();
        expect(tester.getCenter(handle).dx, lessThan(handleCenter.dx));
        expect(tester.getSize(card).width, lessThan(cardRect.width));
        expect(tester.takeException(), isNull);
      },
    );
  }
}

/// Inspect the paint-bearing boxes, not the widget names used to create them.
/// A separator may be a narrow filled box or the side of a much wider box.
List<Rect> _verticalPaintInGutters(
  Finder candidates, {
  required Rect beforeCard,
  required Rect afterCard,
  required Element card,
}) {
  final lines = <Rect>[];
  for (final element in candidates.evaluate()) {
    // The card's own rounded outline is intentional.
    var insideCard = false;
    element.visitAncestorElements((ancestor) {
      insideCard = identical(ancestor, card);
      return !insideCard;
    });
    if (insideCard) continue;
    final box = element.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final widget = element.widget;
    void addLine(Rect line) {
      if (line.height <= line.width * 4) return;
      if ([beforeCard, afterCard].any(
        (gutter) =>
            gutter.intersect(line.inflate(0.01)).height > 0 &&
            gutter.intersect(line.inflate(0.01)).width > 0,
      )) {
        lines.add(line);
      }
    }

    final decoration = widget is DecoratedBox ? widget.decoration : null;
    final fill = switch (decoration) {
      BoxDecoration(:final color) => color,
      ShapeDecoration(:final color) => color,
      _ => widget is ColoredBox ? widget.color : null,
    };
    if (rect.width <= 8 && fill != null && fill.a > 0) {
      addLine(rect);
      continue; // Count a narrow filled and outlined box as one line.
    }

    final border = decoration is BoxDecoration ? decoration.border : null;
    final (left, right) = switch (border) {
      Border(:final left, :final right) => (left, right),
      BorderDirectional(:final start, :final end) =>
        Directionality.of(element) == TextDirection.ltr
            ? (start, end)
            : (end, start),
      _ => (BorderSide.none, BorderSide.none),
    };
    void addSide(BorderSide side, double x, {required bool left}) {
      if (side.style == BorderStyle.none || side.color.a == 0) return;
      final width = side.width == 0 ? 1.0 : side.width;
      final start = left
          ? x - side.strokeOutset
          : x + side.strokeOutset - width;
      addLine(Rect.fromLTWH(start, rect.top, width, rect.height));
    }

    addSide(left, rect.left, left: true);
    // A one-pixel divider with two painted sides is still a single line.
    if (rect.width > left.width + right.width ||
        left.style == BorderStyle.none) {
      addSide(right, rect.right, left: false);
    }
  }
  return lines;
}
