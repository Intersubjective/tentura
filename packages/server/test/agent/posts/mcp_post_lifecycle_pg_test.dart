@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_parity_fixture.dart' show legacySchemaSnapshot;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart' show listMcpTools, listedMcpTools;
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';
import 'mcp_post_tools_fixture.dart';

// An addressee leaves and returns to a Post over MCP exactly as the app's
// PostLeave and PostReturn do; tentura_post_get reports each caller's
// participation; expired Posts refuse lifetime changes; retries, the
// operation log and the write scope hold for every lifecycle write.
Future<void> main() => registerPostTests('post_lifecycle', (fixture) {
  late RequestPgFixture data;
  late String addressee;
  late String id;
  late ConfirmationGrant addresseeGrant;

  setUp(() async {
    data = fixture();
    addressee = await peer(data, 'Addressee');
    id = await publishedPost(data, [addressee]);
    addresseeGrant = await writeGrant(data, addressee);
  });

  Future<Participation> participation(String viewer) async => participationOf(
    readToolOutput(await postGet(data, viewer, id, tool: participationTool)),
  );

  test(
    'tools/list advertises the lifecycle actions alongside unchanged legacy Post schemas',
    () async {
      final live = {
        for (final token in [
          data.grant.token,
          await postReadToken(data, data.owner),
        ])
          for (final tool in listedMcpTools(
            await listMcpTools(data.mcp.probe, token),
          ))
            tool['name']: tool,
      };
      final snapshot =
          jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
              as JsonObject;
      final frozen = snapshot['tools']! as JsonObject;
      // Snapshot refreshes may add tools. Only the pre-existing contracts
      // must stay frozen; discover the new ones from the live registry.
      for (final name in [
        getTool,
        listTool,
        recipientsTool,
        draftTool,
        publishTool,
        'tentura_post_attachment_add',
        'tentura_post_attachment_remove',
      ]) {
        expect(live.keys, contains(name));
        for (final key in ['inputSchema', 'outputSchema']) {
          expect(
            live[name]![key],
            (frozen[name]! as JsonObject)[key],
            reason: '$name $key',
          );
        }
      }
      for (final name in {stateTool, participationTool}) {
        expect(live.keys, contains(name));
      }
      for (final name in [
        firstResponsesTool,
        leaveTool,
        returnTool,
        muteTool,
        unmuteTool,
        shortenTool,
        closeTool,
      ]) {
        expect(live.keys, contains(name));
        final input = live[name]!['inputSchema']! as JsonObject;
        expect(
          input['required'],
          unorderedEquals([
            'post_id',
            if (name != firstResponsesTool) 'operation_id',
            if (name == shortenTool) 'expires_at',
          ]),
          reason: name,
        );
        if (name != firstResponsesTool) {
          expect(input['additionalProperties'], isFalse, reason: name);
        }
        if (name == muteTool) {
          expect(input['properties'], contains('muted_until'));
        }
      }
    },
  );

  group('participation', () {
    test(
      'the author and an addressee read their own role on the Post',
      () async {
        // Legacy clients still send only post_id. The excerpt and author
        // must agree with the app even if participation has a separate tool.
        for (final viewer in [data.owner, addressee]) {
          final legacy = readToolOutput(
            await postGet(data, viewer, id, tool: getTool),
          );
          expect(legacy['post_id'], id);
          expect(legacy['authorId'], data.owner);
          expect(readTextOf(legacy['rootExcerpt']), postBody);
        }
        expect(await participation(data.owner), Participation.author);
        expect(await participation(addressee), Participation.addressee);
        expect((await postRow(data, id))['user_id'], data.owner);
        expect(await membership(data, id, addressee), isNotNull);
      },
    );

    test(
      'an addressee reads as left after leaving and as an addressee after returning',
      () async {
        final control = await publishedPost(data, [addressee]);
        await appLeave(data, addressee, control);
        expectApplied(await lifecycle(data, leaveTool, id, as: addresseeGrant));
        expect(
          await membership(data, id, addressee),
          await membership(data, control, addressee),
        );
        expect(await participation(addressee), Participation.left);

        expectApplied(
          await lifecycle(data, returnTool, id, as: addresseeGrant),
        );
        await appReturn(data, addressee, control);
        expect(
          await membership(data, id, addressee),
          await membership(data, control, addressee),
        );
        expect(await participation(addressee), Participation.addressee);
      },
    );
  });

  group('leave', () {
    test(
      'leaving over MCP stores what the app’s PostLeave stores and closes the Chat to the user',
      () async {
        final open = await expectChatMatchesApp(data, addressee, id);
        expect(open, isTrue, reason: 'An addressee reads the Chat first');

        expectApplied(await lifecycle(data, leaveTool, id, as: addresseeGrant));
        final viaMcp = await membership(data, id, addressee);
        expect(
          await expectChatMatchesApp(data, addressee, id),
          isFalse,
          reason: 'A user who left is refused like for an unknown Chat',
        );

        await appReturn(data, addressee, id);
        await appLeave(data, addressee, id);
        expect(await membership(data, id, addressee), viaMcp);
      },
    );

    test(
      'a user who was never addressed cannot leave and nothing is written',
      () async {
        final stranger = await peer(data, 'Stranger');
        final grant = await writeGrant(data, stranger);
        final before = await participants(data, id);
        final refused = refusal(
          await lifecycle(data, leaveTool, id, as: grant),
        );
        expect(refused, await unknownRefusal(data, leaveTool, as: grant));
        expect(await participants(data, id), before);
        expect(await membership(data, id, stranger), isNull);
      },
    );
  });

  group('return', () {
    test(
      'returning over MCP stores what the app’s PostReturn stores and reopens the same Chat',
      () async {
        await appLeave(data, addressee, id);
        expectApplied(
          await lifecycle(data, returnTool, id, as: addresseeGrant),
        );
        final viaMcp = await membership(data, id, addressee);
        final reopened = await expectChatMatchesApp(data, addressee, id);
        expect(reopened, isTrue, reason: 'The returned addressee reads again');

        await appLeave(data, addressee, id);
        await appReturn(data, addressee, id);
        expect(await membership(data, id, addressee), viaMcp);
      },
    );

    test(
      'a user who was never addressed cannot return and nothing is written',
      () async {
        final stranger = await peer(data, 'Stranger');
        final grant = await writeGrant(data, stranger);
        final before = await participants(data, id);
        final refused = refusal(
          await lifecycle(data, returnTool, id, as: grant),
        );
        expect(refused, await unknownRefusal(data, returnTool, as: grant));
        expect(await participants(data, id), before);
        expect(await expectChatMatchesApp(data, stranger, id), isFalse);
      },
    );
  });

  group('expiry', () {
    test(
      'the Post read follows the stored end and status through shorten and close',
      () async {
        // A viewer the app still shows the Post to reads the stored values.
        Future<void> expectReadMatchesRow() async {
          final row = await postRow(data, id);
          for (final viewer in [data.owner, addressee]) {
            expect(
              await summary(data, viewer, id),
              containsPair('id', id),
              reason: 'The current participant $viewer sees the Post',
            );
            final post = readToolOutput(await postGet(data, viewer, id));
            expect(
              postExpiry(post),
              row['expires_at'],
              reason: viewer,
            );
            expectPostStatus(post, row, viewer);
          }
        }

        await expectReadMatchesRow();
        final end = DateTime.now().toUtc().add(const Duration(hours: 5));
        expectApplied(
          await lifecycle(
            data,
            shortenTool,
            id,
            extra: {'expires_at': end.toIso8601String()},
          ),
        );
        await expectReadMatchesRow();
        expectApplied(await lifecycle(data, closeTool, id));
        expect(
          (await postRow(data, id))['status'],
          BeaconStatus.closed.smallintValue,
        );
        await expectReadMatchesRow();
      },
    );

    test(
      'once the Post has expired the author cannot shorten or close it',
      () async {
        await expire(data, id);
        final before = await postRow(data, id);
        final expired = readToolOutput(await postGet(data, data.owner, id));
        expect(
          postExpiry(expired),
          before['expires_at'],
        );
        expectPostStatus(expired, before, data.owner);
        final shorten = denied(
          await lifecycle(
            data,
            shortenTool,
            id,
            extra: {
              'expires_at': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            },
          ),
        );
        expect(shorten['code'], notOpenCode);
        expect(await postRow(data, id), before);
        expect(
          denied(await lifecycle(data, closeTool, id))['code'],
          notOpenCode,
        );
        expect(await postRow(data, id), before);
        expect(
          (await postRow(data, id))['status'],
          BeaconStatus.open.smallintValue,
        );
      },
    );
  });

  group('retries, operation log and scope', () {
    for (final action in [
      PostAction.leave,
      PostAction.returnTo,
      PostAction.mute,
      PostAction.unmute,
      PostAction.shorten,
      PostAction.close,
    ]) {
      late final tool = action.tool;
      Future<void> prepare() async {
        if (tool == returnTool) await appLeave(data, addressee, id);
        if (tool == unmuteTool) await appMuteSet(data, addressee, id);
      }

      test(
        '${action.name} replays the original result with one attributed effect under the writing grant',
        () async {
          await prepare();
          final authorOnly = tool == shortenTool || tool == closeTool;
          final caller = authorOnly ? data.owner : addressee;
          final grant = authorOnly ? data.grant : addresseeGrant;
          final consent = (await data.mcp.oauth.lookupAccess(
            grant.token,
          ))!.grant.consent;
          final operation = 'once-${generateId('O')}';
          final end = DateTime.now().toUtc().add(const Duration(hours: 2));
          Future<JsonObject> send() async => expectApplied(
            await lifecycle(
              data,
              tool,
              id,
              as: grant,
              operation: operation,
              extra: {
                if (tool == shortenTool) 'expires_at': end.toIso8601String(),
                if (tool == muteTool) 'muted_until': end.toIso8601String(),
              },
            ),
          );

          // The operation references its agent, scope and confirmation policy
          // through grant_id. Check the actual operation and its effect, not
          // merely the permissions of a grant created during setup.
          Future<List<JsonObject>> audit() async => [
            for (final row in await data.mcp.oauth.query(
              '''
SELECT o.id::text, o.grant_id::text, o.state, o.confirmation_path,
       g.user_id, g.client_id, g.scopes, g.policy->>'confirm_mode' AS mode,
       e.entity_kind, e.entity_id, e.outcome
FROM public.agent_operation o
JOIN public.agent_grant g ON g.id = o.grant_id
LEFT JOIN public.agent_operation_effect e USING (grant_id, tool, operation_id)
WHERE o.operation_id = @operation AND o.tool = @tool
''',
              {'operation': operation, 'tool': tool},
            ))
              row.toColumnMap(),
          ];
          Future<JsonObject> state() async => {
            'post': await postRow(data, id),
            'participants': await participants(data, id),
            'effects': await effects(data, id),
            'mute': [
              for (final row in await data.mcp.oauth.query(
                '''
SELECT account_id, muted_until, xmin::text FROM public.notification_beacon_mute
WHERE beacon_id = @id ORDER BY account_id
''',
                {'id': id},
              ))
                row.toList(),
            ],
          };

          expect(await audit(), isEmpty);
          final before = await state();
          final first = await send();
          final after = await state();
          expect(
            after,
            isNot(equals(before)),
            reason: 'The original write takes effect',
          );
          if (tool == closeTool) {
            expect(
              (await postRow(data, id))['status'],
              BeaconStatus.closed.smallintValue,
            );
          }
          final logged = await audit();
          expect(await send(), first);
          expect(await state(), after, reason: 'No second write or delivery');
          expect(await audit(), logged);
          expect(logged, hasLength(1));
          final row = logged.single;
          expect(row['grant_id'], grant.id);
          expect(row['user_id'], caller);
          expect(row['client_id'], consent.clientId);
          expect(row['scopes'], contains('requests.write'));
          expect(row['mode'], AgentConfirmMode.negativeOnly.value);
          expect(
            row['confirmation_path'],
            isNull,
            reason: 'No confirmation submitted',
          );
          expect(row['state'], 'done');
          expect(row['entity_kind'], 'post');
          expect(row['entity_id'], id);
          // Each command updates a pre-existing Post, not a new Post.
          expect(row['outcome'], 'updated');
        },
      );

      test(
        'a read-only grant cannot run ${action.name} and nothing changes',
        () async {
          await prepare();
          final caller = tool == shortenTool || tool == closeTool
              ? data.owner
              : addressee;
          final before = (
            post: await postRow(data, id),
            members: await participants(data, id),
            mute: await muteRow(data, id, caller),
          );
          final token = await postReadToken(data, caller);
          final response = await readTool(data, token, tool, {
            'operation_id': 'read-only',
            'post_id': id,
            if (tool == shortenTool)
              'expires_at': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
          });
          expectMcpScopeDenial(response, 'requests.write');
          expect(await postRow(data, id), before.post);
          expect(await participants(data, id), before.members);
          expect(await muteRow(data, id, caller), before.mute);
        },
      );
    }
  });
});
