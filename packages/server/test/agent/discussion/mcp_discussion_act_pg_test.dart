@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../mcp/mcp_people_read_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_actions_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

const _thumbsUp = '👍';

Future<void> main() => DiscussionPgFixture.register(
  'discussion_reactions_and_votes',
  (fixture) {
    group('Admitted discussion members', () {
      setUp(() => fixture().admitCaller());

      test('a new reaction operation toggles off the same emoji', () async {
        final room = fixture();
        final message = await room.humanMessage(
          'I have the keys.',
          other: true,
        );
        final args = {'message_id': message, 'emoji': _thumbsUp};
        expect(await _reactions(room, message), isEmpty);

        expectApplied(await room.act('react', 'add-thumbs-up', args));
        _expectThumbsUp(await _reactions(room, message), room, message);
        final added = messageItem(await room.readItems(), message);
        expect(added['reactions'], {_thumbsUp: 1});
        expect(added['myReaction'], _thumbsUp);

        expectApplied(await room.act('react', 'remove-thumbs-up', args));
        expect(await _reactions(room, message), isEmpty);
        final removed = messageItem(await room.readItems(), message);
        expect(removed['reactions'], anyOf(isNull, isEmpty));
        expect(removed['myReaction'], isNull);
      });

      test(
        'retrying a reaction returns the stored result without toggling',
        () async {
          final room = fixture();
          final message = await room.humanMessage(
            'I have the keys.',
            other: true,
          );
          final args = {'message_id': message, 'emoji': _thumbsUp};
          final first = expectApplied(
            await room.act('react', 'thumbs-up', args),
          );
          final beforeRetry = await _reactions(room, message);
          _expectThumbsUp(beforeRetry, room, message);

          final retry = expectApplied(
            await room.act('react', 'thumbs-up', args),
          );
          expect(retry, first);
          expect(await _reactions(room, message), beforeRetry);
        },
      );

      test(
        'a single-choice vote records the caller and chosen variant',
        () async {
          final room = fixture();
          final poll = await _createPoll(room);
          final variant = poll.variants.first;
          expect(await _votes(room, poll.id), isEmpty);

          expectApplied(
            await room.act('poll_vote', 'vote-for-monday', {
              'polling_id': poll.id,
              'variant_ids': [variant],
            }),
          );
          expect(await _votes(room, poll.id), [
            {
              'author_id': room.caller,
              'polling_id': poll.id,
              'polling_variant_id': variant,
              'score': null,
            },
          ]);
        },
      );

      for (final (label, withScore) in [
        ('a second variant', false),
        ('a score', true),
      ]) {
        test(
          'a single-choice poll refuses $label without recording a vote',
          () async {
            final room = fixture();
            final poll = await _createPoll(room);
            expect(await _votes(room, poll.id), isEmpty);

            expectActDenied(
              await room.act('poll_vote', 'invalid-vote', {
                'polling_id': poll.id,
                'variant_ids': withScore
                    ? [poll.variants.first]
                    : poll.variants,
                if (withScore) 'score': 4,
              }),
            );
            expect(await _votes(room, poll.id), isEmpty);
          },
        );
      }
    });

    group('Callers without room admission', () {
      test('cannot react to the organizer’s message', () async {
        final room = fixture();
        final message = await room.humanMessage(
          'I have the keys.',
          other: true,
        );
        expect(await _reactions(room, message), isEmpty);

        expectActDenied(
          await room.act('react', 'outsider-reaction', {
            'message_id': message,
            'emoji': _thumbsUp,
          }),
        );
        expect(await _reactions(room, message), isEmpty);
      });

      test(
        'cannot mark the discussion as read or create a read receipt',
        () async {
          final room = fixture();
          await room.humanMessage('I have the keys.', other: true);
          expect(await room.mainRoomLastSeen(room.caller), isNull);

          expectActDenied(await room.act('mark_read', 'outsider-mark-read'));
          expect(await room.mainRoomLastSeen(room.caller), isNull);
        },
      );
    });
  },
  admitted: false,
);

Future<List<JsonObject>> _reactions(
  DiscussionPgFixture room,
  String message,
) async {
  final rows = await room.mcp.oauth.query(
    '''
SELECT id, message_id, user_id, emoji, created_at
FROM public.beacon_room_message_reaction WHERE message_id = @message
''',
    {'message': message},
  );
  return [for (final row in rows) row.toColumnMap()];
}

void _expectThumbsUp(
  List<JsonObject> rows,
  DiscussionPgFixture room,
  String message,
) {
  expect(rows, [
    allOf(
      containsPair('message_id', message),
      containsPair('user_id', room.caller),
      containsPair('emoji', _thumbsUp),
    ),
  ]);
}

Future<({String id, List<String> variants})> _createPoll(
  DiscussionPgFixture room,
) async {
  final message = await getIt<BeaconRoomCase>().createPoll(
    beaconId: room.request,
    userId: room.organizer,
    question: 'Which day?',
    variants: ['Monday', 'Tuesday'],
    pollType: 'single',
  );
  final poll = jsonDecode(message['pollDataJson']! as String) as JsonObject;
  return (
    id: poll['id']! as String,
    variants: [
      for (final variant in jsonRows(poll['variants']))
        variant['id']! as String,
    ],
  );
}

Future<List<JsonObject>> _votes(DiscussionPgFixture room, String poll) async {
  final rows = await room.mcp.oauth.query(
    '''
SELECT author_id, polling_id, polling_variant_id, score
FROM public.polling_act WHERE polling_id = @poll
''',
    {'poll': poll},
  );
  return [for (final row in rows) row.toColumnMap()];
}
