import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_tag_row.dart';

// A row chip, a map label and a menu title all spell the same name. Never
// count a chip as evidence that the map or the menu surface was rendered.
Finder fieldTagChip(String name) => find.descendant(
  of: find.byType(ConstellationTagRow),
  matching: find.byWidgetPredicate((w) => w is PersonTagChip && w.name == name),
);

Finder fieldHullLabel(String name) => find.byElementPredicate(
  (e) =>
      e.widget is Text &&
      (e.widget as Text).data == name &&
      e.findAncestorWidgetOfExactType<ConstellationBody>() != null &&
      e.findAncestorWidgetOfExactType<ConstellationTagRow>() == null,
);

Finder tagMenuTitle(String name) => find.byElementPredicate(
  (e) =>
      e.widget is Text &&
      (e.widget as Text).data == name &&
      e.findAncestorWidgetOfExactType<ConstellationBody>() == null,
);

Finder get tagMenuFaces => find.byElementPredicate(
  (e) =>
      e.widget is TenturaAvatarStack &&
      e.findAncestorWidgetOfExactType<ConstellationBody>() == null,
);
