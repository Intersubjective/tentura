import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart';

import '../../../../support/field_journey.dart';
import '../dashboard_fixture.dart';
import '../results/results_wire.dart';
import 'friends_wire.dart';

void main() {
  fieldTest(
    'personal hides remove closed results, representatives and individual Requests without an open Field entry',
    (field) async {
      await field.app.settle();
      final cubit = dashboard(field);
      await press(field, find.text('Ещё 3 запроса'));
      await field.app.settle();
      expect(find.text('Название 11'), findsOneWidget);
      expect(cubit.state.results.items.single.beaconId, 'done0');
      expect(cubit.state.friends.items.first.person.id, 'person0');
      await replaceDashboardHides(field.app, {'done0', 'B-0', 'B-11'});
      expect(cubit.state.results.items, isEmpty);
      expect(cubit.state.friends.items.single.person.id, 'person1');
      expect(cubit.state.friendRequests.items, isEmpty);
      expect(find.text('Название 11'), findsNothing);
      await replaceDashboardHides(field.app, {});
      expect(cubit.state.results.items.single.beaconId, 'done0');
      expect(cubit.state.friends.items.first.person.id, 'person0');
      expect(find.text('Название 11'), findsOneWidget);
    },
    before: FriendsWire(2).install,
    arrange: noOpen,
    window: phone,
    locale: const Locale('ru'),
    startInOverview: true,
  );

  for (final size in [phone, desktop]) {
    final wire = FriendsWire(8);
    fieldTest(
      'All friends and individual keysets, Back and revocation $size',
      (field) async {
        await field.app.settle();
        final cubit = dashboard(field);
        await press(
          field,
          find.descendant(of: friends, matching: find.text('Все')),
        );
        await field.app.settle();
        expect(field.app.address, '$kPathConstellation/overview/friends');
        expect(cubit.state.news, hasLength(2));
        final scroll = find.descendant(
          of: friends,
          matching: find.byType(Scrollable),
        );
        final more = find.text('Загрузить ещё');
        await field.tester.scrollUntilVisible(more, 180, scrollable: scroll);
        await press(field, more);
        expect(
          cubit.state.friends.items.map((p) => p.person.id),
          List.generate(8, (i) => 'person$i'),
        );
        final individual = find.text('Ещё 3 запроса');
        await field.tester.scrollUntilVisible(
          individual,
          -180,
          scrollable: scroll,
        );
        await press(field, individual);
        await field.app.settle();
        expect(
          field.app.address,
          '$kPathConstellation/overview/friendRequests',
        );
        expect(find.text('Название 11'), findsOneWidget);
        await field.tester.runAsync(() async {
          cubit.replaceField(field.cubit.state.field!.copyWith());
        });
        await field.app.until(
          'individual page reloaded',
          () => !cubit.state.friendRequests.loading,
        );
        await field.app.settle();
        expect(cubit.state.selectedFriend?.id, 'person0');
        expect(find.text('Название 11'), findsOneWidget);
        await press(field, find.text('Загрузить ещё'));
        expect(cubit.state.friendRequests.items.map((r) => r.beaconId), [
          'B-0',
          'B-11',
          'B-12',
          'B-13',
        ]);
        expect(find.text('Название 13'), findsOneWidget);
        expect(cubit.state.news, hasLength(2));
        await field.app.goBack();
        await field.app.settle();
        expect(field.app.address, '$kPathConstellation/overview/friends');
        wire.revoked = true;
        await press(field, find.text('Ещё 3 запроса'));
        await field.app.settle();
        expect(find.text('Пока нет активности друзей'), findsOneWidget);
        expect(cubit.state.selectedFriend, isNull);
        expect(cubit.state.friends.items.first.person.id, 'person1');
        expect(cubit.state.news, hasLength(2));
        expect(field.tester.takeException(), isNull);
      },
      before: wire.install,
      arrange: noOpen,
      window: size,
      locale: const Locale('ru'),
      textScale: 1.3,
      startInOverview: true,
    );
  }
}
