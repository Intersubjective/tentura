@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_parity_fixture.dart' show legacySchemaSnapshot;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_baton_fixture.dart' show BatonRoom, BatonViewer;
import 'mcp_discussion_pg_fixture.dart';

// Agents built against the frozen 2025-11-25 schemas send only the fields
// those schemas list. Such calls, through the production /mcp dispatcher at
// that revision, must still apply and return the frozen result shape.

Map<String, Object?> _frozen(String tool) =>
    ((jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
                as Map<String, Object?>)['tools']!
            as Map<String, Object?>)[tool]!
        as Map<String, Object?>;

/// Asserts [arguments] use only fields the frozen schema of [tool] knew.
Map<String, Object?> _legacy(String tool, Map<String, Object?> arguments) {
  final input = _frozen(tool)['inputSchema']! as Map<String, Object?>;
  expect(
    (input['properties']! as Map).keys,
    containsAll(arguments.keys),
    reason: '$tool test payload must be legacy-shaped',
  );
  return arguments;
}

/// The applied result, checked against the frozen output schema of [tool].
JsonObject _expectFrozenResult(String tool, http.Response response) {
  final result = expectApplied(response);
  final output = requireJsonMap(result['structuredContent']);
  final schema = _frozen(tool)['outputSchema']! as Map<String, Object?>;
  final properties = schema['properties']! as Map<String, Object?>;
  expect(
    output.keys,
    containsAll((schema['required'] as List?) ?? const []),
    reason: '$tool result lost a required field: ${response.body}',
  );
  for (final MapEntry(key: name, value: spec) in properties.entries) {
    if (!output.containsKey(name)) continue;
    final type = (spec! as Map)['type'];
    expect(
      output[name],
      switch (type) {
        'string' => isA<String>(),
        'integer' => isA<int>(),
        _ => anything,
      },
      reason: '$tool $name changed type: ${response.body}',
    );
  }
  return output;
}

Future<void> main() async {
  await registerLegacyBatons();
  await _posts();
}

Future<void> _posts() => DiscussionPgFixture.register('discussion_legacy', (
  fixture,
) {
  const post = 'tentura_discussion_post';
  const delete = 'tentura_discussion_delete';
  const act = 'tentura_discussion_act';

  test(
    'a legacy post creates a message and a legacy edit changes it',
    () async {
      final room = fixture();
      final created = _expectFrozenResult(
        post,
        await room.data.call(
          post,
          'legacy-post',
          _legacy(post, {
            'request_id': room.request,
            'scope': 'discussion',
            'body': 'I can bring the van.',
          }),
        ),
      );
      final id = created['message_id']! as String;
      expect(await room.readIds(), [id]);

      final edited = _expectFrozenResult(
        post,
        await room.data.call(
          post,
          'legacy-edit',
          _legacy(post, {
            'request_id': room.request,
            'scope': 'discussion',
            'body': 'I can bring the truck.',
            'message_id': id,
          }),
        ),
      );
      expect(edited['message_id'], id);
      final row = (await room.messages()).single;
      expect(row['body'], 'I can bring the truck.');
    },
  );

  test(
    'a legacy delete removes the caller’s message after confirmation',
    () async {
      final room = fixture();
      final id = await room.humanMessage('I can cook.');
      final args = _legacy(delete, {
        'request_id': room.request,
        'message_id': id,
      });
      final pending = expectConfirmationRequired(
        await room.data.call(delete, 'legacy-delete', args),
      );
      final output = _expectFrozenResult(
        delete,
        await room.data.call(delete, pending, args, confirm: true),
      );
      expect(output['message_id'], id);
      expect(await room.readIds(), isEmpty);
    },
  );

  test('legacy react and mark_read actions still apply', () async {
    final room = fixture();
    final message = await room.humanMessage('Keys?', other: true);
    _expectFrozenResult(
      act,
      await room.data.call(
        act,
        'legacy-react',
        _legacy(act, {
          'request_id': room.request,
          'action': 'react',
          'message_id': message,
          'emoji': '👍',
        }),
      ),
    );
    final reactions = await room.mcp.oauth.query(
      'SELECT count(*)::int FROM public.beacon_room_message_reaction '
      'WHERE message_id = @message',
      {'message': message},
    );
    expect(reactions.single.single, 1);

    final read = _expectFrozenResult(
      act,
      await room.data.call(
        act,
        'legacy-mark-read',
        _legacy(act, {'request_id': room.request, 'action': 'mark_read'}),
      ),
    );
    expect(read['seen_at'], isA<String>());
    expect(
      await room.mainRoomLastSeen(room.caller),
      DateTime.parse(read['seen_at']! as String),
    );
  });
});

Future<void>
registerLegacyBatons() => BatonRoom.register('baton_compatibility', (fixture) {
  test(
    'legacy proposal, partner answer and named selection still return one performed action',
    () async {
      final room = fixture();
      final partner = await room.member('Pat Lee');
      final baton = await room.create();
      for (final (viewer, action, fields) in [
        (
          room.a,
          'baton_respond',
          <String, Object?>{
            'can_help': true,
            'partner_user_id': partner.caller,
          },
        ),
        (
          partner,
          'baton_partner_respond',
          <String, Object?>{'inviter_user_id': room.a.caller, 'accept': true},
        ),
        (
          room.author,
          'baton_select',
          <String, Object?>{'user_id': room.a.caller},
        ),
      ]) {
        const tool = 'tentura_discussion_act';
        final args = _legacy(tool, {
          'request_id': room.request,
          'action': action,
          'baton_id': baton.id,
          ...fields,
        });
        final result = _expectFrozenResult(
          tool,
          await viewer.data.call(tool, 'legacy-$action', args),
        );
        expect(result['performed_count'], 1);
      }
      final state = await room.author.view(baton);
      expect(state['status'], 'taken');
      expect(state['taker'], containsPair('id', room.a.caller));
      expect(state['coTaker'], containsPair('id', partner.caller));
    },
  );
});
