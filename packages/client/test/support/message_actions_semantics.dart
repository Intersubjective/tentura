import 'package:flutter/semantics.dart';

import 'package:flutter_test/flutter_test.dart';

/// The semantics entries a screen reader or a bot can activate to open a
/// message's actions: nodes that carry [label] and a tap action. The label may
/// share its node with other text of the message.
FinderBase<SemanticsNode> messageActionsSemantics(String label) =>
    find.semantics.byPredicate(
      (node) =>
          node.label.contains(label) &&
          node.getSemanticsData().hasAction(SemanticsAction.tap),
      describeMatch: (_) => 'tappable semantics node labelled "$label"',
    );
