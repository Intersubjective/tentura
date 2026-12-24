@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

// A message reference in a conversation action must name a message the
// caller can see in the same Request and scope. Every other target gets one
// refusal, so the answer never tells whether a hidden message exists, and
// nothing is written anywhere.

final _targets = <String, Future<String> Function(DiscussionPgFixture room)>{
  'a message in another Request the caller is admitted to': (room) async =>
      (await room.otherRequest(callerAdmitted: true)).message,
  'a message in another Request hidden from the caller': (room) async =>
      (await room.otherRequest(callerAdmitted: false)).message,
  'a Questions message of the same Request': (room) async =>
      room.organizerQuestion(
        await room.openQuestions(),
        'Which entrance should I use?',
      ),
  'a message of the same Request hidden from the caller': (room) =>
      room.questionHiddenFromCaller(),
  'a message id that does not exist': (_) async => generateId('M'),
};

final _actions =
    <
      String,
      Future<http.Response> Function(
        DiscussionPgFixture room,
        String operation,
        String target,
      )
    >{
      'reply': (room, operation, target) =>
          room.write(operation, 'I have them.', replyTo: target),
      'reaction': (room, operation, target) => room.react(operation, target),
      'semantic done': (room, operation, target) =>
          room.semanticDone(operation, target),
    };

Future<void> main() => DiscussionPgFixture.register('discussion_cross_scope', (
  fixture,
) {
  for (final MapEntry(key: label, value: action) in _actions.entries) {
    test(
      'a $label on a visible Discussion message of the same Request is applied',
      () async {
        final room = fixture();
        final visible = await room.humanMessage('Keys?', other: true);
        final before = await room.writeCounts();
        expectApplied(await action(room, 'visible', visible));
        expect(await room.writeCounts(), isNot(before));
      },
    );

    test(
      'a $label gives one refusal for every foreign or hidden target and writes nothing',
      () async {
        final room = fixture();
        final refusals = <String, String>{};
        for (final MapEntry(key: name, value: make) in _targets.entries) {
          final target = await make(room);
          final before = await room.writeCounts();
          final response = await action(
            room,
            'foreign-${refusals.length}',
            target,
          );
          refusals[name] = refusalOf(response, target: target);
          expect(await room.writeCounts(), before, reason: name);
        }
        expect(
          refusals.values.toSet(),
          hasLength(1),
          reason: 'refusals differ: $refusals',
        );
        // The refusal is the same one a valid but nonexistent target gets
        // once the action is supported, not a schema rejection of the action.
        final visible = await room.humanMessage('Keys?', other: true);
        expectApplied(await action(room, 'visible', visible));
      },
    );
  }
});
