import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_no_contacts.dart';
import 'package:tentura/features/friends/ui/screen/friends_screen.dart';
import 'package:tentura/features/friends/ui/widget/people_without_accounts.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';

import 'support/e2e_test_helpers.dart';
import 'support/phantom_phone_helpers.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a Field invite opens the matching saved person in People',
    (
      tester,
    ) async {
      final email = '${uniqueRunId('placeholder-banner')}@test.tentura.local';
      await launchRussianPhone(tester, email);
      const name = 'Анна Соседка';
      final id = await createPhonePlaceholder(email: email, name: name);
      await openRussianPhoneField(tester);

      final cubit = readConstellationCubit(tester);
      final field =
          cubit.state.field ?? (throw StateError('Field did not load'));
      expect(field.phantoms.map((person) => person.id), [id]);
      expect(
        field.peers.where((person) => person.id != cubit.viewerId),
        isEmpty,
      );

      final banner = find.byKey(ConstellationNoContactsBanner.bannerKey);
      await pumpUntilVisible(tester, banner);
      expect(banner, findsOneWidget);
      final invite = find.descendant(
        of: banner,
        matching: find.text('Пригласить тех, кто ещё не здесь'),
      );
      expect(invite.hitTestable(), findsOneWidget);
      await tapAndSettle(tester, invite);
      await pumpUntilVisible(tester, find.byType(FriendsScreen));
      expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 0);
      expect(find.text('Новый человек'), findsNothing);

      const status = 'Ещё не в Тентуре';
      final people = find.byType(PeopleWithoutAccounts);
      final peopleStatus = find.descendant(
        of: people,
        matching: find.text(status),
      );
      await pumpUntilVisible(tester, peopleStatus);
      expect(peopleStatus.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: people, matching: find.text(name)).hitTestable(),
        findsOneWidget,
      );

      await openRussianPhoneField(tester);
      final graph = readConstellationCubit(tester).graphController;
      final position =
          graph.getPositionOrNullForId('fh:$id') ??
          (throw StateError('Placeholder was not laid out'));
      graph.jumpToPosition(position);
      await pumpBounded(tester);
      await tapAndSettle(tester, phantomMarker(id).hitTestable());
      final panel = find.byType(PhantomContextPanel);
      await pumpUntilVisible(tester, panel);
      expect(
        find.descendant(of: panel, matching: find.text(status)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panel, matching: find.text(name)),
        findsOneWidget,
      );
    },
  );
}
