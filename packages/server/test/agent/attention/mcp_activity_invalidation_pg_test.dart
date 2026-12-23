@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_plan_case.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';
import 'package:tentura_server/domain/use_case/room_baton_case.dart';

import '../../support/pg_notification_recorder.dart';
import '../requests/mcp_activity_fixture.dart';
import '../requests/mcp_admission_pg_fixture.dart' show acceptTool;
import '../requests/mcp_fact_write_fixture.dart' show pinFact, pinFields;
import '../requests/mcp_plan_write_fixture.dart';
import '../requests/mcp_request_lifecycle_fixture.dart' show statusTool, writer;

enum _Change {
  planSave,
  factPin,
  // Each of these four ends one kind of obligation for its owner.
  dueStepDone(settles: 'planStepDue', leaves: {'planChangePending'}),
  turnStepDone(settles: 'planStepTurn', leaves: {'planChangePending'}),
  planAcknowledged(settles: 'planChangePending', leaves: {'planStepDue'}),
  acceptance(settles: 'helpOfferSubmitted'),
  status,
  postResponse,
  pollVote,
  baton;

  const _Change({this.settles, this.leaves = const {}});

  final String? settles;

  /// Other obligations the same person keeps on that Request.
  final Set<String> leaves;
}

Future<void> main() => registerGrantTests('activity_refresh', (fixture) {
  for (final change in _Change.values) {
    test(
      '${change.name} refreshes the same members and Activity views as the app',
      () async {
        final api = fixture();
        final target = api.oauth.target;
        final listener = await Connection.open(
          target.databaseEnv.pgEndpoint,
          settings: target.databaseEnv.pgEndpointSettings,
        );
        addTearDown(listener.close);
        await listener.execute('LISTEN entity_changes');
        final recorder = PgNotificationRecorder(
          listener.channels['entity_changes'],
        );
        addTearDown(recorder.cancel);
        Future<void> barrier(String token) => api.oauth.query(
          "SELECT pg_notify('entity_changes', @payload)",
          {
            'payload': jsonEncode({'entity': 'barrier', 'id': token}),
          },
        );

        Iterable<Object?> kindsFor(Object? rows, String request) => jsonRows(
          rows,
        ).where((r) => r['requestId'] == request).map((r) => r['kind']);
        late String request;
        late String viewerId;
        Future<List<String>> capture({required bool mcp}) async {
          // The same fixture builds both rooms; only the action differs. Two
          // rooms, because an admission or first response happens once. Users
          // differ between them, so recipients are compared by role.
          await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
          final plan = switch (change) {
            _Change.planSave => await PlanRoom.create(api, revisions: 0),
            _Change.dueStepDone ||
            _Change.turnStepDone ||
            _Change.planAcknowledged => await PlanRoom.create(api),
            _ => null,
          };
          if (change == _Change.turnStepDone) await plan!.tick();
          final offer = change == _Change.acceptance || change == _Change.status
              ? await AdmissionOffer.create(
                  api,
                  admitted: change == _Change.status,
                )
              : plan?.offer;
          final room = offer == null
              ? await FactRoom.create(api, post: change == _Change.postResponse)
              : FactRoom(api, offer.id, offer.author);
          final helper = offer?.helper ?? await room.invite();
          final byHelper =
              change == _Change.postResponse || change == _Change.pollVote;
          final owner = switch (change) {
            _Change.dueStepDone || _Change.planAcknowledged => helper,
            _Change.turnStepDone => plan!.member,
            _ => room.author,
          };
          final observer = switch (change) {
            _Change.dueStepDone || _Change.planAcknowledged => plan!.member,
            _ => byHelper ? room.author : helper,
          };
          final actor = byHelper ? helper : owner;
          final step = change == _Change.turnStepDone ? plan!.b : plan?.a;
          if (mcp) {
            request = room.id;
            viewerId = owner;
          }
          if (change.settles case final settles?) {
            final viewer = await reader(api, owner);
            expect(
              kindsFor(
                (await viewer.read(attentionTool))['outstanding'],
                room.id,
              ),
              unorderedEquals([settles, ...change.leaves]),
            );
          }
          final roles = {
            room.author: 'author',
            helper: 'helper',
            if (plan != null) plan.member: 'member',
          };
          final app = getIt<BeaconRoomCase>();
          const body = 'Can we meet at noon?';
          String? pollId;
          String? variant;
          if (change == _Change.pollVote) {
            final message = await app.createPoll(
              beaconId: room.id,
              userId: room.author,
              question: 'When?',
              variants: ['Noon', 'Later'],
            );
            final poll =
                jsonDecode(message['pollDataJson']! as String) as JsonObject;
            pollId = poll['id']! as String;
            variant = jsonRows(poll['variants']).first['id']! as String;
          }
          await recorder.drain(sendBarrier: barrier);
          if (mcp) {
            if (change == _Change.acceptance) {
              expectApplied(
                await offer!.data.call(acceptTool, 'admit', offer.args),
              );
            } else if (change == _Change.planAcknowledged) {
              final assignee = await plan!.editor(actor);
              await assignee.applyPlan(ackTool, room.id, 'acknowledge', {
                'upto_seq': 1,
              });
            } else if (change.settles != null) {
              final assignee = await plan!.editor(actor);
              await assignee.applyPlan(doneTool, room.id, 'finish', {
                'step_id': step!.id,
                'done': true,
              });
            } else if (plan != null) {
              final author = await plan.editor(actor);
              expect(
                await author.applyPlan(
                  saveTool,
                  room.id,
                  'save',
                  draft(0, [
                    plan.a.toJson(),
                    plan.b.toJson(),
                  ], comment: revisionComment),
                ),
                outcome(1),
              );
            } else {
              final user = await writer(
                api,
                actor,
                scopes: [
                  'tentura.read',
                  'requests.write',
                  'discussions.read',
                  'discussions.write',
                ],
              );
              final (tool, fields) = switch (change) {
                _Change.status => (statusTool, {'status': 'enough_help'}),
                _Change.factPin => (pinFact, pinFields(body, visibility: 0)),
                _Change.postResponse => (
                  'tentura_discussion_post',
                  {'scope': 'discussion', 'body': body},
                ),
                _Change.baton => (
                  'tentura_discussion_act',
                  {
                    'action': 'baton_create',
                    'body': body,
                    'candidates': [
                      {'user_id': helper, 'tier': 1},
                    ],
                  },
                ),
                _Change.pollVote => (
                  'tentura_discussion_act',
                  {
                    'action': 'poll_vote',
                    'polling_id': pollId,
                    'variant_ids': [variant],
                  },
                ),
                _ => throw StateError(change.name),
              };
              expectApplied(
                await user.call(tool, {
                  'request_id': room.id,
                  'operation_id': 'refresh',
                  ...fields,
                }),
              );
            }
          } else {
            switch (change) {
              case _Change.acceptance:
                await accept(offer!);
              case _Change.status:
                await offer!.setStatus(BeaconStatus.enoughHelp);
              case _Change.planSave:
                await plan!.save(1);
              case _Change.dueStepDone || _Change.turnStepDone:
                await getIt<BeaconPlanCase>().setDone(
                  actorId: actor,
                  stepId: step!.id,
                  done: true,
                );
              case _Change.planAcknowledged:
                await getIt<BeaconPlanCase>().ack(
                  actorId: actor,
                  beaconId: room.id,
                  uptoSeq: 1,
                );
              case _Change.factPin:
                await room.pin(body);
              case _Change.baton:
                await getIt<RoomBatonCase>().create(
                  actorId: actor,
                  beaconId: room.id,
                  text: body,
                  candidates: [(userId: helper, tier: 1)],
                );
              case _Change.pollVote:
                expect(
                  await getIt<PollingCase>().vote(
                    authorId: actor,
                    pollingId: pollId!,
                    variantIds: [variant!],
                  ),
                  isTrue,
                );
              case _Change.postResponse:
                await app.createMessage(
                  beaconId: room.id,
                  userId: actor,
                  body: body,
                );
            }
          }
          await recorder.flush(sendBarrier: barrier);
          final hints = <String>[];
          var refreshed = false;
          var settled = false;
          for (final message in recorder.messages) {
            final recipients =
                (message['user_ids'] as List?)?.cast<String>() ?? [];
            // Hints that reach nobody in this room belong to another change.
            if (!recipients.any(roles.containsKey)) continue;
            refreshed |= recipients.contains(observer);
            settled |=
                message['entity'] == 'notification' &&
                message['event'] == 'update' &&
                recipients.contains(owner);
            hints.add(
              jsonEncode([
                message['entity'],
                message['event'],
                [
                  for (final id in recipients)
                    roles[id] ?? fail('$id is not in this room: $message'),
                ]..sort(),
              ]),
            );
          }
          expect(
            refreshed,
            isTrue,
            reason: 'Observer must receive a hint: $hints',
          );
          if (change.settles != null) {
            expect(
              settled,
              isTrue,
              reason: 'Missing owner notification update: $hints',
            );
          }
          return hints..sort();
        }

        final appHints = await capture(mcp: false);
        expect(await capture(mcp: true), appHints);
        final viewer = await reader(api, viewerId);
        if (change.settles != null) {
          final remaining = unorderedEquals(change.leaves);
          final attention = await viewer.read(attentionTool);
          expect(kindsFor(attention['outstanding'], request), remaining);
          final state = await viewer.section(request, 'obligations');
          expect(items(state).map((r) => r['kind']), remaining);
          final row = items(
            await viewer.read(workTool),
          ).singleWhere((r) => r['id'] == request);
          expect(jsonRows(row['obligations']).map((r) => r['kind']), remaining);
        } else {
          final work = await viewer.read(workTool);
          expect(
            ids(work),
            change == _Change.postResponse
                ? isNot(contains(request))
                : contains(request),
          );
        }
      },
    );
  }
});
