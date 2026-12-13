import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Count actual exported nodes, including a second switch with a different
/// label and a separate tap target in the same visual row.
SemanticsNode expectSinglePostForwardControl(
  WidgetTester tester, {
  required String name,
  required bool enabled,
}) {
  final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
  final switchRect = tester.getRect(find.byType(Switch));
  final labelRect = tester.getRect(find.text(name));
  final rowCenter = switchRect.center.dy;
  final controls = <SemanticsNode>[];
  final exactNames = <SemanticsNode>[];

  void visit(SemanticsNode node, Matrix4 parentTransform) {
    final transform = parentTransform.clone();
    final local = node.transform;
    if (local != null) transform.multiply(local);
    if (!node.isMergedIntoParent) {
      final data = node.getSemanticsData();
      final bounds = MatrixUtils.transformRect(transform, node.rect);
      final onSameRow =
          bounds.top <= rowCenter &&
          bounds.bottom >= rowCenter &&
          (bounds.overlaps(switchRect) || bounds.overlaps(labelRect));
      final hasTap = data.hasAction(SemanticsAction.tap);
      if (data.flagsCollection.isToggled != Tristate.none ||
          (onSameRow && hasTap)) {
        controls.add(node);
      }
      if (data.label.split('\n').contains(name)) exactNames.add(node);
    }
    node.visitChildren((child) {
      visit(child, transform);
      return true;
    });
  }

  visit(owner.rootSemanticsNode!, Matrix4.identity());
  expect(
    controls,
    hasLength(1),
    reason: 'One actionable forwarding control, even under a different label',
  );
  expect(exactNames, controls, reason: 'No separate duplicate label node');
  final node = controls.single;
  final data = node.getSemanticsData();
  expect(data.label, name);
  expect(
    data.flagsCollection.isToggled,
    enabled ? Tristate.isTrue : Tristate.isFalse,
  );
  expect(data.hasAction(SemanticsAction.tap), isTrue);
  return node;
}
