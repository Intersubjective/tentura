import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';

Finder participantAvatar(String id) => find.byWidgetPredicate(
  (widget) => widget is TenturaAvatar && widget.profile.id == id,
  description: 'TenturaAvatar for $id',
);

Finder participantPhoto(String id) => find.descendant(
  of: participantAvatar(id),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is Image ||
        widget is CircleAvatar &&
            (widget.foregroundImage != null || widget.backgroundImage != null),
    description: 'avatar image provider',
  ),
);
