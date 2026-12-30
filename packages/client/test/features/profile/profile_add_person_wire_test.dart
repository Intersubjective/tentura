@Tags(['repo-files'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import 'profile_people_test_fixture.dart';
import 'ui/own_profile_screen_fixture.dart';

void main() {
  setUpAll(initializeDateFormatting);

  testWidgets(
    'Profile management renders from the fetched profile and saves one unpinned person without an invitation',
    (tester) async {
      await withWireOwnProfile(tester, (viewer, sent) async {
        await mountOwnProfileScreen(tester, viewer: viewer);
        expect(find.text(wireProfileName), findsOneWidget);
        final creates = sent.where(
          (request) => request.operationName == 'PhantomCreate',
        );
        void expectManagementTiles() {
          for (final label in ['My People', 'Invitations']) {
            expect(find.widgetWithText(TenturaMenuTile, label), findsOneWidget);
          }
        }

        expectManagementTiles();
        expect(creates, isEmpty);
        expectNoInviteWrite(sent);
        final l10n = lookupL10n(const Locale('en'));
        expectNoFriendsMounted();
        await openProfileAddPerson(tester, l10n);
        expectNoFriendsMounted();
        await saveProfilePerson(tester, l10n);
        expect(creates, hasLength(1));
        expect(creates.single.variables['name'], newPersonName);
        expect(creates.single.variables['position'], isNull);
        expectNoInviteWrite(sent);
        await tapProfileControl(tester, find.text(l10n.personCreateNotNow));
        expectNoInviteWrite(sent);
        expectNoFriendsMounted();
        expectManagementTiles();
      });
    },
  );

  for (final (locale, title) in const [
    (Locale('en'), 'New person'),
    (Locale('ru'), 'Новый человек'),
  ]) {
    testWidgets(
      'Profile management opens an empty sheet directly and closing it writes nothing ($locale)',
      (tester) async {
        await withWireOwnProfile(tester, (viewer, sent) async {
          await mountOwnProfileScreen(tester, viewer: viewer, locale: locale);
          final l10n = lookupL10n(locale);
          final add = find.byIcon(Icons.person_add);
          final originalRoute = ModalRoute.of(
            tester.element(find.text(wireProfileName)),
          )!;
          expect(originalRoute.isCurrent, isTrue);
          await openProfileAddPerson(tester, l10n);
          expectNoFriendsMounted();
          expect(find.text(title), findsOneWidget);
          final field = personNameField(l10n);
          expect(field, findsOneWidget);
          final editor = find.descendant(
            of: field,
            matching: find.byType(EditableText),
          );
          expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
          expect(originalRoute.isCurrent, isFalse);
          expect(ModalRoute.of(tester.element(field))!.isCurrent, isTrue);
          await tapProfileControl(
            tester,
            find.byTooltip(l10n.buttonClose).hitTestable(),
          );
          expect(find.text(title), findsNothing);
          expect(
            originalRoute.isCurrent,
            isTrue,
            reason: 'One close returns directly to Profile',
          );
          expect(add.hitTestable(), findsOneWidget);
          expectNoFriendsMounted();
          expect(
            sent.map((request) => request.operationName),
            isNot(contains('PhantomCreate')),
          );
          expectNoInviteWrite(sent);
        });
      },
    );
  }
}
