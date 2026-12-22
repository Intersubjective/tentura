@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/pg_notification_recorder.dart';
import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart'
    show expectConfirmationRequired;
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import 'mcp_delegated_coordination_fixture.dart';
import 'mcp_request_pg_fixture.dart';

typedef _Action = DelegatedAction;

// Prepare a legal transition using app mutations, not the MCP tool under test.
Future<JsonObject> _prepare(DelegatedRequest r, _Action action) async {
  if (action == _Action.create) return r.invitation;
  if (action.byInvitee || action == _Action.withdraw) {
    final id = await r.invite();
    if (action == _Action.revert) {
      await r.appInviteAction(_Action.decline, invite: id);
    }
    return {'invite_id': id};
  }
  if (action == _Action.promote) {
    await r.volunteer(r.member.id, admit: true);
  } else {
    await r.forward(r.member.id);
    if (action == _Action.unban) await r.appManage(_Action.ban, r.member.id);
  }
  return r.target(r.member.id);
}

Future<void> main() => registerGrantTests('delegated_authority', (fixture) {
  late DelegatedRequest r;
  setUp(() async {
    r = await DelegatedRequest.seed(fixture());
  });

  for (final action in _Action.values.where((a) => a.scope != readScope)) {
    group(action.tool, () {
      late KnowledgeViewer caller;
      late JsonObject args;
      setUp(() async {
        caller = action.byInvitee ? r.member : r.author;
        args = await _prepare(r, action);
      });

      Future<String> preview() async {
        await caller.policy(confirm: AgentConfirmMode.allOutward);
        final before = await r.effects();
        final key = expectConfirmationRequired(
          await caller.attempt(action, args),
        );
        expect(await r.effects(), before);
        expect(await caller.usage(), 0);
        return key;
      }

      for (final revoke in [true, false]) {
        test(
          'confirmation cannot outlive ${revoke ? 'grant revocation' : 'loss of ${action.scope}'}',
          () async {
            final key = await preview();
            if (revoke) {
              await fixture().expectMutationSuccess(
                caller.jwt,
                revokeGrant(caller.grant),
                'agentGrantRevoke',
              );
            } else {
              await caller.policy(
                confirm: AgentConfirmMode.allOutward,
                scopes: [...authorizeScopes]..remove(action.scope),
              );
            }
            final before = await r.effects();
            final denied = await caller.attempt(
              action,
              args,
              operation: key,
              confirm: true,
            );
            expect(
              denied.statusCode,
              inInclusiveRange(400, 499),
              reason: denied.body,
            );
            expect(await r.effects(), before);
            expect(await caller.usage(), 0);
            final challenge = denied.headers['www-authenticate'];
            if (!revoke &&
                challenge != null &&
                challenge.contains('insufficient_scope')) {
              expect(challenge, contains(action.scope));
            }
          },
        );
      }

      if (action == _Action.accept) {
        for (final block in [true, false]) {
          test(
            'a preview cannot admit after ${block ? 'blocking' : 'withdrawal'}',
            () async {
              final key = await preview();
              if (block) {
                await r.block(r.author.id, r.member.id);
              } else {
                await r.appInviteAction(
                  _Action.withdraw,
                  invite: args['invite_id']! as String,
                );
              }
              final before = await r.effects();
              final denied = await caller.attempt(
                action,
                args,
                operation: key,
                confirm: true,
              );
              if (block) {
                expect(
                  refusal(expectDocumentedCode(denied))['code'],
                  isIn([
                    'invite_unavailable',
                    'request_unavailable',
                    'person_unavailable',
                  ]),
                );
              } else {
                expectMcpRefusal(denied, 'invite_not_pending');
              }
              expect(await r.effects(), before);
            },
          );
        }
      }

      if (action.scope == 'admission.write') {
        for (final afterPreview in [false, true]) {
          test(
            'admission off refuses ${afterPreview ? 'a pending confirmation' : 'before preview'}',
            () async {
              final key = afterPreview ? await preview() : null;
              await caller.policy(
                admission: AgentAdmissionMode.off,
                confirm: AgentConfirmMode.allOutward,
              );
              final before = await r.effects();
              expectMcpRefusal(
                await caller.attempt(
                  action,
                  args,
                  operation: key,
                  confirm: afterPreview,
                ),
                'admission_not_allowed',
              );
              expect(await r.effects(), before);
            },
          );
        }

        test(
          'requests.write without admission.write cannot preview or apply',
          () async {
            await caller.policy(
              scopes: [...authorizeScopes]..remove('admission.write'),
            );
            final before = await r.effects();
            final denied = await caller.attempt(action, args);
            expect(denied.statusCode, 403, reason: denied.body);
            expect(
              denied.headers['www-authenticate'],
              contains('admission.write'),
            );
            expect(await r.effects(), before);
          },
        );

        for (final mutual in [false, true]) {
          test(
            'known only accepts a ${mutual ? 'mutual connection' : 'manual link'} but not membership alone',
            () async {
              await caller.policy(
                admission: AgentAdmissionMode.knownOnly,
                confirm: AgentConfirmMode.allOutward,
              );
              if (mutual) await r.people.voteFor(caller.id, r.member.id);
              final before = await r.effects();
              expectMcpRefusal(
                await caller.attempt(action, args),
                'admission_not_allowed',
              );
              expect(await r.effects(), before);
              if (mutual) {
                // The caller's one-way vote alone did not authorize admission.
                await r.people.voteFor(r.member.id, caller.id);
              } else {
                final phantom = await r.people.createPhantom(
                  caller.id,
                  'Mover',
                );
                expect(
                  await getIt<PhantomMergeCase>().merge(
                    ownerId: caller.id,
                    phantomId: phantom,
                    userId: r.member.id,
                    origin: PhantomMergeOrigin.manualLink.code,
                  ),
                  isA<PhantomMerged>(),
                );
              }
              final key = expectConfirmationRequired(
                await caller.attempt(action, args),
              );
              expectApplied(
                await caller.attempt(
                  action,
                  args,
                  operation: key,
                  confirm: true,
                ),
              );
              if (action == _Action.create) {
                expect(await r.pending(), [containsPair('beaconId', r.id)]);
              } else {
                expect(await r.rows('beacon_steward'), [
                  containsPair('user_id', r.member.id),
                ]);
              }
            },
          );
        }
      }

      test(
        'one outward unit and one completed operation survive retry and substitution',
        () async {
          final key = generateId('op');
          final before = await r.effects();
          final start = await caller.attempt(action, args, operation: key);
          if (action.destructive) {
            expect(expectConfirmationRequired(start), key);
            expect(await r.effects(), before);
            expect(await caller.usage(), 0);
          }
          final first = expectApplied(
            action.destructive
                ? await caller.attempt(
                    action,
                    args,
                    operation: key,
                    confirm: true,
                  )
                : start,
          );
          final after = await r.effects();
          expect(after, isNot(before));
          expect(await caller.usage(), 1);
          final replay = await caller.attempt(
            action,
            args,
            operation: key,
            confirm: action.destructive,
          );
          expect(expectApplied(replay), first);
          final changed = {
            ...args,
            if (args.containsKey('invite_id'))
              'invite_id': generateId('BI')
            else
              'user_id': generateId('U'),
          };
          final refused = await caller.attempt(
            action,
            changed,
            operation: key,
            confirm: action.destructive,
          );
          expectMcpRefusal(refused, 'operation_id_reused');
          expect(await r.effects(), after);
          expect(await caller.usage(), 1);
          final log = await fixture().oauth.query(
            '''
SELECT grant_id::text, state FROM public.agent_operation
WHERE tool = @tool AND operation_id = @key''',
            {'tool': action.tool, 'key': key},
          );
          expect(log.single.toList(), [caller.grant, 'done']);
        },
      );

      test(
        'an exhausted daily budget prevents even a confirmed write',
        () async {
          final key = await preview();
          await fixture().oauth.query(
            '''
INSERT INTO public.agent_budget_usage(grant_id, utc_day, units)
VALUES (@grant::uuid, (now() AT TIME ZONE 'UTC')::date, 200)''',
            {'grant': caller.grant},
          );
          final before = await r.effects();
          expectMcpRefusal(
            await caller.attempt(action, args, operation: key, confirm: true),
            'rate_limited',
          );
          expect(await r.effects(), before);
          expect(await caller.usage(), 200);
        },
      );

      test(
        'entity_changes matches the equivalent app mutation and audience',
        () async {
          // Acceptance creates a relationship between the two people. Sharing
          // actors would compare an INSERT with a subsequent UPDATE and mix
          // the audiences of both Posts.
          final twin = await DelegatedRequest.seed(fixture());
          final appArgs = await _prepare(twin, action);
          final target = fixture().oauth.target;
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
          Future<void> barrier(String key) => fixture().oauth.query(
            "SELECT pg_notify('entity_changes',@payload)",
            {
              'payload': jsonEncode({'entity': 'barrier', 'id': key}),
            },
          );
          Future<List<String>> hints(
            DelegatedRequest request,
            Future<void> Function() write,
          ) async {
            await recorder.drain(sendBarrier: barrier);
            await write();
            await recorder.flush(sendBarrier: barrier);
            return [
              for (final hint in recorder.messages)
                jsonEncode({
                  'entity': hint['entity'],
                  'event': hint['event'],
                  'request': hint['id'] == request.id,
                  'post': hint['id'] == request.post,
                  'audience': [
                    for (final user
                        in (hint['user_ids']! as List<Object?>).cast<String>())
                      switch (user) {
                        _ when user == request.host => '<post author>',
                        _ when user == request.author.id => '<author>',
                        _ when user == request.member.id => '<member>',
                        _ => user,
                      },
                  ]..sort(),
                }),
            ];
          }

          final app = await hints(twin, () async {
            if (action.operation.startsWith('AuthorInvite')) {
              await twin.appInviteAction(
                action,
                invite: appArgs['invite_id'] as String?,
              );
            } else {
              await twin.appManage(action, twin.member.id);
            }
          });
          final before = await r.effects();
          final mcp = await hints(r, () async {
            await caller.apply(action, args);
          });
          expect(await r.effects(), isNot(before));
          expect(mcp, unorderedEquals(app));
        },
      );
    });
  }

  test(
    'live preapproval grants neither admission nor author powers and cannot override removal',
    () async {
      // As in ForwardShare.recipient, direct routing needs mutual visibility.
      await r.people.voteFor(r.author.id, r.member.id);
      await r.people.voteFor(r.member.id, r.author.id);
      await r.appManage(_Action.ban, r.member.id);
      final share = expectApplied(
        await r.author.call('tentura_request_share', {
          ...r.request,
          'recipients': [r.member.id],
          'preapprove': true,
          'operation_id': 'send',
        }),
      );
      expect(
        share['structuredContent'],
        containsPair('delivered', [r.member.id]),
      );
      final edge = (await r.rows('beacon_forward_edge')).single;
      expect(edge['preapproved_at'], isNotNull);
      expect(edge['cancelled_at'], isNull);
      expect(edge['preapproval_consumed_at'], isNull);
      expect(edge['preapproval_revoked_at'], isNull);
      expect(await r.rows('beacon_steward'), isEmpty);
      expect(await r.rows('beacon_help_offer'), isEmpty);
      expect(
        (await r.rows('beacon_participant')).where(
          (row) =>
              row['user_id'] == r.member.id &&
              row['room_access'] == RoomAccessBits.admitted,
        ),
        isEmpty,
      );
      await expectStanding(r, 0, 'removed');
      await r.expectNotAuthor(r.member, _Action.create, r.host);
      await r.expectNotAuthor(r.member, _Action.promote, r.member.id);
      await r.expectNotAuthor(r.member, _Action.unban, r.member.id);
    },
  );
});
