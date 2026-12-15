import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/repository/clipboard_image_repository.dart';
import 'package:tentura/data/repository/image_repository.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/widget/beacon_room_body.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_system_line.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import 'room_cubit_fakes.dart';
import 'support/room_body_harness.dart';
import 'support/room_hint_wire_harness.dart';

const _viewer = Profile(id: roomHintWireViewerId, displayName: 'Robin');
const _peer = Profile(id: 'Upeer0000001', displayName: 'Morgan');
final _sentAt = DateTime.utc(2026, 6, 30, 12);
const _lineId = 'Mstatus00001';

Map<String, dynamic> _row(String id, int minute, Profile author, String body) =>
    roomHintWireMessageRow(
      id: id,
      authorId: author.id,
      authorTitle: author.displayName,
      body: body,
      createdAt: _sentAt.add(Duration(minutes: minute)).toIso8601String(),
    );

BeaconParticipant _participant(Profile profile, {required bool isAuthor}) =>
    BeaconParticipant(
      id: 'p-${profile.id}',
      beaconId: kRoomCubitFakeBeaconId,
      userId: profile.id,
      userTitle: profile.displayName,
      role: isAuthor
          ? BeaconParticipantRoleBits.author
          : BeaconParticipantRoleBits.helper,
      status: 0,
      roomAccess: RoomAccessBits.admitted,
      createdAt: _sentAt,
      updatedAt: _sentAt,
    );

List<String> _ids(RoomCubit cubit) => [
  for (final message in cubit.state.messages) message.id,
];

void main() {
  for (final (from, fromLabel, asAuthor) in [
    (BeaconStatus.reviewOpen, 'Final check', true),
    (BeaconStatus.reviewOpen, 'Final check', false),
    (BeaconStatus.enoughHelp, 'Enough help', true),
  ]) {
    testWidgets(
      'the ${asAuthor ? 'author' : 'admitted helper'} sees one live '
      '$fromLabel → Closed event without losing the Discussion',
      (tester) async {
        final author = asAuthor ? _viewer : _peer;
        await GetIt.I.reset();
        addTearDown(GetIt.I.reset);
        registerRoomCubitProfileCubit(_viewer.id);
        GetIt.I
          ..registerSingleton<ImageRepository>(ImageRepository())
          ..registerSingleton<ClipboardImageRepository>(
            ClipboardImageRepository(),
          );
        final server = RoomHintWireServer()
          ..messageRows = [
            _row('m2', 1, _peer, 'The work is done.'),
            _row('m1', 0, _viewer, 'The tools are ready.'),
          ];
        final wire = (await tester.runAsync(() => RoomHintWire.start(server)))!;
        addTearDown(() => tester.runAsync(wire.close));
        final repo = RoomOverRealHintWireRepository(wire.repository)
          ..participants = [
            _participant(_viewer, isAuthor: asAuthor),
            _participant(_peer, isAuthor: !asAuthor),
          ];
        final cubit = (await tester.runAsync(() async {
          final result = roomCubitForTest(
            repo,
            realtimeSyncCase: RealtimeSyncCase(wire.realtime),
          );
          await awaitRoomCubitLoad(result).timeout(const Duration(seconds: 5));
          result.syncBeaconStatus(from, authorId: author.id);
          return result;
        }))!;
        addTearDown(() => tester.runAsync(cubit.close));

        await tester.pumpWidget(
          MultiBlocProvider(
            providers: [
              BlocProvider<RoomCubit>.value(value: cubit),
              BlocProvider<ProfileCubit>.value(
                value: RoomBodyHarnessProfileCubit(_viewer),
              ),
              BlocProvider<PresenceCubit>.value(
                value: RoomBodyHarnessPresenceCubit(),
              ),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: const TenturaResponsiveScope(
                child: Scaffold(body: BeaconRoomBody()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final before = _ids(cubit);
        expect(before, unorderedEquals(['m1', 'm2']));
        expect(
          find.textContaining('The tools are ready.', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('The work is done.', findRichText: true),
          findsOneWidget,
        );
        expect(find.byType(RoomSystemLine), findsNothing);

        final closedRow = _row(_lineId, 2, author, '')
          ..['systemMessageKind'] = BeaconRoomSystemMessageKind.statusChanged
          ..['systemPayloadJson'] = jsonEncode({
            'version': 1,
            'fromStatus': from.smallintValue,
            'toStatus': BeaconStatus.closed.smallintValue,
            'reason': 'authorCloseNow',
          });
        await tester.runAsync(() async {
          server.messageRows = [closedRow, ...server.messageRows];
          final refreshed = cubit.stream.firstWhere(
            (state) => state.messages.any((message) => message.id == _lineId),
          );
          // A room-state invalidation can race the host's lifecycle sync.
          // Only the transport's next page contains the persisted close line.
          wire.socket.frames.add(
            jsonEncode({
              'type': 'subscription',
              'path': 'entity_changes',
              'payload': {
                'entity': 'beacon',
                'id': kRoomCubitFakeBeaconId,
                'event': 'update',
                'room_state': true,
                'actor_user_id': null,
              },
            }),
          );
          cubit.syncBeaconStatus(BeaconStatus.closed);
          expect(
            _ids(cubit),
            before,
            reason: 'Write-lock must keep the loaded page',
          );
          expect(cubit.state.canWriteDiscussion, isFalse);
          // The two notifications can arrive in either order. The same row
          // must be shown once regardless of which hint brings it in.
          wire.socket.frames.add(
            jsonEncode({
              'type': 'subscription',
              'path': 'entity_changes',
              'payload': {
                'entity': 'room_message',
                'id': kRoomCubitFakeBeaconId,
                'event': 'insert',
                'message_id': _lineId,
                'actor_user_id': null,
              },
            }),
          );
          await refreshed.timeout(const Duration(seconds: 5));
        });
        await tester.pumpAndSettle();

        final input = tester.widget<TextField>(
          find.byKey(TestIds.key(TestIds.roomMessageInput)),
        );
        expect(input.enabled, isFalse);
        final beforeSend = _ids(cubit);
        expect(await cubit.sendMessage(body: 'hi'), isFalse);
        expect(repo.createMessageCalls, 0);
        expect(_ids(cubit), beforeSend);
        expect(tester.takeException(), isNull);

        expect(_ids(cubit), unorderedEquals([...before, _lineId]));
        expect(
          cubit.state.messages
              .where(
                (m) =>
                    m.systemMessageKind ==
                    BeaconRoomSystemMessageKind.statusChanged,
              )
              .single
              .id,
          _lineId,
        );
        final line = tester.widget<RoomSystemLine>(find.byType(RoomSystemLine));
        expect(line.text, contains('$fromLabel → Closed'));
        expect(
          find.textContaining('The tools are ready.', findRichText: true),
          findsOneWidget,
        );
        expect(
          find.textContaining('The work is done.', findRichText: true),
          findsOneWidget,
        );
      },
    );
  }
}
