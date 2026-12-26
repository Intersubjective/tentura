import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_activity_event.dart';
import 'package:tentura/domain/entity/beacon_activity_event_consts.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/room_baton_data.dart';
import 'package:tentura/domain/entity/room_poll_data.dart';
import 'package:tentura/domain/entity/room_read_watermark.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_person_picker.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_baton_card.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_poll_card.dart';
import 'package:tentura/features/beacon_view/domain/plan_assignable_people.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_pinned_block.dart';
import 'package:tentura/ui/util/beacon_activity_event_presenter.dart';
import 'package:tentura/ui/widget/coordination_log_row_chrome.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/participant_photo_finder.dart';
import '../beacon_threads/support/room_body_harness.dart';

const _author = Profile(id: 'u-author', displayName: 'Author');
const _id = 'u-anna';
final _now = DateTime.utc(2026, 10);
final _ann = BeaconParticipant(
  id: 'p-anna',
  beaconId: 'b1',
  userId: _id,
  userTitle: 'Ann',
  handle: 'ann',
  userHasPicture: true,
  userImageId: 'img1',
  role: BeaconParticipantRoleBits.helper,
  status: 0,
  roomAccess: RoomAccessBits.admitted,
  createdAt: _now,
  updatedAt: _now,
);

Future<void> _pump(WidgetTester tester, Widget body) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: const Locale('en'),
      home: BlocProvider<ProfileCubit>.value(
        value: RoomBodyHarnessProfileCubit(_author),
        child: TenturaResponsiveScope(child: Scaffold(body: body)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'the pinned HUD strip shows the photo of a participant who read the update',
    (tester) async {
      await _pump(
        tester,
        BeaconHudPinnedBlock(
          state: BeaconViewState(
            beacon: Beacon(
              id: 'b1',
              author: _author,
              title: 'Meeting',
              createdAt: _now,
              updatedAt: _now,
            ),
            myProfile: _author,
            roomParticipants: [
              _ann,
              _ann.copyWith(id: 'p-unread', userId: 'unread'),
            ],
            latestUpdateReaders: [
              RoomReadWatermark(userId: _id, lastSeenAt: _now),
            ],
          ),
        ),
      );
      final strip = find.byType(BeaconHudPinnedBlock);
      expect(
        find.descendant(
          of: strip,
          matching: find.text(
            lookupL10n(const Locale('en')).beaconHudCounterSeenBy(1),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: strip, matching: participantAvatar('unread')),
        findsNothing,
      );
      expect(
        find.descendant(of: strip, matching: participantPhoto(_id)),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a participant keeps their identity across Request activity surfaces',
    (tester) async {
      final beacon = Beacon(
        id: 'b1',
        author: _author,
        title: 'Meeting',
        createdAt: _now,
        updatedAt: _now,
      );
      final l10n = lookupL10n(const Locale('en'));
      void expectPhoto(String surface) {
        expect(participantAvatar(_id), findsOneWidget, reason: surface);
        expect(participantPhoto(_id), findsOneWidget, reason: surface);
      }

      await _pump(
        tester,
        BeaconHudPinnedBlock(
          state: BeaconViewState(
            beacon: beacon,
            myProfile: _author,
            roomParticipants: [_ann],
            latestUpdateReaders: [
              RoomReadWatermark(
                userId: _id,
                lastSeenAt: _now,
                userTitle: 'Ann',
                userHasPicture: true,
                userImageId: 'img1',
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text(l10n.beaconHudCounterSeenBy(1)));
      await tester.pumpAndSettle();
      expect(find.text('Ann'), findsOneWidget);
      // The pinned strip remains visible behind the readers sheet.
      final readersSheet = find.byWidgetPredicate(
        (widget) => widget is Dialog || widget is BottomSheet,
      );
      expect(
        find.descendant(of: readersSheet, matching: participantAvatar(_id)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: readersSheet, matching: participantPhoto(_id)),
        findsOneWidget,
      );
      Navigator.of(tester.element(find.text('Ann'))).pop();
      await tester.pumpAndSettle();

      await _pump(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showPlanPersonPicker(
              context,
              title: 'Assignee',
              people: planAssignablePeople(
                author: _author,
                admittedHelpers: [],
                roomParticipants: [_ann],
              ),
            ),
            child: const Text('Assign'),
          ),
        ),
      );
      await tester.tap(find.text('Assign'));
      await tester.pumpAndSettle();
      expect(find.text('Ann'), findsOneWidget);
      expectPhoto('plan assignee picker');
      Navigator.of(tester.element(find.text('Ann'))).pop();
      await tester.pumpAndSettle();

      await _pump(
        tester,
        RoomBatonCard(
          participants: [_ann],
          baton: const RoomBatonAuthorData(
            id: 'baton',
            status: RoomBatonStatus.collecting,
            allAnswered: true,
            eligibleCount: 1,
            candidates: [
              RoomBatonCandidate(
                userId: _id,
                title: 'Ann',
                tier: 1,
                response: RoomBatonResponse.canHelp,
              ),
            ],
          ),
        ),
      );
      expect(find.text('Ann'), findsOneWidget);
      expectPhoto('baton answers');

      await _pump(
        tester,
        RoomPollCard(
          participants: [_ann],
          isAuthor: true,
          poll: const RoomPollData(
            id: 'poll',
            question: 'Which day?',
            isAnonymous: false,
            totalVotes: 1,
            myVariantIds: [],
            variants: [
              RoomPollVariant(
                id: 'mon',
                description: 'Monday',
                votesCount: 1,
                voterIds: [_id],
              ),
            ],
          ),
        ),
      );
      expect(find.byTooltip('Ann'), findsOneWidget);
      expectPhoto('poll voter');

      final event = BeaconActivityEvent(
        id: 'event',
        beaconId: 'b1',
        visibility: 0,
        type: BeaconActivityEventTypeBits.beaconPublished,
        createdAt: _now,
        actorId: _id,
      );
      await _pump(
        tester,
        Builder(
          builder: (context) {
            final theme = Theme.of(context);
            return coordinationLogTabLeadRow(
              actor: _ann,
              eventIcon: Icon(
                beaconActivityLogIcon(event),
                size: kCoordinationLogEventIconSize,
                color: beaconActivityLogIconColor(theme, event),
              ),
            );
          },
        ),
      );
      expectPhoto('coordination log row');
      final logAvatar = tester.widget<TenturaAvatar>(participantAvatar(_id));
      expect(logAvatar.profile.handle, 'ann');
    },
  );
}
