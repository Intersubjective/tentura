@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_draft_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_post_lifecycle_pg_fixture.dart';
import 'mcp_post_pg_fixture.dart';

// Only the author and current addressees see a Post's kind, status and end
// over MCP. A stranger gets exactly what an unknown ID gets, from every Post
// read and write and from the Post Chat, so nothing reveals that it exists.
Future<void> main() => registerPostTests('post_visibility', (fixture) {
  late RequestPgFixture data;
  late String addressee;
  late String stranger;
  late String id;

  setUp(() async {
    data = fixture();
    addressee = await peer(data, 'Addressee');
    stranger = await peer(data, 'Stranger');
    id = await publishedPost(data, [addressee]);
  });

  test(
    'the author and an addressee read the Post’s kind, status and end',
    () async {
      final row = await postRow(data, id);
      for (final viewer in [data.owner, addressee]) {
        final post = readToolOutput(await postGet(data, viewer, id));
        final kind = BeaconKind.fromValue(row['kind']! as int);
        expect(kind, BeaconKind.post);
        expect(
          postKind(post),
          anyOf(kind.value, equalsIgnoringCase(kind.name)),
          reason: viewer,
        );
        expectPostStatus(post, row, viewer);
        expect(
          postExpiry(post),
          row['expires_at'],
          reason: viewer,
        );
      }
    },
  );

  test(
    'a former addressee sees their left participation but no Post state',
    () async {
      await appLeave(data, addressee, id);
      final post = readToolOutput(
        await postGet(data, addressee, id, tool: participationTool),
      );
      expect(participationOf(post), Participation.left);
      expect(postKind(post), isNull);
      expect(postStatus(post), isNull);
      expect(post['expiresAt'] ?? post['expires_at'], isNull);
      if (stateTool != participationTool) {
        await expectMissing(
          data,
          await postReadToken(data, addressee),
          stateTool,
          id,
        );
      }
      expect(await expectChatMatchesApp(data, addressee, id), isFalse);
    },
  );

  test(
    'a stranger’s Post read and Post Chat read are byte-identical to an unknown ID’s',
    () async {
      final missing = generateId('B');
      final token = await postReadToken(data, stranger);
      for (final tool in {getTool, stateTool, participationTool}) {
        final known = await readTool(data, token, tool, {'post_id': id});
        final unknown = await readTool(data, token, tool, {'post_id': missing});
        refusalOf(known);
        expect(
          _body(known.body, id),
          _body(unknown.body, missing),
          reason: tool,
        );
      }

      final chat = await chatToken(data, stranger);
      final knownChat = await callPeopleReadTool(data.mcp, chat, chatTool, {
        'request_id': id,
        'scope': 'discussion',
      });
      final unknownChat = await callPeopleReadTool(data.mcp, chat, chatTool, {
        'request_id': missing,
        'scope': 'discussion',
      });
      refusalOf(knownChat);
      expect(_body(knownChat.body, id), _body(unknownChat.body, missing));
      expect(await appChat(stranger, id), isNull);

      // The same holds for the first-responses read and every write.
      final responses = await readTool(data, token, firstResponsesTool, {
        'post_id': id,
      });
      refusalOf(responses);
      expect(
        _body(responses.body, id),
        _body(
          (await readTool(data, token, firstResponsesTool, {
            'post_id': missing,
          })).body,
          missing,
        ),
      );
      final grant = await writeGrant(data, stranger);
      for (final tool in [
        leaveTool,
        returnTool,
        muteTool,
        unmuteTool,
        shortenTool,
        closeTool,
      ]) {
        final extra = tool == shortenTool
            ? {
                'expires_at': DateTime.now()
                    .toUtc()
                    .add(const Duration(hours: 1))
                    .toIso8601String(),
              }
            : const <String, Object?>{};
        final known = await lifecycle(
          data,
          tool,
          id,
          as: grant,
          operation: 'probe',
          extra: extra,
        );
        refusalOf(known);
        final unknown = await lifecycle(
          data,
          tool,
          missing,
          as: grant,
          operation: 'probe-unknown',
          extra: extra,
        );
        expect(
          _body(known.body, id).replaceAll('probe-unknown', 'probe'),
          _body(unknown.body, missing).replaceAll('probe-unknown', 'probe'),
          reason: tool,
        );
      }
    },
  );

  test(
    'a stranger cannot list the Post and is not named in an addressee’s summary',
    () async {
      await expectHidden(data, stranger, id);
      final post = readToolOutput(
        await postGet(data, addressee, id, tool: participationTool),
      );
      expect(participationOf(post), Participation.addressee);
      expect(jsonEncode(post), isNot(contains(stranger)));
    },
  );
});

/// The response body without its JSON-RPC request id and with the target ID
/// masked: a refusal may echo what the caller sent, but nothing else may
/// differ.
String _body(String body, String id) {
  final envelope = Map<String, Object?>.of(
    jsonDecode(body) as Map<String, Object?>,
  )..remove('id');
  return jsonEncode(envelope).replaceAll(id, '<id>');
}
