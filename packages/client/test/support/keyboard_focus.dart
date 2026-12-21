import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Whether primary focus belongs to the control (or one of its descendants),
/// not to an enclosing Focus or FocusScope on the page.
bool ownsPrimaryFocus(Finder control) {
  final node = FocusManager.instance.primaryFocus;
  final focused = node?.context;
  if (focused is! Element || node is FocusScopeNode) return false;

  final targets = control.evaluate().toSet();
  if (targets.contains(focused)) return true;
  var found = false;
  focused.visitAncestorElements((element) {
    found = targets.contains(element);
    return !found;
  });
  return found;
}

/// Whether the label belongs to the active focus target, regardless of the
/// widget (button, InkWell, or custom Focus) providing that target.
/// Pair this with [ownsPrimaryFocus] on the enclosing surface when checking
/// traversal: a Focus wrapping the entire page is not a focused menu item.
bool labelHasPrimaryFocus(Finder label) {
  final node = FocusManager.instance.primaryFocus;
  if (node == null || node is FocusScopeNode) return false;
  return label.evaluate().any(
    (element) => identical(Focus.maybeOf(element, scopeOk: false), node),
  );
}
