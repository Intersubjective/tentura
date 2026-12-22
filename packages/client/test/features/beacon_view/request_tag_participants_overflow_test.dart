import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../../support/tag_participants_harness.dart';
import 'beacon_view_screen_harness.dart';

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);

  for (final (language, label) in [
    ('en', tagParticipantsEn),
    ('ru', tagParticipantsRu),
  ]) {
    for (final (viewer, access) in [
      (tagAnn, BeaconAccessLevel.author),
      (tagBob, BeaconAccessLevel.member),
    ]) {
      for (final (surface, tab, body) in [
        ('Now', TestIds.beaconTabNow, BeaconNowSurface),
        ('Chat', TestIds.beaconTabRoom, BeaconRoomSurface),
        ('People', TestIds.beaconTabPeople, BeaconPeopleSurface),
        ('expanded split', null, BeaconRoomSurface),
      ]) {
        testWidgets('one Request menu item on $surface for ${access.name} '
            '($language)', (tester) async {
          await pumpBeaconViewHarness(
            tester,
            size: tab == null
                ? kBeaconViewHarnessExpanded
                : kBeaconViewHarnessCompact,
            beaconState: tagParticipantsState(viewer: viewer, access: access),
            threadsState: beaconViewHarnessThreadsState(authorId: viewer.id),
            viewTab: 'now',
            locale: Locale(language),
          );
          await tester.pumpAndSettle();
          if (tab != null) {
            await tester.tap(find.byKey(TestIds.key(tab)));
            await tester.pumpAndSettle();
          } else {
            expect(find.byType(BeaconNowSurface), findsOneWidget);
          }
          expect(find.byType(body), findsOneWidget);
          expect(find.byType(BeaconOverflowMenu), findsOneWidget);
          await openRequestOverflow(tester);
          final menuItems = find.byType(PopupMenuItem<String>);
          expect(
            find.descendant(of: menuItems, matching: find.text(label)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: menuItems,
              matching: find.text(
                label == tagParticipantsEn
                    ? tagParticipantsRu
                    : tagParticipantsEn,
              ),
            ),
            findsNothing,
          );
        });
      }
    }
  }

  testWidgets('the people-tags switch controls the Request menu action', (
    tester,
  ) async {
    final state = tagParticipantsState();
    for (final enabled in [false, true]) {
      await pumpTagParticipantsOverflow(
        tester,
        state: state,
        peopleTagsEnabled: enabled,
      );
      await openRequestOverflow(tester);
      final menuItems = find.byType(PopupMenuItem<String>);
      expect(menuItems, findsWidgets);
      expect(
        find.descendant(of: menuItems, matching: find.text(tagParticipantsEn)),
        enabled ? findsOneWidget : findsNothing,
      );
      await tester.tapAt(const Offset(2, 450));
      await tester.pumpAndSettle();
      expect(menuItems, findsNothing);
    }
  });

  const observer = Profile(id: 'observer', displayName: 'Observer');
  for (final (kind, viewer, access) in [
    (BeaconKind.request, observer, BeaconAccessLevel.observer),
    (BeaconKind.post, tagBob, BeaconAccessLevel.member),
    (BeaconKind.post, observer, BeaconAccessLevel.observer),
  ]) {
    testWidgets('the ${kind.name} menu offers no participant tagging to '
        'a ${access.name} without eligibility', (tester) async {
      await pumpBeaconViewHarness(
        tester,
        size: kBeaconViewHarnessCompact,
        beaconState: tagParticipantsState(
          viewer: viewer,
          access: access,
          kind: kind,
        ),
        threadsState: beaconViewHarnessThreadsState(authorId: viewer.id),
        viewTab: 'now',
      );
      await tester.pumpAndSettle();
      await openRequestOverflow(tester);
      final menuItems = find.byType(PopupMenuItem<String>);
      expect(menuItems, findsWidgets);
      for (final label in [
        tagParticipantsEn,
        tagParticipantsRu,
        'Tag from participants',
        'Тег из участников',
      ]) {
        expect(
          find.descendant(of: menuItems, matching: find.text(label)),
          findsNothing,
        );
      }
    });
  }
}
