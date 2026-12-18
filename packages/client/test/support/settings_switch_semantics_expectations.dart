import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// Count exported nodes in one visual row, not just widgets wrapping a Switch.
/// A row that opens details may keep that separate action, but it must not
/// announce the switch label as part of the details action.
SemanticsNode expectSingleNamedSwitch(
  WidgetTester tester, {
  required Finder control,
  required Finder label,
  required String name,
  required bool value,
  bool hasSeparateDetailsAction = false,
}) {
  expect(control.hitTestable(), findsOneWidget);
  expect(label.hitTestable(), findsOneWidget);
  final switchBounds = tester.getRect(control);
  final labelBounds = tester.getRect(label);
  final nodes = <SemanticsNode>[];
  final named = <SemanticsNode>[];
  final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;

  void visit(SemanticsNode node, Matrix4 parentTransform) {
    final transform = parentTransform.clone();
    final local = node.transform;
    if (local != null) transform.multiply(local);
    if (!node.isMergedIntoParent) {
      final data = node.getSemanticsData();
      final bounds = MatrixUtils.transformRect(transform, node.rect);
      final describesRow =
          !data.hasAction(SemanticsAction.dismiss) &&
          (bounds.contains(switchBounds.center) ||
              bounds.contains(labelBounds.center));
      if (describesRow && data.label.contains(name)) named.add(node);
      if (describesRow &&
          (data.flagsCollection.isToggled != Tristate.none ||
              (!hasSeparateDetailsAction &&
                  data.hasAction(SemanticsAction.tap)))) {
        nodes.add(node);
      }
    }
    node.visitChildren((child) {
      visit(child, transform);
      return true;
    });
  }

  // The semantics root transforms to physical pixels; getRect is logical.
  final scale = 1 / tester.view.devicePixelRatio;
  visit(owner.rootSemanticsNode!, Matrix4.diagonal3Values(scale, scale, 1));
  expect(nodes, hasLength(1), reason: 'One actionable switch for $name');
  expect(named, nodes, reason: 'The switch itself announces $name once');
  final data = nodes.single.getSemanticsData();
  expect(name.allMatches(data.label), hasLength(1));
  expect(
    data.flagsCollection.isToggled,
    value ? Tristate.isTrue : Tristate.isFalse,
  );
  expect(data.hasAction(SemanticsAction.tap), isTrue);
  return nodes.single;
}

void activateSwitchSemantics(WidgetTester tester, SemanticsNode node) {
  tester.binding.platformDispatcher.onSemanticsActionEvent!(
    SemanticsActionEvent(
      type: SemanticsAction.tap,
      viewId: tester.view.viewId,
      nodeId: node.id,
    ),
  );
}
