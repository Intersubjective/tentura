@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mockito/mockito.dart' show Fake;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/polling_case.dart';

import '../../support/pg_notification_recorder.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_discussion_act_pg_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

const _act = 'tentura_discussion_act';
const _invalid = 'invalid_discussion_action';
const _unavailable = 'discussion_unavailable';
const _days = {
  'question': 'Which day?',
  'variants': ['Mon', 'Tue'],
};

typedef _Poll = ({String id, String message, String mon, String tue});

Future<void> main() => McpPgFixture.register(
  'discussion_polls',
  (fixture) {
    late PeopleReadPgFixture people;
    late DiscussionPgFixture room;
    late String organizer;
    late String request;

    Future<DiscussionPgFixture> asUser(
      String user, {
      bool readOnly = false,
    }) async {
      final api = fixture();
      // Each real OAuth consent uses the fixture's fixed state. Keep all
      // active grants while starting a fresh authorization transaction.
      await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
      final token = await people.token(
        user,
        scopes: ['discussions.read', if (!readOnly) 'discussions.write'],
      );
      final lookup = await api.oauth.lookupAccess(token);
      final grant = (id: lookup!.grant.consent.id, token: token);
      final privacy = ConfirmationPgFixture(api.oauth);
      await privacy.setMode(grant, AgentConfirmMode.negativeOnly);
      return DiscussionPgFixture(
        RequestPgFixture(privacy, grant, user),
        organizer,
        request,
      );
    }

    setUp(() async {
      people = PeopleReadPgFixture(fixture());
      organizer = await people.createUser('Anna Kim');
      request = await people.createRequest(organizer, 'Choose a day');
      final caller = await people.createUser('Jo Patel');
      room = await asUser(caller);
      await room.admitCaller();
    });

    test(
      'the creation receipt identifies the message created by the room case',
      () async {
        // A fresh HTTP handler resolves the scoped case without changing the
        // shared handler or substituting a tool, repository or transaction.
        final router = await getIt.getAsync<RootRouter>();
        final rooms = _RecordingRooms(getIt<BeaconRoomCase>());
        getIt.pushNewScope(
          init: (scope) => scope.registerSingleton<BeaconRoomCase>(rooms),
        );
        addTearDown(() => getIt.popScope());
        final probe = createMcpProbe(
          router.routeHandler(),
          Uri.parse(room.mcp.oauth.origin),
          requestContext: const {},
        );
        final response = await room.data.privacy.call(
          room.data.grant,
          via: probe,
          tool: _act,
          id: 'publish-days',
          arguments: {'action': 'poll_create', 'request_id': request, ..._days},
        );
        final receipt = requireJsonMap(
          expectApplied(response)['structuredContent'],
        );
        expect(rooms.created, hasLength(1));
        final created = rooms.created.single;
        expect(receipt['message_id'], created['id']);
        final poll = requireJsonMap(
          jsonDecode(created['pollDataJson']! as String),
        );
        expect(receipt['polling_id'], poll['id']);
        expect((await room.messages()).single['id'], created['id']);
      },
    );

    test(
      'an admitted member creates one default poll even after replay',
      () async {
        final before = await _counts(room);
        final poll = await _create(room);
        final state = await _read(room, poll);
        expect(state['question'], 'Which day?');
        expect(state['pollType'], 'single');
        expect(state['isAnonymous'], isTrue);
        expect(state['allowRevote'], isTrue);
        expect(state['myVariantIds'], isEmpty);
        expect(state['totalVotes'], 0);
        expect(state['variants'], [
          {'id': poll.mon, 'description': 'Mon', 'votesCount': 0},
          {'id': poll.tue, 'description': 'Tue', 'votesCount': 0},
        ]);
        expect(await _create(room), poll);
        expect(await _counts(room), (
          polls: before.polls + 1,
          messages: before.messages + 1,
          votes: before.votes,
        ));
        final message = (await room.messages()).single;
        expect(message['id'], poll.message);
        expect(message['author_id'], room.caller);
        expect(message['linked_polling_id'], poll.id);
        expect(message['via_agent'], isTrue);
        expect(message['via_agent_grant_id'], room.data.grant.id);
        final audit = await room.data.privacy.operations(room.data.grant, _act);
        expect(
          audit,
          hasLength(1),
          reason: 'One audited operation across replay',
        );
      },
    );

    // The parity plan's Contract for every row requires confirmed writes,
    // budget enforcement and operation audit. Set a one-write grant policy
    // for the test rather than assuming any default daily allowance.
    test(
      'creation needs write scope and confirmation and spends one outward unit',
      () async {
        final before = await _counts(room);
        final reader = await asUser(organizer, readOnly: true);
        expectMcpScopeDenial(
          await reader.act('poll_create', 'read-only', _days),
          'discussions.write',
        );

        final data = room.data;
        await data.privacy.setMode(data.grant, AgentConfirmMode.allOutward);
        await room.mcp.oauth.query(
          '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{daily_outward_budget}', '1'::jsonb)
WHERE id = @grant::uuid
''',
          {'grant': data.grant.id},
        );
        final pending = expectConfirmationRequired(
          await room.act('poll_create', 'approve-days', _days),
        );
        expect(await _counts(room), before);
        final response = await data.call(_act, pending, {
          'request_id': request,
          'action': 'poll_create',
          ..._days,
        }, confirm: true);
        final output = requireJsonMap(
          expectApplied(response)['structuredContent'],
        );
        expect(
          (await room.messages()).single['linked_polling_id'],
          output['polling_id'],
        );
        final approved = await _counts(room);
        expect(approved.polls, before.polls + 1);
        await data.privacy.setMode(data.grant, AgentConfirmMode.negativeOnly);
        expectMcpRefusal(
          await room.act('poll_create', 'over-budget', _days),
          'rate_limited',
        );
        expect(await _counts(room), approved);
      },
    );

    for (final type in ['multiple', 'range']) {
      test(
        'a public $type poll preserves its mode and disables revision',
        () async {
          final poll = await _create(
            room,
            options: {
              'poll_type': type,
              'is_anonymous': false,
              'allow_revote': false,
            },
          );
          final state = await _read(room, poll);
          expect(state['pollType'], type);
          expect(state['isAnonymous'], isFalse);
          expect(state['allowRevote'], isFalse);
        },
      );
    }

    for (final (label, invalid) in const [
      ('unsupported ranked mode', {'poll_type': 'ranked'}),
      ('blank question', {'question': '  '}),
      (
        'only one nonblank answer',
        {
          'variants': ['Mon', '  '],
        },
      ),
      (
        'duplicate normalized answers',
        {
          'variants': ['Mon', ' mon '],
        },
      ),
    ]) {
      test(
        'rejects $label without writes and accepts the corrected poll',
        () async {
          final before = await _counts(room);
          expectMcpRefusal(
            await room.act('poll_create', 'invalid', {..._days, ...invalid}),
            _invalid,
          );
          expect(await _counts(room), before);
          // A dispatcher that rejects every create is not input validation.
          final corrected = await _create(room);
          expect((await _read(room, corrected))['question'], 'Which day?');
        },
      );
    }

    test('multiple choice records two choices for one voter', () async {
      final poll = await _create(room, options: {'poll_type': 'multiple'});
      expectApplied(await _vote(room, poll, [poll.mon, poll.tue]));
      expect(
        await _acts(room, poll),
        unorderedEquals([
          (user: room.caller, variant: poll.mon, score: null),
          (user: room.caller, variant: poll.tue, score: null),
        ]),
      );
      final state = await _read(room, poll);
      expect(state['myVariantIds'], unorderedEquals([poll.mon, poll.tue]));
      expect(state['totalVotes'], 1);
    });

    test(
      'range voting stores the selected score and refuses scores above five',
      () async {
        final poll = await _create(room, options: {'poll_type': 'range'});
        expectMcpRefusal(
          await _vote(room, poll, [poll.mon], score: 6),
          _invalid,
        );
        expect(await _acts(room, poll), isEmpty);
        expectApplied(await _vote(room, poll, [poll.mon], score: 4));
        expect(await _acts(room, poll), [
          (user: room.caller, variant: poll.mon, score: 4),
        ]);
      },
    );

    for (final type in ['single', 'multiple']) {
      test('a $type poll refuses a score without storing a choice', () async {
        final poll = await _create(room, options: {'poll_type': type});
        expectMcpRefusal(
          await _vote(room, poll, [poll.mon], score: 4),
          _invalid,
        );
        expect(await _acts(room, poll), isEmpty);
      });
    }

    test(
      'a variant from a different poll cannot be voted into this poll',
      () async {
        final first = await _appPoll(room);
        final second = await _appPoll(room);
        expectMcpRefusal(await _vote(room, first, [second.mon]), _invalid);
        expect(await _acts(room, first), isEmpty);
        expect(await _acts(room, second), isEmpty);
      },
    );

    for (final revise in [true, false]) {
      test(
        'a single choice ${revise ? 'changes to Tue' : 'stays Mon'} with allow_revote=$revise',
        () async {
          final poll = await _create(room, options: {'allow_revote': revise});
          expectApplied(await _vote(room, poll, [poll.mon]));
          expect((await _read(room, poll))['myVariantIds'], [poll.mon]);
          final next = await _vote(room, poll, [poll.tue]);
          if (revise) expectApplied(next);
          final choice = revise ? poll.tue : poll.mon;
          expect(await _acts(room, poll), [
            (user: room.caller, variant: choice, score: null),
          ]);
          expect((await _read(room, poll))['myVariantIds'], [choice]);
        },
      );
    }

    Future<DiscussionPgFixture> anotherMember([
      String name = 'Sam Rivera',
    ]) async {
      final member = await asUser(await people.createUser(name));
      await member.admitCaller();
      return member;
    }

    test(
      'three viewers see app-equivalent choices, counts and range averages',
      () async {
        final peer = await anotherMember();
        final reader = await asUser(organizer);
        final single = await _create(room);
        final range = await _create(
          room,
          operation: 'rate-days',
          options: {'poll_type': 'range'},
        );
        expectApplied(await _vote(room, single, [single.mon]));
        expectApplied(await _vote(room, range, [range.mon], score: 2));
        // A second principal votes through the app, not through the MCP writer.
        final app = getIt<PollingCase>();
        await app.create(
          authorId: peer.caller,
          pollingId: single.id,
          variantIds: [single.tue],
        );
        await app.create(
          authorId: peer.caller,
          pollingId: range.id,
          variantIds: [range.mon],
          score: 4,
        );

        for (final (viewer, choice) in [
          (room, single.mon),
          (peer, single.tue),
          (reader, null),
        ]) {
          final day = await _read(viewer, single);
          expect(day['totalVotes'], 2);
          expect(day['myVariantIds'], [if (choice != null) choice]);
          expect(jsonRows(day['variants']).map((v) => v['votesCount']), [1, 1]);
          final ratings = await _read(viewer, range);
          expect(ratings['totalVotes'], 2);
          expect(ratings['myVariantIds'], [if (choice != null) range.mon]);
          final variants = jsonRows(ratings['variants']);
          expect(variants.map((v) => v['votesCount']), [2, 0]);
          expect(variants.first['avgScore'], 3.0);
        }
      },
    );

    test(
      'anonymous results hide voters from the author, a voter and an observer',
      () async {
        final voter = await anotherMember();
        final observer = await anotherMember('Lee Jones');
        final poll = await _create(room);
        expectApplied(await _vote(voter, poll, [poll.mon]));
        for (final viewer in [room, voter, observer]) {
          final state = await _read(viewer, poll);
          expect(state['totalVotes'], 1);
          expect(jsonEncode(state), isNot(contains(voter.caller)));
        }
      },
    );

    for (final creating in [true, false]) {
      test(
        creating
            ? 'publishing an anonymous poll notifies the room without voter details'
            : 'anonymous votes and revisions never identify the voter in realtime',
        () async {
          final voter = await anotherMember();
          // Exercise voting even before MCP creation is available.
          final existing = creating ? null : await _appPoll(room);
          final db = room.mcp.oauth;
          await db.writer.execute('LISTEN entity_changes');
          final recorder = PgNotificationRecorder(
            db.writer.channels['entity_changes'],
          );
          addTearDown(() async {
            await recorder.cancel();
            await db.writer.execute('UNLISTEN entity_changes');
          });

          Future<void> checkEvents() async {
            await recorder.flush(
              sendBarrier: (token) async {
                await db.query("SELECT pg_notify('entity_changes', @payload)", {
                  'payload': jsonEncode({'entity': 'barrier', 'id': token}),
                });
              },
            );
            // Creation can invalidate via room_message: the polling row is
            // inserted before its message link exists. Inspect both kinds.
            final changes = recorder.messages.where(
              (event) =>
                  event['id'] == request &&
                  (event['entity'] == 'room_poll' ||
                      event['entity'] == 'room_message'),
            );
            expect(changes, isNotEmpty);
            if (!creating) {
              expect(
                changes.map((event) => event['entity']),
                contains('room_poll'),
              );
            }
            for (final change in changes) {
              // user_ids is internal delivery metadata, not vote attribution.
              // Do not constrain recipient sets, ordering or chunking.
              final payload = JsonObject.of(change)..remove('user_ids');
              final wire = jsonEncode(payload);
              expect(wire, isNot(contains(voter.caller)));
              expect(
                wire,
                isNot(matches(RegExp(r'"voter_?ids?"', caseSensitive: false))),
              );
            }
            recorder.messages.clear();
          }

          if (existing == null) {
            await _create(room);
            await checkEvents();
          } else {
            for (final choice in [existing.mon, existing.tue]) {
              expectApplied(await _vote(voter, existing, [choice]));
              await checkEvents();
            }
          }
        },
      );
    }

    test(
      'public results identify voters only to the author and people who voted',
      () async {
        final voter = await anotherMember();
        final observer = await anotherMember('Lee Jones');
        final poll = await _create(room, options: {'is_anonymous': false});
        expectApplied(await _vote(voter, poll, [poll.mon]));
        for (final viewer in [room, voter]) {
          final variants = jsonRows((await _read(viewer, poll))['variants']);
          expect(variants.first['voterIds'], [voter.caller]);
          expect(variants.last['voterIds'], isEmpty);
        }
        final state = await _read(observer, poll);
        expect(state['totalVotes'], 1);
        expect(jsonRows(state['variants']).map((v) => v['votesCount']), [1, 0]);
        expect(jsonEncode(state), isNot(contains('voterIds')));
        expectApplied(await _vote(observer, poll, [poll.tue]));
        final after = jsonRows((await _read(observer, poll))['variants']);
        expect(after.first['voterIds'], [voter.caller]);
        expect(after.last['voterIds'], [observer.caller]);
      },
    );

    test(
      'closing a Request freezes votes and new polls but keeps the results readable',
      () async {
        final poll = await _create(room);
        expectApplied(await _vote(room, poll, [poll.mon]));
        final results = await _read(room, poll);
        expect(results['totalVotes'], 1);
        expect(results['myVariantIds'], [poll.mon]);
        await getIt<ClosureCase>().close(
          authorId: organizer,
          beaconId: request,
        );
        expect(
          (await room.data.row(request))['status'],
          BeaconStatus.closed.smallintValue,
        );
        final before = await _counts(room);
        expectMcpRefusal(await _vote(room, poll, [poll.tue]), _unavailable);
        expectMcpRefusal(
          await room.act('poll_create', 'late-poll', _days),
          _unavailable,
        );
        expect(await _counts(room), before);
        expect(await _acts(room, poll), [
          (user: room.caller, variant: poll.mon, score: null),
        ]);
        expect(await _read(room, poll), results);
      },
    );

    for (final revoked in [false, true]) {
      test(
        '${revoked ? 'former members' : 'outsiders'} cannot vote or create polls',
        () async {
          final outsider = await asUser(await people.createUser('Alex Brown'));
          if (revoked) await outsider.admitCaller();
          final poll = await _appPoll(room);
          if (revoked) {
            expect(await outsider.readIds(), contains(poll.message));
            final rows = await fixture().oauth.query(
              '''
UPDATE public.beacon_participant SET room_access = @left
WHERE beacon_id = @request AND user_id = @user RETURNING room_access
''',
              {
                'request': request,
                'user': outsider.caller,
                'left': RoomAccessBits.left,
              },
            );
            expect(rows.single.single, RoomAccessBits.left);
          }
          final before = await _counts(room);
          final vote = await _vote(outsider, poll, [poll.mon]);
          final create = await outsider.act(
            'poll_create',
            'unauthorized-poll',
            _days,
          );
          expectMcpRefusal(vote, _unavailable);
          expectMcpRefusal(create, _unavailable);
          expect(await _acts(room, poll), isEmpty);
          expect(await _counts(room), before);
        },
      );
    }

    test(
      'even a member of both discussions cannot substitute a poll from the other Request',
      () async {
        final other = DiscussionPgFixture(
          room.data,
          organizer,
          await people.createRequest(organizer, 'Another move'),
        );
        await other.admitCaller();
        final poll = await _create(other);
        final before = await _counts(room);
        expectMcpRefusal(await _vote(room, poll, [poll.mon]), _unavailable);
        expect(await _counts(room), before);
        expect(await _acts(other, poll), isEmpty);
      },
    );
  },
  contactMatchHmacKeys: '1:discussion-privacy-test-key',
);

Future<_Poll> _create(
  DiscussionPgFixture room, {
  String operation = 'choose-day',
  JsonObject options = const {},
}) async {
  final response = await room.act('poll_create', operation, {
    ..._days,
    ...options,
  });
  final result = requireJsonMap(expectApplied(response)['structuredContent']);
  for (final key in ['polling_id', 'message_id']) {
    expect(result[key], allOf(isA<String>(), isNotEmpty), reason: key);
  }
  final message = result['message_id']! as String;
  final poll = _poll(message, await _appState(room, message));
  expect(poll.id, result['polling_id']);
  return poll;
}

// App-created polls still exercise the vote boundary independently of creation.
Future<_Poll> _appPoll(DiscussionPgFixture room) async {
  final message = await getIt<BeaconRoomCase>().createPoll(
    beaconId: room.request,
    userId: room.organizer,
    question: 'Which day?',
    variants: ['Mon', 'Tue'],
  );
  return _poll(
    message['id']! as String,
    requireJsonMap(jsonDecode(message['pollDataJson']! as String)),
  );
}

_Poll _poll(String message, JsonObject state) {
  final variants = jsonRows(state['variants']);
  expect(variants.map((v) => v['description']), ['Mon', 'Tue']);
  final mon = variants.first['id']! as String;
  final tue = variants.last['id']! as String;
  expect(mon, isNot(tue));
  return (id: state['id']! as String, message: message, mon: mon, tue: tue);
}

Future<http.Response> _vote(
  DiscussionPgFixture room,
  _Poll poll,
  List<String> choices, {
  int? score,
}) => room.act(
  'poll_vote',
  'vote-${poll.id}-${choices.first}-${score ?? 'pick'}',
  {
    'polling_id': poll.id,
    'variant_ids': choices,
    'score': ?score,
  },
);

Future<JsonObject> _appState(DiscussionPgFixture viewer, String id) async {
  final messages = await getIt<BeaconRoomCase>().listMessages(
    beaconId: viewer.request,
    userId: viewer.caller,
  );
  final message = messages.singleWhere((row) => row['id'] == id);
  return requireJsonMap(jsonDecode(message['pollDataJson']! as String));
}

Future<JsonObject> _read(DiscussionPgFixture viewer, _Poll poll) async {
  final response = await callPeopleReadTool(
    viewer.mcp,
    viewer.data.grant.token,
    'tentura_discussion_read',
    {'request_id': viewer.request, 'scope': 'discussion'},
  );
  final items = jsonRows(readToolOutput(response)['items']);
  final item = items.singleWhere((row) => row['id'] == poll.message);
  final actual = requireJsonMap(item['poll']);
  expect(actual['id'], poll.id);
  final app = await _appState(viewer, poll.message);
  if (app['isAnonymous'] == true) {
    expect(jsonEncode(item), isNot(contains('voterIds')));
  }
  // Only free text has a different wire representation. Validate its
  // provenance before comparing every field, including viewer-only state.
  String unwrap(Object? text) {
    final by = item['authorId'] == viewer.caller ? 'self' : 'other';
    final value = requireJsonMap(text)['text']! as String;
    expect(text, readText(value, by: by));
    return value;
  }

  final state = {
    ...actual,
    'question': unwrap(actual['question']),
    'variants': [
      for (final variant in jsonRows(actual['variants']))
        {...variant, 'description': unwrap(variant['description'])},
    ],
  };
  expect(state, app, reason: 'Poll results must match the app for this viewer');
  return state;
}

Future<({int polls, int messages, int votes})> _counts(
  DiscussionPgFixture room,
) async {
  // Snapshot the isolated database, including orphan polls and writes to
  // the wrong Request. Fixtures need not truncate tables between tests.
  final row = (await room.mcp.oauth.query('''
SELECT (SELECT count(*) FROM public.polling),
       (SELECT count(*) FROM public.beacon_room_message),
       (SELECT count(*) FROM public.polling_act)
''')).single;
  return (
    polls: row[0]! as int,
    messages: row[1]! as int,
    votes: row[2]! as int,
  );
}

Future<List<({String user, String variant, int? score})>> _acts(
  DiscussionPgFixture room,
  _Poll poll,
) async {
  final rows = await room.mcp.oauth.query(
    '''
SELECT author_id, polling_variant_id, score
FROM public.polling_act WHERE polling_id = @id
''',
    {'id': poll.id},
  );
  return [
    for (final row in rows)
      (
        user: row[0]! as String,
        variant: row[1]! as String,
        score: row[2] as int?,
      ),
  ];
}

/// Observe the real room write at its public boundary. A parallel insert
/// returning equivalent JSON cannot supply a receipt from this case.
final class _RecordingRooms extends Fake implements BeaconRoomCase {
  _RecordingRooms(this.delegate);

  final BeaconRoomCase delegate;
  final created = <JsonObject>[];

  @override
  Future<JsonObject> createPoll({
    required String beaconId,
    required String userId,
    required String question,
    required List<String> variants,
    String? pollType,
    bool? isAnonymous,
    bool? allowRevote,
  }) async {
    final message = await delegate.createPoll(
      beaconId: beaconId,
      userId: userId,
      question: question,
      variants: variants,
      pollType: pollType,
      isAnonymous: isAnonymous,
      allowRevote: allowRevote,
    );
    created.add(message);
    return message;
  }
}
