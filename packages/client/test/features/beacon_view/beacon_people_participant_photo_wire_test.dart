import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/consts.dart' show serverImageUrl;
import 'package:tentura/design_system/components/server_image_provider.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../../support/participant_photo_finder.dart';
import '../../support/people_tags_widget_harness.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/support/room_body_harness.dart';
import 'beacon_view_case_test_support.dart';

const _beaconId = 'Bphoto';
const _author = Profile(id: 'Uauthor', displayName: 'Автор');
const _helperId = 'Uanna';
const _name = 'Анна';
const _time = '2026-10-01T10:00:00.000Z';
const _ru = Locale('ru');

void main() {
  for (final (label, role, roster) in [
    ('From Post row', BeaconParticipantRoleBits.addressee, <Profile>[]),
    (
      'active helper from the room list',
      BeaconParticipantRoleBits.helper,
      <Profile>[],
    ),
    (
      'active helper with an unnamed roster profile',
      BeaconParticipantRoleBits.helper,
      const [Profile(id: _helperId)],
    ),
  ]) {
    testWidgets('People tab shows the wire photo for the $label', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final realtime = buildTestRealtimeSync();
      addTearDown(realtime.port.dispose);
      final beacon = TrackingBeaconRepository()
        ..fetchByIdHandler = ((_) async => Beacon(
          id: _beaconId,
          title: 'Встреча',
          author: _author,
          createdAt: DateTime.parse(_time),
          updatedAt: DateTime.parse(_time),
          accessLevel: BeaconAccessLevel.author,
        ))
        ..fetchAdmittedHelpersHandler = (_) async => roster;
      addTearDown(beacon.dispose);
      final sent = <WireSent>[];
      await withRemoteWire(
        {
          'BeaconRoomStateGet': {
            '__typename': 'query_root',
            'BeaconRoomStateGet': {
              '__typename': 'v2_BeaconRoomStateRow',
              'beaconId': _beaconId,
              'currentLine': '',
              'currentLineRevision': 0,
              'updatedAt': _time,
            },
          },
          'BeaconParticipantList': {
            '__typename': 'query_root',
            'BeaconParticipantList': [
              {
                '__typename': 'v2_BeaconParticipantRow',
                'id': 'participant-anna',
                'beaconId': _beaconId,
                'userId': _helperId,
                'userTitle': _name,
                'userHandle': 'ann',
                'userHasPicture': true,
                'userImageId': 'img1',
                'userPicHeight': 64,
                'userPicWidth': 64,
                'userBlurHash': '',
                'role': role,
                'status': 0,
                'roomAccess': RoomAccessBits.admitted,
                'opened': false,
                'createdAt': _time,
                'updatedAt': _time,
              },
            ],
          },
        },
        sent,
        (remote) async {
          final repository = BeaconThreadsRepository(remote, realtime.port);
          addTearDown(repository.dispose);
          final cubit = BeaconViewCubit(
            id: _beaconId,
            myProfile: _author,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: beacon,
              roomRepo: repository,
              realtimeSyncCase: realtime.case_,
            ),
            effects: FakeUiEffectPort(),
          );
          addTearDown(cubit.close);
          for (var i = 0; i < 40 && !cubit.state.beaconContextLoaded; i++) {
            await tester.pump(const Duration(milliseconds: 25));
          }
          expect(cubit.state.beaconContextLoaded, isTrue);
          final participant = cubit.state.roomParticipants.single;
          expect(participant.userId, _helperId);
          expect(participant.userHasPicture, isTrue);
          expect(participant.userImageId, 'img1');
          expect(
            (participant.userPicWidth, participant.userPicHeight),
            (64, 64),
          );
          expect(cubit.state.admittedHelperRoster, roster);
          expect(
            sent.where((r) => r.operationName == 'BeaconParticipantList'),
            isNotEmpty,
          );
          await tester.pumpPeopleTagsWidget(
            MaterialApp(
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              locale: _ru,
              home: TenturaResponsiveScope(
                child: Scaffold(
                  body: MultiBlocProvider(
                    providers: [
                      BlocProvider<ScreenCubit>(
                        create: (_) => ScreenCubit.local(),
                      ),
                      BlocProvider<ProfileCubit>.value(
                        value: RoomBodyHarnessProfileCubit(_author),
                      ),
                      BlocProvider<PresenceCubit>.value(
                        value: RoomBodyHarnessPresenceCubit(),
                      ),
                    ],
                    child: SingleChildScrollView(
                      child: BeaconPeopleTabBody(
                        state: cubit.state,
                        beaconViewCubit: cubit,
                        l10n: lookupL10n(_ru),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text(_name), findsOneWidget);
          expect(participantAvatar(_helperId), findsOneWidget);
          expect(tester.takeException(), isNull);
          final photo = participantPhoto(_helperId);
          expect(photo, findsOneWidget);
          final avatar = tester.widget<TenturaAvatar>(
            participantAvatar(_helperId),
          );
          expect(avatar.profile.image?.id, participant.userImageId);
          final image = tester.widget<Image>(photo);
          final provider = image.image;
          expect(
            provider is ResizeImage ? provider.imageProvider : provider,
            isA<UploadedImageProvider>().having(
              (image) => image.uri.toString(),
              'avatar URL',
              serverImageUrl(authorId: _helperId, imageId: 'img1'),
            ),
          );
        },
      );
    });
  }
}
