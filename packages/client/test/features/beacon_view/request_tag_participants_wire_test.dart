import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/help_offer_admission_action.dart';
import 'package:tentura/domain/entity/help_offer_status.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_threads_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/tag_participants_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';

const _requestId = 'BTagMembers01';
const _newTagId = 'new-crew-tag';
const _dave = Profile(id: 'pending', displayName: 'Dave');
const _fran = Profile(id: 'forward-only', displayName: 'Fran');
const _will = Profile(id: 'withdrawn', displayName: 'Will');
const _time = '2026-10-01T10:00:00.000Z';
const _deadline = Duration(seconds: 5);

Map<String, dynamic> _user(Profile p) => {
  '__typename': 'user',
  'id': p.id,
  'display_name': p.displayName,
  'description': '',
};

Map<String, dynamic> _memberRow(Profile p) => {
  '__typename': 'beacon_help_offer',
  'user': _user(p),
};

Map<String, dynamic> _offer(
  Profile p, {
  bool admitted = false,
  bool withdrawn = false,
}) => {
  '__typename': 'v2_HelpOfferWithCoordinationRow',
  'beaconId': _requestId,
  'userId': p.id,
  'message': 'I can help',
  'status': withdrawn
      ? HelpOfferStatus.inactive.smallintValue
      : HelpOfferStatus.active.smallintValue,
  'createdAt': _time,
  'updatedAt': _time,
  'roomAccess': admitted ? RoomAccessBits.admitted : RoomAccessBits.none,
  'admissionAction': admitted
      ? HelpOfferAdmissionAction.accept.smallintValue
      : null,
  'offerKind': 0,
  'stakeState': 0,
  'isDirectAuthorForward': false,
  'user': {
    '__typename': 'v2_user',
    'id': p.id,
    'displayName': p.displayName,
    'description': '',
    'trusts_viewer': false,
    'is_mutual_friend': false,
  },
};

Map<String, dynamic> _participant(
  Profile p,
  int role,
  int status,
  int access,
) => {
  '__typename': 'v2_BeaconParticipantRow',
  'id': 'participant-${p.id}',
  'beaconId': _requestId,
  'userId': p.id,
  'userTitle': p.displayName,
  'userHasPicture': false,
  'userImageId': '',
  'userBlurHash': '',
  'userPicHeight': 0,
  'userPicWidth': 0,
  'role': role,
  'status': status,
  'roomAccess': access,
  'opened': false,
  'createdAt': _time,
  'updatedAt': _time,
};

/// The forwards side of the Request has one delivered forward without any
/// admission. Its visibility in the cubit is checked before opening the menu.
class _ForwardTrail extends FakeBeaconViewForwardRepository {
  _ForwardTrail(this.viewer);

  final Profile viewer;

  @override
  Future<List<ForwardEdge>> fetchEdges({required String beaconId}) async => [
    ForwardEdge(
      id: 'forward',
      beaconId: beaconId,
      sender: viewer,
      recipient: _fran,
      createdAt: DateTime.parse(_time),
    ),
  ];

  @override
  Future<Map<String, List<String>>> fetchReasonsByBeacon({
    required String beaconId,
  }) async => {};

  @override
  Future<BeaconInvolvementData> fetchInvolvementForBeacon(
    Beacon beacon,
  ) async => (
    beacon: beacon,
    forwardedToIds: {_fran.id},
    helpOfferedIds: {tagBob.id, tagCarol.id, _dave.id},
    withdrawnIds: {_will.id},
    declinedOfferIds: <String>{},
    rejectedIds: <String>{},
    watchingIds: <String>{},
    onwardForwarderIds: <String>{},
    myForwardedRecipientNotes: <String, String>{},
    myForwardedRecipientEdgeIds: <String, String>{},
    myForwardedRecipientReadAts: <String, DateTime?>{},
    myForwardedRecipientHasOnwardChild: <String, bool>{},
    myForwardedRecipientRejected: <String, bool>{},
  );
}

class _RequestWire {
  _RequestWire(this.viewer, {required this.carolIsSteward});

  final Profile viewer;
  final bool carolIsSteward;
  Map<String, dynamic>? tag;
  // The server can skip a member at save time. The index must reflect this
  // response, not the client-side preview (which has two other people).
  Set<String> get serverMembers => {tagCarol.id};
  List<Map<String, dynamic>> get helpers => [
    _memberRow(tagBob),
    if (!carolIsSteward) _memberRow(tagCarol),
  ];

  static const _emptyAggregate = {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  };

