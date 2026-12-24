import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';

import '../../support/avatar_stack_geometry.dart';

const _profiles = [
  Profile(id: 'a', displayName: 'Alex Lin'),
  Profile(id: 'b', displayName: 'Beth Martin'),
  Profile(id: 'c', displayName: 'Cam Noor'),
];

Future<void> _pumpStack(WidgetTester tester) => tester.pumpWidget(
  MaterialApp(
    theme: TenturaTheme.light(),
    home: const Center(child: TenturaAvatarStack(profiles: _profiles)),
  ),
);

void main() {
  testWidgets('the stack fits three 24 px faces with 2 px card rings', (
    tester,
  ) async {
    await _pumpStack(tester);
    expectAvatarStackLayout(tester, find.byType(TenturaAvatarStack), _profiles);
  });

  testWidgets('later faces paint above earlier faces where they overlap', (
    tester,
  ) async {
    await _pumpStack(tester);
    expectLaterFacesPaintOnTop(
      tester,
      find.byType(TenturaAvatarStack),
      _profiles,
    );
  });

  testWidgets('the full thickness of every ring stays inside the stack', (
    tester,
  ) async {
    await _pumpStack(tester);
    expectAvatarRingsWithinStack(
      tester,
      find.byType(TenturaAvatarStack),
      _profiles,
    );
  });
}
