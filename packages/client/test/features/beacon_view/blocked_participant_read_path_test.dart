import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/util/beacon_closure_readiness.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';

class _ProfileCubit extends Mock implements ProfileCubit {
  _ProfileCubit(Profile profile) : state = ProfileState(profile: profile);

  @override
  final ProfileState state;

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

// Standalone client CI needs no Postgres. The combined check replaces this
// example with the author's actual reads before and after the MCP call.
Map<String, dynamic> _wireRow(int status) => {
  '__typename': 'v2_BeaconParticipantRow',
  'id': 'Pgardenhelper',
  'beaconId': 'Bgarden000001',
  'userId': 'Ugardenhelper',
  'userTitle': 'Alex',
  'userHandle': null,
  'userHasPicture': false,
  'userPicHeight': 0,
  'userPicWidth': 0,
  'userBlurHash': '',
  'userImageId': '',
  'role': 2,
  'status': status,
  'roomAccess': 3,
  'opened': false,
  'createdAt': '2026-10-01T10:00:00.000Z',
  'updatedAt': '2026-10-01T10:00:00.000Z',
};

Future<({Profile author, BeaconParticipant before, BeaconParticipant after})>
_readParticipants() async {
  const capture = String.fromEnvironment('BLOCKED_PARTICIPANT_WIRE');
  final data = capture.isEmpty
      ? {'author': 'Ugardenauthor', 'before': _wireRow(5), 'after': _wireRow(7)}
      : jsonDecode(capture) as Map<String, dynamic>;
  final author = Profile(id: data['author'] as String, displayName: 'Author');
  final mapped = <BeaconParticipant>[];
  final realtime = buildTestRealtimeSync();
  try {
    for (final phase in ['before', 'after']) {
      final row = data[phase] as Map<String, dynamic>;
      final beaconId = row['beaconId'] as String;
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'BeaconParticipantList': {
            '__typename': 'query_root',
            'BeaconParticipantList': [row],
          },
        },
        sent,
        (remote) async {
          final repo = BeaconThreadsRepository(remote, realtime.port);
          try {
            mapped.add((await repo.fetchParticipants(beaconId)).single);
          } finally {
            await repo.dispose();
          }
        },
      );
      expect(sent.single.operationName, 'BeaconParticipantList');
      expect(sent.single.variables, {'beaconId': beaconId});
    }
  } finally {
    await realtime.port.dispose();
  }
  return (author: author, before: mapped.first, after: mapped.last);
}

TimelineHelpOffer _acceptedOffer(BeaconParticipant helper) => TimelineHelpOffer(
  user: Profile(id: helper.userId, displayName: helper.userTitle),
  message: 'I can help',
  createdAt: helper.createdAt,
  updatedAt: helper.updatedAt,
  roomAccess: RoomAccessBits.admitted,
  coordinationResponse: CoordinationResponseType.useful,
  admissionAction: HelpOfferAdmissionAction.accept,
  stakeState: CommitmentStakeState.acknowledged,
);

void main() {
  for (final (locale, blockedLine) in const [
    (Locale('en'), 'Helper · Blocked'),
    (Locale('ru'), 'Помощник · Заблокирован'),
  ]) {
    testWidgets(
      'People shows the helper’s Blocked status (${locale.languageCode})',
      (
        tester,
      ) async {
        final read = (await tester.runAsync(_readParticipants))!;
        await usePhoneSurface(tester);
        Future<void> show(BeaconParticipant helper) async {
          await tester.pumpWidget(
            MaterialApp(
              locale: locale,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              theme: TenturaTheme.light(),
              home: MultiBlocProvider(
                providers: [
                  BlocProvider<ProfileCubit>.value(
                    value: _ProfileCubit(read.author),
                  ),
                  BlocProvider(create: (_) => ScreenCubit.local()),
                ],
                child: Scaffold(
                  body: HelpOfferTile(
                    helpOffer: _acceptedOffer(helper),
                    beaconId: helper.beaconId,
                    beaconAuthor: read.author,
                    beaconAuthorId: read.author.id,
                    isAuthorView: true,
                    viewerIsAuthor: true,
                    participant: helper,
                    showBackupHint: false,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await show(read.before);
        expect(find.text(read.before.userTitle), findsOneWidget);
        expect(find.text(blockedLine), findsNothing);
        await show(read.after);
        expect(find.text(read.after.userTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(find.text(blockedLine), findsOneWidget);
      },
    );
  }

  test(
    'a mapped Blocked helper with an accepted offer holds up closure',
    () async {
      final read = await _readParticipants();
      final offer = _acceptedOffer(read.before);
      BeaconClosureReadiness readinessFor(BeaconParticipant participant) =>
          computeClosureReadiness(
            BeaconViewState(
              beacon: Beacon(
                id: participant.beaconId,
                author: read.author,
                createdAt: participant.createdAt,
                updatedAt: participant.updatedAt,
              ),
              myProfile: read.author,
              helpOffers: [offer],
              roomParticipants: [participant],
            ),
          );

      expect(
        readinessFor(read.before),
        BeaconClosureReadiness.waitingForReview,
      );
      expect(readinessFor(read.after), BeaconClosureReadiness.blocked);
    },
  );
}