  Future<Map<String, dynamic>> respond(WireSent request) async =>
      switch (request.operationName) {
        'BeaconFetchById' => {
          '__typename': 'query_root',
          'blocked_request_author': <Object>[],
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _requestId,
            'title': 'Bring supplies',
            'description': '',
            'needs': '',
            'tags': '',
            'created_at': _time,
            'updated_at': _time,
            'status': 0,
            'kind': 0,
            'forward_policy': 1,
            'cover_source': 0,
            'viewer_can_forward': true,
            'is_discoverable': true,
            'can_read_content': true,
            'can_read_involvement': true,
            'can_read_admitted_helpers': true,
            'access_level':
                (viewer == tagAnn
                        ? BeaconAccessLevel.author
                        : BeaconAccessLevel.member)
                    .value,
            'access_reasons':
                (viewer == tagAnn
                        ? BeaconAccessReason.author
                        : BeaconAccessReason.admitted)
                    .bit,
            'author': _user(tagAnn),
            'beacon_images': <Object>[],
            'post_draft_attachments': <Object>[],
            'active_help_offers': <Object>[],
            'participant_help_offers': <Object>[],
            'admitted_helpers': helpers,
            'help_offers_aggregate': _emptyAggregate,
            'unanswered_help_offers': _emptyAggregate,
            'admitted_helpers_aggregate': _emptyAggregate,
          },
        },
        'BeaconAdmittedHelpersRoster' => {
          '__typename': 'query_root',
          'beacon_by_pk': {
            '__typename': 'beacon',
            'id': _requestId,
            'admitted_helpers': helpers,
          },
        },
        'BeaconParticipantList' => {
          '__typename': 'query_root',
          'BeaconParticipantList': [
            _participant(
              tagAnn,
              BeaconParticipantRoleBits.author,
              BeaconParticipantStatusBits.admitted,
              RoomAccessBits.admitted,
            ),
            _participant(
              tagBob,
              BeaconParticipantRoleBits.helper,
              BeaconParticipantStatusBits.admitted,
              RoomAccessBits.admitted,
            ),
            _participant(
              tagCarol,
              carolIsSteward
                  ? BeaconParticipantRoleBits.steward
                  : BeaconParticipantRoleBits.helper,
              BeaconParticipantStatusBits.admitted,
              RoomAccessBits.admitted,
            ),
            _participant(
              _dave,
              BeaconParticipantRoleBits.candidate,
              BeaconParticipantStatusBits.offeredHelp,
              RoomAccessBits.requested,
            ),
            _participant(
              _will,
              BeaconParticipantRoleBits.helper,
              BeaconParticipantStatusBits.withdrawn,
              RoomAccessBits.left,
            ),
          ],
        },
        'BeaconRoomStateGet' => {
          '__typename': 'query_root',
          'BeaconRoomStateGet': {
            '__typename': 'v2_BeaconRoomStateRow',
            'beaconId': _requestId,
            'currentLine': '',
            'currentLineRevision': 0,
            'updatedAt': _time,
          },
        },
        'BeaconUpdateSeenBy' => {
          '__typename': 'query_root',
          'beaconUpdateSeenBy': <Object>[],
        },
        'HelpOffersWithCoordination' => {
          '__typename': 'query_root',
          'helpOffersWithCoordination': [
            _offer(tagBob, admitted: true),
            if (!carolIsSteward) _offer(tagCarol, admitted: true),
            _offer(_dave),
            _offer(_will, withdrawn: true),
          ],
        },
        'MyHelpOffer' => {
          '__typename': 'query_root',
          'myHelpOffer': _offer(tagBob, admitted: true),
        },
        'PersonTagCreate' => {
          '__typename': 'mutation_root',
          'personTagCreate': tag = {
            '__typename': 'v2_PersonTag',
            'id': _newTagId,
            'name': request.variables['name'],
            'glyph': request.variables['glyph'] ?? '',
            'color': request.variables['color'],
            'ord': 0,
            'count': serverMembers.length,
            'countOffField': 0,
          },
        },
        'PersonTags' => {
          '__typename': 'query_root',
          'personTags': [?tag],
        },
        'PersonTagMemberships' => {
          '__typename': 'query_root',
          'personTagMemberships': [
            if (tag != null)
              {
                '__typename': 'v2_PersonTagMembers',
                'tagId': _newTagId,
                'personIds': serverMembers.toList(),
                'inherited': <Object>[],
              },
          ],
        },
        _ => throw StateError('Unexpected operation ${request.operationName}'),
      };
}

