import 'dart:ui' show ClipOp;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/widget/beacon_card_primitives.dart';

const _bodyKey = ValueKey('request body');
const _footerKey = ValueKey('request footer');
const _blankFooterKey = ValueKey('blank footer space');

Finder get requestShell => find.byType(BeaconCardShell);
Finder get requestSurface =>
    find.descendant(of: requestShell, matching: find.byType(Material)).first;
Finder get requestBody => find.byKey(_bodyKey);
Finder get requestFooter => find.byKey(_footerKey);
Finder get blankRequestFooter => find.byKey(_blankFooterKey);
Finder get requestFooterButton => find.text('Forward request');

Future<void> mountCardShell(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  TextDirection direction = TextDirection.ltr,
  bool muted = false,
  bool attention = false,
  VoidCallback? onTap,
  VoidCallback? onForward,
  FocusNode? footerFocus,
  bool appFocusRing = false,
}) async {
  const body = SizedBox(
    key: _bodyKey,
    height: 48,
    child: Center(child: Text('Help plant the garden')),
  );
  final footer = Row(
    key: _footerKey,
    children: [
      const Expanded(child: SizedBox(key: _blankFooterKey, height: 48)),
      TextButton(
        onPressed: onForward ?? () {},
        focusNode: footerFocus,
        child: const Text('Forward request'),
      ),
    ],
  );
  final card = BeaconCardShell(
    attention: attention,
    muted: muted,
    onTap: onTap,
    bodyMinHeight: 0,
    footer: footer,
    child: body,
  );
  await tester.pumpWidget(
    MaterialApp(
      builder: appFocusRing
          ? (_, child) => TenturaFocusRing(child: child!)
          : null,
      theme: brightness == Brightness.light
          ? TenturaTheme.light()
          : TenturaTheme.dark(),
      home: Scaffold(
        body: Center(
          child: Directionality(
            textDirection: direction,
            child: SizedBox(width: 350, child: card),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Records card-wide fills in screen coordinates. Material can paint an
/// InkWell highlight without adding an Ink widget. Compare to the resting paint
/// to ignore the static surface; narrow fills belong to the footer button.
List<({Rect bounds, Color color})> cardFills(WidgetTester tester) {
  final canvas = TestRecordingCanvas();
  final context = TestRecordingPaintingContext(canvas);
  try {
    tester
        .renderObject<RenderBox>(requestShell)
        .paint(
          context,
          tester.getTopLeft(requestShell),
        );
  } finally {
    context.dispose();
  }
  final card = tester.getRect(requestSurface);
  final fills = <({Rect bounds, Color color})>[];
  var transform = Matrix4.identity();
  Rect? clip;
  final stack = <(Matrix4, Rect?)>[];
  for (final record in canvas.invocations) {
    final call = record.invocation;
    final List<Object?> args = call.positionalArguments;
    switch (call.memberName) {
      case #save || #saveLayer:
        stack.add((Matrix4.copy(transform), clip));
      case #restore:
        (transform, clip) = stack.removeLast();
      case #translate:
        transform.translateByDouble(args[0] as double, args[1] as double, 0, 1);
      case #transform:
        transform.multiply(Matrix4.fromList(args[0] as List<double>));
      case #clipRect || #clipRRect || #clipPath:
        if (call.namedArguments[#clipOp] == ClipOp.difference) continue;
        final bounds = MatrixUtils.transformRect(transform, _bounds(args[0]));
        clip = clip?.intersect(bounds) ?? bounds;
      case #drawRect || #drawRRect || #drawPath:
        final paint = args[1] as Paint;
        if (paint.style != PaintingStyle.fill || paint.color.a == 0) continue;
        final drawn = MatrixUtils.transformRect(transform, _bounds(args[0]));
        final bounds = clip?.intersect(drawn) ?? drawn;
        if (bounds.overlaps(card) && bounds.width > card.width / 2) {
          fills.add((bounds: bounds, color: paint.color));
        }
    }
  }
  return fills;
}

Rect _bounds(Object? shape) => switch (shape) {
  Rect() => shape,
  RRect() => shape.outerRect,
  Path() => shape.getBounds(),
  _ => throw ArgumentError.value(shape),
};

List<Rect> stateLayerRects(
  WidgetTester tester,
  List<({Rect bounds, Color color})> resting,
) {
  // Subtract as a list, not a set: identical overlaid fills are still two.
  final unchanged = resting.toList();
  return [
    for (final fill in cardFills(tester))
      if (!unchanged.remove(fill)) fill.bounds,
  ];
}

bool matchesCardBounds(Rect candidate, Rect card) =>
    (candidate.left - card.left).abs() <= 1 &&
    (candidate.top - card.top).abs() <= 1 &&
    (candidate.right - card.right).abs() <= 1 &&
    (candidate.bottom - card.bottom).abs() <= 1;

void expectWholeCardLayer(
  List<Rect> layers, {
  required Rect surface,
  required Rect footer,
}) {
  expect(layers, hasLength(1), reason: 'One visible card state layer');
  final layer = layers.single;
  expect(layer.left, closeTo(surface.left, 1));
  expect(layer.top, closeTo(surface.top, 1));
  expect(layer.right, closeTo(surface.right, 1));
  expect(layer.bottom, closeTo(surface.bottom, 1));
  expect(
    layer.intersect(footer),
    footer,
    reason: 'State covers the footer too',
  );
}
