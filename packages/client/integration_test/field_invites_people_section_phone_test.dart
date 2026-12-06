import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_no_contacts.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('inviting from the Field reveals the saved person in People', (
    tester,
  ) async {
    final email = '${uniqueRunId('field-invite-people')}@test.tentura.local';
    await launchRussianPhone(tester, email);
    const name = 'Анна Соседка';
    final id = await createPhonePlaceholder(email: email, name: name);
    await openRussianPhoneField(tester);

    final cubit = readConstellationCubit(tester);
    final field = cubit.state.field!;
    expect(field.phantoms.map((person) => person.id), [id]);
    expect(field.peers.where((person) => person.id != cubit.viewerId), isEmpty);

    final banner = find.byKey(ConstellationNoContactsBanner.bannerKey);
    await pumpUntilVisible(tester, banner);
    final invite = find.descendant(
      of: banner,
      matching: find.text('Пригласить тех, кто ещё не здесь'),
    );
    expect(invite.hitTestable(), findsOneWidget);
    await tapAndSettle(tester, invite);

    await pumpUntilVisible(tester, find.byType(FriendsScreen));
    final section = find.byType(PeopleWithoutAccounts);
    final heading = find.descendant(
      of: section,
      matching: find.text('Ещё не в Тентуре'),
    );
    final row = find.descendant(of: section, matching: find.text(name));
    await pumpUntilVisible(tester, heading);
    final scroll = find.ancestor(
      of: section,
      matching: find.byType(Scrollable),
    );
    final viewport = tester.getRect(scroll.first);
    expect(tester.getTopLeft(heading).dy, greaterThanOrEqualTo(viewport.top));
    expect(
      tester.getBottomLeft(heading).dy,
      lessThanOrEqualTo(viewport.bottom),
    );
    expect(row.hitTestable(), findsOneWidget);
  });
}
