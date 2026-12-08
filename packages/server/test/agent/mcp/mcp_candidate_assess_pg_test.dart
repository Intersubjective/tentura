@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/phantom_tie.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/port/phantom_merge_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const _offerMessage = 'I can bring tools and help with the planting.';
const _helpTypes = ['tools', 'time'];

Future<void> main() => McpPgFixture.register('candidate_assess', (fixture) {
  late McpPgFixture harness;
  late PeopleReadPgFixture data;
  late String author;
  late String request;
  late String candidate;
  late String token;

  setUp(() async {
    harness = fixture();
    data = PeopleReadPgFixture(harness);
    author = await data.createUser('Garden coordinator');
    request = await data.createRequest(author, 'Plant new trees');
    candidate = await data.createUser('Volunteer');
    token = await data.token(author);
  });

  Future<void> seedOffer() => harness.oauth.query(
    '''
INSERT INTO public.beacon_help_offer
  (beacon_id, user_id, message, help_type, status, offer_kind)
VALUES (@request, @candidate, @message, @helpTypes, 0, 0)
''',
    {
      'request': request,
      'candidate': candidate,
      'message': _offerMessage,
      'helpTypes': jsonEncode(_helpTypes),
    },
  );

  Future<String> forward(
    String sender,
    String recipient, {
    String? parent,
  }) async {
    final id = generateId('F');
    await harness.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@id, @request, @sender, @recipient, @parent)
''',
      {
        'id': id,
        'request': request,
        'sender': sender,
        'recipient': recipient,
        'parent': parent,
      },
    );
    return id;
  }

  Future<String> addMutualConnection(String name) async {
    final peer = await data.createUser(name);
    for (final user in [author, candidate]) {
      await data.voteFor(user, peer);
      await data.voteFor(peer, user);
    }
    return peer;
  }

  Future<void> setAccountAge(int days) => harness.oauth.query(
    '''
UPDATE public."user"
SET created_at = now() - make_interval(days => @days)
WHERE id = @candidate
''',
    {'candidate': candidate, 'days': days},
  );

  Future<http.Response> call() => callPeopleReadTool(
    harness,
    token,
    'tentura_candidate_assess',
    {'request_id': request, 'user_id': candidate},
  );

  Future<JsonObject> assess() async => readToolOutput(await call());

  Future<void> mutateAsAuthor(
    String field,
    String query,
    JsonObject variables,
  ) async {
    final authorToken = getIt<AuthCase>().issueAccessToken(author).rawToken;
    final response = await harness.oauth.api(
      Request(
        'POST',
        Uri.parse(harness.oauth.origin).resolve('/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $authorToken',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    expect(
      jsonDecode(body),
      allOf(
        isNot(contains('errors')),
        containsPair('data', containsPair(field, true)),
      ),
    );
  }

  group('Request candidate assessment', () {
    test(
      'a former person entry is known until the author unmerges it',
      () async {
        await seedOffer();
        final phantom = await data.createPhantom(author, 'Garden volunteer');
        final merges = getIt<PhantomMergeCase>();
        final merged = await merges.merge(
          ownerId: author,
          phantomId: phantom,
          userId: candidate,
          origin: PhantomMergeOrigin.manualLink.code,
        );
        expect(merged, isA<PhantomMerged>());
        final before = await call();

        expect(
          await merges.unmerge(ownerId: author, phantomId: phantom),
          isTrue,
        );
        final after = await call();

        final linked = readToolOutput(before);
        expect(linked['familiarity'], 'known');
        expect(
          jsonRows(linked['reasons']),
          _hasReason('merged_from_my_person', {'phantom_id': phantom}),
        );
        final unlinked = readToolOutput(after);
        expect(unlinked['familiarity'], 'unknown');
        expect(
          jsonRows(unlinked['reasons']),
          isNot(_hasReason('merged_from_my_person')),
        );
      },
    );

    test('connecting to a candidate one way makes them likely known', () async {
      await seedOffer();
      await data.voteFor(author, candidate);

      final assessment = await assess();
      expect(assessment['familiarity'], 'likely_known');
      expect(
        jsonRows(assessment['reasons']),
        _hasReason('i_connect_to_them'),
      );
    });

    test('a forward path explains how an unknown candidate arrived', () async {
      final intermediary = await data.createUser('Forwarder');
      final firstHop = await forward(author, intermediary);
      await forward(intermediary, candidate, parent: firstHop);
      await seedOffer();

      final assessment = await assess();
      expect(assessment['familiarity'], 'unknown');
      expect(
        jsonRows(assessment['reasons']),
        _hasReason('forward_path', {'via': contains(intermediary)}),
      );
    });

    test(
      'a mutual connection is known until the candidate disconnects',
      () async {
        await seedOffer();
        await data.voteFor(author, candidate);
        await data.voteFor(candidate, author);
        final before = await call();

        await harness.oauth.query(
          'DELETE FROM public.vote_user WHERE subject = @candidate AND object = @author',
          {'candidate': candidate, 'author': author},
        );
        final after = await call();

        final mutual = readToolOutput(before);
        expect(mutual['familiarity'], 'known');
        expect(
          jsonRows(mutual['reasons']),
          _hasReason('mutual_connection', {
            'since': isA<String>().having(
              DateTime.tryParse,
              'timestamp',
              isNotNull,
            ),
          }),
        );
        final oneWay = readToolOutput(after);
        expect(oneWay['familiarity'], 'likely_known');
        expect(
          jsonRows(oneWay['reasons']),
          allOf(
            _hasReason('i_connect_to_them'),
            isNot(_hasReason('mutual_connection')),
          ),
        );
      },
    );

    test('one shared mutual connection leaves a candidate unknown', () async {
      await seedOffer();
      await addMutualConnection('Shared connection');

      expect((await assess())['familiarity'], 'unknown');
    });

    test(
      'two shared mutual connections are listed and make a candidate likely known',
      () async {
        await seedOffer();
        final first = await addMutualConnection('First shared connection');
        final second = await addMutualConnection('Second shared connection');

        final assessment = await assess();
        expect(assessment['familiarity'], 'likely_known');
        expect(
          jsonRows(assessment['reasons']),
          _hasReason('mutual_connections', {
            'n': 2,
            'ids': unorderedEquals([first, second]),
          }),
        );
      },
    );

    test(
      'counts every shared mutual connection and reports at most three IDs',
      () async {
        await seedOffer();
        final peers = [
          for (final name in ['Avery', 'Blair', 'Casey', 'Dana'])
            await addMutualConnection(name),
        ];

        final assessment = await assess();
        expect(assessment['familiarity'], 'likely_known');
        expect(
          jsonRows(assessment['reasons']),
          _hasReason('mutual_connections', {
            'n': peers.length,
            'ids': allOf(
              isA<List<Object?>>().having(
                (ids) => ids.length,
                'length',
                inInclusiveRange(1, 3),
              ),
              everyElement(isIn(peers)),
            ),
          }),
        );
      },
    );

    test(
      'the author’s private note makes a candidate likely known until deleted',
      () async {
        await seedOffer();
        await mutateAsAuthor(
          'personNoteUpsert',
          r'''
mutation SaveNote($userId: String, $body: String!) {
  personNoteUpsert(subjectUserId: $userId, body: $body)
}
''',
          {'userId': candidate, 'body': 'Met at the garden.'},
        );
        final before = await call();

        await mutateAsAuthor(
          'personNoteDelete',
          r'''
mutation RemoveNote($userId: String) {
  personNoteDelete(subjectUserId: $userId)
}
''',
          {'userId': candidate},
        );
        final after = await call();

        final withNote = readToolOutput(before);
        expect(withNote['familiarity'], 'likely_known');
        expect(jsonRows(withNote['reasons']), _hasReason('my_note'));
        final withoutNote = readToolOutput(after);
        expect(withoutNote['familiarity'], 'unknown');
        expect(jsonRows(withoutNote['reasons']), isNot(_hasReason('my_note')));
      },
    );

    test(
      'the author’s people tag makes a candidate likely known until untagged',
      () async {
        await seedOffer();
        final tag = await data.createTag(author, 'Garden volunteers');
        await data.tagUser(author, tag, candidate);
        final before = await call();

        await mutateAsAuthor(
          'personTagMembersApply',
          r'''
mutation RemoveTagMember($ops: [PersonTagMemberOpInput!]!, $clientOpId: String!) {
  personTagMembersApply(ops: $ops, clientOpId: $clientOpId)
}
''',
          {
            'ops': [
              {
                'tagId': tag,
                'personId': candidate,
                'op': 'remove',
                'source': 0,
              },
            ],
            'clientOpId': generateId('OP'),
          },
        );
        final after = await call();

        final tagged = readToolOutput(before);
        expect(tagged['familiarity'], 'likely_known');
        expect(
          jsonRows(tagged['reasons']),
          _hasReason('my_tags', {
            'ids': [tag],
          }),
        );
        final untagged = readToolOutput(after);
        expect(untagged['familiarity'], 'unknown');
        expect(jsonRows(untagged['reasons']), isNot(_hasReason('my_tags')));
      },
    );

    test(
      'a suggested tie from a person entry leaves a candidate unknown',
      () async {
        await seedOffer();
        final phantom = await data.createPhantom(author, 'Garden neighbour');
        // Tie creation requires the candidate to be visible in the author's
        // Field. Seed visibility without adding a vote, shared Request or path.
        await harness.oauth.query(
          '''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @author, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
''',
          {
            'author': author,
            'peers': TypedValue(Type.textArray, [candidate]),
          },
        );
        final tie = await getIt<PhantomTieCase>().create(
          author: author,
          from: PersonSubject.phantom(phantom),
          to: PersonSubject.user(candidate),
          kind: PhantomTieKind.knowEachOther,
        );

        final assessment = await assess();
        expect(assessment['familiarity'], 'unknown');
        final reasons = jsonRows(assessment['reasons']);
        expect(
          reasons.map((reason) => reason['kind']),
          isNot(contains(matches('tie'))),
        );
        expect(jsonEncode(reasons), isNot(contains(tie)));
      },
    );

    test(
      'reports absent pre-approval as false outside familiarity reasons',
      () async {
        await seedOffer();

        final assessment = await assess();
        expect(assessment, containsPair('preapproved', isFalse));
        final kinds = jsonRows(
          assessment['reasons'],
        ).map((reason) => reason['kind']);
        expect(
          kinds,
          isNot(
            contains(matches(RegExp('pre[_ -]?approv', caseSensitive: false))),
          ),
        );
      },
    );

    test('flags a three-day-old candidate who has no forward path', () async {
      await setAccountAge(3);
      await seedOffer();

      expect(
        (await assess())['flags'],
        containsAll(['new_account', 'no_path']),
      );
    });

    test(
      'reports the forward path and flags only a young routed candidate',
      () async {
        await setAccountAge(3);
        final intermediary = await data.createUser('Forwarder');
        final firstHop = await forward(author, intermediary);
        await forward(intermediary, candidate, parent: firstHop);
        await seedOffer();
        final youngResponse = await call();

        await setAccountAge(30);
        final establishedResponse = await call();

        final path = _hasReason('forward_path', {
          'via': contains(intermediary),
        });
        final young = readToolOutput(youngResponse);
        expect(jsonRows(young['reasons']), path);
        expect(young['flags'], isA<List<Object?>>());
        expect(
          young['flags'],
          allOf(contains('new_account'), isNot(contains('no_path'))),
        );

        final established = readToolOutput(establishedResponse);
        expect(jsonRows(established['reasons']), path);
        expect(established['flags'], isA<List<Object?>>());
        expect(
          established['flags'],
          allOf(isNot(contains('new_account')), isNot(contains('no_path'))),
        );
      },
    );

    test(
      'a shared Request is reported and leaves a candidate unknown',
      () async {
        final shared = await data.createRequest(author, 'Tend the orchard');
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@shared, @candidate, 2, 0, 3)
''',
          {'shared': shared, 'candidate': candidate},
        );
        await seedOffer();

        final assessment = await assess();
        expect(assessment['familiarity'], 'unknown');
        expect(
          jsonRows(assessment['reasons']),
          _hasReason('shared_requests', {'n': 1}),
        );
      },
    );

    test(
      'a read grant returns the active regular offer with its message and help types',
      () async {
        await seedOffer();

        expect(
          (await assess())['offer'],
          allOf(
            containsPair('message', readText(_offerMessage, by: 'other')),
            containsPair('help_types', unorderedEquals(_helpTypes)),
            containsPair('kind', 'regular'),
          ),
        );
      },
    );
  });
});

Matcher _hasReason(String kind, [JsonObject details = const {}]) => contains(
  allOf([
    containsPair('kind', kind),
    for (final MapEntry(key: field, value: expected) in details.entries)
      containsPair(field, expected),
  ]),
);
