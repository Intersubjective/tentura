import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

Finder stackAvatar(Profile profile) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == profile.id,
);

Finder _avatarRing(Finder pile, Finder avatar) {
  final circularBorders = find.byWidgetPredicate(
    (widget) {
      if (widget is! DecoratedBox) return false;
      final decoration = widget.decoration;
      return decoration is BoxDecoration &&
          decoration.shape == BoxShape.circle &&
          decoration.border is Border;
    },
    description: 'circular decoration with a border',
  );
  final ring = find.ancestor(
    of: avatar,
    matching: find.descendant(of: pile, matching: circularBorders),
  );
  expect(ring, findsOneWidget, reason: 'Each face has its own ring.');
  return ring;
}

BorderSide _ringStroke(WidgetTester tester, Finder ring) {
  final decoration =
      tester.widget<DecoratedBox>(ring).decoration as BoxDecoration;
  expect(decoration.shape, BoxShape.circle);
  final border = decoration.border! as Border;
  expect(border.isUniform, isTrue);
  expect(border.top.style, BorderStyle.solid);
  return border.top;
}

void expectAvatarStackLayout(
  WidgetTester tester,
  Finder pile,
  List<Profile> profiles,
) {
  final origin = tester.getTopLeft(pile);
  final context = tester.element(pile);
  final cardColor = Theme.of(context).colorScheme.surfaceContainerLowest;
  expect(context.tt.card, cardColor);

  final actual = [
    for (final profile in profiles)
      _faceLayout(tester, pile, stackAvatar(profile), origin),
  ];
  expect(tester.getSize(pile), const Size(60, 24));
  expect(actual, [
    for (final x in [0.0, 18.0, 36.0])
      (Offset(x, 0), const Size.square(24), 2.0, cardColor),
  ]);
}

(Offset, Size, double, Color) _faceLayout(
  WidgetTester tester,
  Finder pile,
  Finder face,
  Offset origin,
) {
  final stroke = _ringStroke(tester, _avatarRing(pile, face));
  return (
    tester.getTopLeft(face) - origin,
    tester.getSize(face),
    stroke.width,
    stroke.color,
  );
}

void expectAvatarRingsWithinStack(
  WidgetTester tester,
  Finder pile,
  List<Profile> profiles,
) {
  final bounds = tester.getRect(pile);
  final paintedBounds = [
    for (final profile in profiles) ...[
      tester.getRect(stackAvatar(profile)),
      _paintedRingBounds(tester, _avatarRing(pile, stackAvatar(profile))),
    ],
  ];
  expect(
    paintedBounds,
    everyElement(
      isA<Rect>()
          .having(
            (rect) => rect.left,
            'left',
            greaterThanOrEqualTo(bounds.left),
          )
          .having((rect) => rect.top, 'top', greaterThanOrEqualTo(bounds.top))
          .having(
            (rect) => rect.right,
            'right',
            lessThanOrEqualTo(bounds.right),
          )
          .having(
            (rect) => rect.bottom,
            'bottom',
            lessThanOrEqualTo(bounds.bottom),
          ),
    ),
  );
}

Rect _paintedRingBounds(WidgetTester tester, Finder ring) =>
    tester.getRect(ring).inflate(_ringStroke(tester, ring).strokeOutset);

RenderStack avatarPaintStack(WidgetTester tester, Finder pile) {
  final stack = find.descendant(of: pile, matching: find.byType(Stack)).first;
  return tester.renderObject<RenderStack>(stack);
}

int avatarPaintLayer(
  WidgetTester tester,
  RenderStack stack,
  Finder item,
) {
  RenderObject? layer = tester.renderObject<RenderObject>(item);
  while (layer != null && layer.parent != stack) {
    layer = layer.parent;
  }
  expect(layer, isA<RenderBox>(), reason: 'The item must paint in the stack.');
  final index = stack.getChildrenAsList().indexOf(layer! as RenderBox);
  expect(index, greaterThanOrEqualTo(0));
  return index;
}

void expectLaterFacesPaintOnTop(
  WidgetTester tester,
  Finder pile,
  List<Profile> profiles,
) {
  final stack = avatarPaintStack(tester, pile);
  final layers = [
    for (final profile in profiles)
      avatarPaintLayer(tester, stack, stackAvatar(profile)),
  ];
  expect(layers, orderedEquals([...layers]..sort()));
  expect(layers.toSet(), hasLength(profiles.length));
}
