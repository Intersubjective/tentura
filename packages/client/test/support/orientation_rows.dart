import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/home/ui/widget/how_tentura_works_content.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

const orientationDestinations = [
  ('Posts', 'Посты', HomeTab.conversations),
  ('Requests', 'Запросы', HomeTab.work),
  ('Field', 'Поле', HomeTab.constellation),
  ('Activity', 'Активность', HomeTab.inbox),
  ('Profile', 'Профиль', HomeTab.me),
];

final orientationContent = find.byType(HowTenturaWorksContent);
final orientationRows = find.descendant(
  of: orientationContent,
  matching: find.byType(TenturaMenuTile),
);

Finder orientationRow(String name) => find.descendant(
  of: orientationContent,
  matching: find.widgetWithText(TenturaMenuTile, name),
);