void main() {
  for (final (viewer, steward, save) in [
    (tagBob, false, true),
    (tagAnn, false, false),
    (tagBob, true, false),
  ]) {
    final membership = steward
        ? 'including the steward'
        : 'including admitted helpers';
    testWidgets(
      '${viewer.displayName} previews only other current members '
      '$membership and ${save ? 'saves the server membership' : 'can cancel without creating a tag'}',
      (tester) async {
        final wire = _RequestWire(viewer, carolIsSteward: steward);
        final requests = <WireSent>[];
        late Completer<void> finished;
        late Future<void> session;
        final (cubit, tags) = (await tester.runAsync(() async {
          final ready = Completer<(BeaconViewCubit, PeopleTagsCase)>();
          finished = Completer<void>();
          session = withRemoteWire(
            const {},
            requests,
            (remote) async {
              final realtime = buildTestRealtimeSync();
              final beacons = BeaconRepository(remote, realtime.port);
              final room = BeaconThreadsRepository(remote, realtime.port);
              final forwards = _ForwardTrail(viewer);
              final tags = PeopleTagsCase(
                PeopleTagsRepository(remote),
                realtime.case_,
                env: const Env(),
                logger: Logger('participant tag wire'),
              );
              final cubit = BeaconViewCubit(
                id: _requestId,
                myProfile: viewer,
                beaconViewCase: buildTestBeaconViewCase(
                  beaconRepo: beacons,
                  roomRepo: room,
                  forward: forwards,
                  coordinationRepo: CoordinationRepository(remote),
                  realtimeSyncCase: realtime.case_,
                ),
                effects: FakeUiEffectPort(),
              );
              try {
                await tags.load().timeout(_deadline);
                bool resolved(BeaconViewState state) =>
                    state.beaconContextLoaded ||
                    state.load is BeaconViewLoadFailed ||
                    state.contextLoad == BeaconContextLoad.failed;
                if (!resolved(cubit.state)) {
                  await cubit.stream.firstWhere(resolved).timeout(_deadline);
                }
                expect(
                  cubit.state.beaconContextLoaded,
                  isTrue,
                  reason:
                      '${cubit.state.load}; ${cubit.state.contextLoadError}; '
                      'reads: ${requests.map((r) => r.operationName).toList()}',
                );
                await cubit.prefetchPeopleForwards().timeout(_deadline);
                if (cubit.state.forwardsLoading) {
                  await cubit.stream
                      .firstWhere((s) => !s.forwardsLoading)
                      .timeout(_deadline);
                }
                ready.complete((cubit, tags));
                await finished.future;
              } catch (error, stack) {
                if (!ready.isCompleted) ready.completeError(error, stack);
                rethrow;
              } finally {
                await cubit.close();
                await tags.dispose();
                await room.dispose();
                await beacons.dispose();
                await forwards.dispose();
                await realtime.port.dispose();
              }
            },
            responseFor: wire.respond,
          );
          return ready.future.timeout(const Duration(seconds: 15));
        }))!;
        try {
          expect(
            requests.map((r) => r.operationName),
            containsAll([
              'BeaconFetchById',
              'BeaconParticipantList',
              'HelpOffersWithCoordination',
            ]),
          );
          expect(
            cubit.state.roomParticipants.map((p) => p.userId),
            containsAll([_dave.id, _will.id, tagCarol.id]),
          );
          expect(
            cubit.state.helpOffers.map((o) => o.user.id),
            containsAll([_dave.id, _will.id]),
          );
          expect(
            cubit.state.myForwards.map((e) => e.recipient.id),
            contains(_fran.id),
            reason:
                'Forward trail: ${cubit.state.forwardsLoad}; '
                '${cubit.state.forwardsLoadError}',
          );
          final log = Logger('tag editor');
          final errors = <String>[];
          final logs = log.onRecord.listen(
            (record) => errors.add(record.message),
          );
          addTearDown(logs.cancel);
          GetIt.I
            ..registerSingleton<Logger>(log)
            ..registerSingleton<PeopleTagsCase>(tags);
          addTearDown(GetIt.I.reset);
          await pumpTagParticipantsOverflow(
            tester,
            state: cubit.state,
            cubit: cubit,
          );
          await openRequestOverflow(tester);
          await selectTagParticipants(tester, tagParticipantsEn);
          expect(tagStack, findsOneWidget);
          final stack = tester.widget<TenturaAvatarStack>(tagStack);
          expect(
            stack.profiles.map((p) => p.id),
            unorderedEquals([
              if (viewer == tagAnn) tagBob.id else tagAnn.id,
              tagCarol.id,
            ]),
          );
          expect(tags.tags, isEmpty);
          await tester.enterText(tagNameField, 'Crew2');
          await tester.pump();
          if (save) {
            await tester.runAsync(() async {
              await tester.tap(tagSave);
              // The Ferry session runs on the real clock, not the widget clock.
              final deadline = DateTime.now().add(_deadline);
              while (tags.peopleInTag(_newTagId).isEmpty &&
                  errors.isEmpty &&
                  DateTime.now().isBefore(deadline)) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
            });
          } else {
            final cancel = MaterialLocalizations.of(
              tester.element(tagDialog),
            ).cancelButtonLabel;
            await tester.tap(inTagDialog(find.text(cancel)));
          }
          await tester.pumpAndSettle();
          expect(tagDialog, findsNothing, reason: errors.join('\n'));
          final creates = requests.where(
            (r) => r.operationName == 'PersonTagCreate',
          );
          if (save) {
            expect(creates, hasLength(1));
            expect(creates.single.variables, containsPair('name', 'Crew2'));
            expect(
              creates.single.variables,
              containsPair('fromBeaconId', _requestId),
            );
            expect(tags.peopleInTag(_newTagId), wire.serverMembers);
            expect(tags.tags.single.name, 'Crew2');
          } else {
            expect(creates, isEmpty);
            expect(tags.tags, isEmpty);
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() async {
            finished.complete();
            await session.timeout(_deadline);
          });
        }
      },
    );
  }
}
