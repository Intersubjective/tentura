@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart'
    show graphqlSchema;
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/port/capability_tag_evidence_port.dart';
import 'package:tentura_server/domain/port/witness_window_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/pg_test_public_keys.dart';
import '../../support/tag_evidence_cursor_expectations.dart';
import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const _tool = 'tentura_person_tag_evidence';
const _tag = 'transport';
const _actorName = 'Piano mover';
const _title = 'Move a piano';

Future<void> main() => McpPgFixture.register('person_tag_evidence', (fixture) {
  group('Reading person tag evidence', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String subject;
    late String actor;
    late String request;
    late String token;
    late DateTime occurredAt;

    Future<void> connect(String person) async {
      await data.voteFor(viewer, person);
      await data.voteFor(person, viewer);
    }

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewer = await data.createUser('Reader');
      subject = await data.createUser('Helper');
      actor = await data.createUser(_actorName);
      await connect(subject);
      await connect(actor);
      request = await data.createRequest(viewer, _title);
      token = await data.token(viewer, scopes: ['tentura.read']);
      occurredAt = DateTime.now().toUtc();
    });

    Future<void> add(
      int source,
      String observer, {
      String? person,
      String tag = _tag,
      String? beacon,
      String note = '',
      DateTime? at,
      bool anonymous = false,
    }) async {
      // Space the default fixtures by day so cursor tests still distinguish
      // events, and named confirmations are outside the 24-hour delay.
      occurredAt =
          at ?? occurredAt.subtract(const Duration(days: 1, minutes: 1));
      await harness.oauth.query(
        '''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type,
   beacon_id, note, created_at${anonymous ? ', attribution' : ''})
VALUES (@id, @subject, @actor, @tag, @source, @beacon, @note, @at${anonymous ? ", 'anonymous'" : ''})
''',
        {
          'id': generateId('CE'),
          'subject': person ?? subject,
          'actor': observer,
          'tag': tag,
          'source': source,
          'beacon': beacon,
          'note': note,
          'at': occurredAt,
        },
      );
    }

    Future<void> block(String person) async {
      await harness.oauth.query(
        'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
        'VALUES (@viewer, @person, @viewer)',
        {'viewer': viewer, 'person': person},
      );
    }

    Future<JsonObject> page({
      String? person,
      String tag = _tag,
      String? cursor,
    }) async {
      final response = await callPeopleReadTool(harness, token, _tool, {
        'person_id': person ?? subject,
        'tag': tag,
        'cursor': ?cursor,
      });
      final result = readToolOutput(response);
      expect(result, contains('nextCursor'));
      expect(result['events'], isA<List<Object?>>());
      return result;
    }

    Future<JsonObject> profilePage({String? cursor}) async {
      final result =
          await graphqlSchema.parseAndExecute(
                '''
query {
  capabilityTagEvidence(targetId: "$subject", slug: "$_tag"
    ${cursor == null ? '' : ', cursor: ${jsonEncode(cursor)}'}) {
    events {
      kind actorUserId occurredAt beacon { id title } beaconVisible role tier
    }
    nextCursor
  }
}
''',
                globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewer)},
              )
              as JsonObject;
      expect(result, isNot(contains('errors')));
      expect(
        result['capabilityTagEvidence'],
        isA<JsonObject>(),
        reason: '$result',
      );
      return result['capabilityTagEvidence']! as JsonObject;
    }

    for (final blocked in [true, false]) {
      final hidden = blocked ? 'blocked' : 'outside mutual visibility';

      Future<void> flood() async {
        final source = blocked ? actor : await data.createUser('Hidden mover');
        if (blocked) await block(source);
        for (var i = 0; i <= CapabilityTagEvidencePort.pageSize; i++) {
          await add(
            1,
            source,
            beacon: request,
            at: DateTime.now().toUtc().subtract(Duration(minutes: i + 1)),
          );
        }
      }

      test(
        'hidden forwards from a source $hidden do not affect evidence items or pagination',
        () async {
          await add(1, viewer, beacon: request);
          final jwt = await harness.humanJwt(user: viewer);
          Future<JsonObject> graph() async =>
              (await harness.graphqlSuccess(jwt, '''
{ capabilityTagEvidence(targetId: "$subject", slug: "$_tag") {
  events { kind actorUserId actorVisible occurredAt beacon { id title } beaconVisible role tier }
  nextCursor
} }
''', 'capabilityTagEvidence'))!
                  as JsonObject;

          // The MCP title has an untrusted-text envelope. Preserve *all*
          // other fields, including extra keys, for strict page equality.
          JsonObject unpack(JsonObject result) => {
            ...result,
            'events': [
              for (final event in jsonRows(result['events']))
                {
                  ...event,
                  if (event['beacon'] case final JsonObject beacon)
                    'beacon': {
                      ...beacon,
                      if (beacon['title'] case final JsonObject title)
                        'title': title['text'],
                    },
                },
            ],
          };
          final baseline = await graph();
          final event = jsonRows(baseline['events']).single;
          expect(event['actorUserId'], viewer);
          expect(event['beacon'], {'id': request, 'title': _title});
          expect(baseline['nextCursor'], isNull);
          final first = await page();
          expect(unpack(first), baseline);
          await flood();
          final after = await page();
          final app = await graph();
          expect(
            after['nextCursor'],
            isNull,
            reason: 'One visible event fits on the first page',
          );
          expect(unpack(after), app);
          expect(
            after,
            first,
            reason:
                'Only authorized sources may fill a page or generate a cursor',
          );
          expect(app, baseline);
        },
      );

      test(
        'capability details match subjective tags, explanation and cues with a source $hidden',
        () async {
          final witness = await data.createUser('Garden witness');
          await getIt<WitnessWindowPort>().storeWindow(
            egoId: viewer,
            normalizedContext: '',
            weights: [
              WitnessWeight(witnessUserId: witness, m: 1, admitted: true),
            ],
          );
          await add(1, viewer, beacon: request);
          final jwt = await harness.humanJwt(user: viewer);
          Future<JsonObject> graph() async {
            final json = await harness.graphqlBody(jwt, '''
{
  subjectiveTags(targetId: "$subject") { subjectUserId tagSlug tier explanationKey }
  tagExplanation(targetId: "$subject", slug: "$_tag")
  personCapabilityCues(subjectUserId: "$subject") {
    privateLabels forwardReasonsByMe { slug count lastSeenAt }
    commitRoles { slug beaconId beaconTitle createdAt }
    closeAckByMe { slug beaconId beaconTitle createdAt }
    closeAckAboutMe { slug beaconId beaconTitle createdAt }
    viewerVisible { slug hasManualLabel }
  }
}
''');
            expect(json['errors'], isNull, reason: '$json');
            return json['data']! as JsonObject;
          }

          final responses = <JsonObject>[];
          Future<JsonObject> details() async {
            final person = readToolOutput(
              await callPeopleReadTool(harness, token, personGetTool, {
                'person_id': subject,
              }),
            );
            // Opt in so callers using the legacy two-key page keep its shape.
            final explained = readToolOutput(
              await callPeopleReadTool(harness, token, _tool, {
                'person_id': subject,
                'tag': _tag,
                'include_explanation': true,
              }),
            );
            responses.add({'dossier': person, 'evidence': explained});
            return {
              'subjectiveTags': [
                for (final tag in jsonRows(person['help_tags']))
                  {
                    'subjectUserId': person['id'],
                    'tagSlug': tag['tag'],
                    'tier': tag['tier'],
                    'explanationKey': tag['explanation'],
                  },
              ],
              'tagExplanation': explained['tagExplanation'],
              'personCapabilityCues': person['capabilityCues'],
            };
          }

          final app = await graph();
          expect(app['subjectiveTags'], [containsPair('tagSlug', _tag)]);
          expect(app['tagExplanation'], 'ownRouting');
          expect(
            app['personCapabilityCues'],
            containsPair('forwardReasonsByMe', [containsPair('count', 1)]),
          );
          final first = await details();
          await flood();
          final updated = await graph();
          final second = await details();
          expect(updated, app);
          expect([first, second], [app, updated]);
          expect(
            responses.last,
            responses.first,
            reason: 'No hidden source may affect a count, total or cursor',
          );
        },
      );
    }

    test(
      'Confirmation attribution shows only mature named confirmations with the UTC day',
      () async {
        final now = occurredAt;
        final day = DateTime.utc(now.year, now.month, now.day - 3);
        await add(
          3,
          actor,
          beacon: request,
          at: day.add(const Duration(hours: 15, minutes: 42, seconds: 7)),
        );
        await add(
          3,
          actor,
          beacon: await data.createRequest(viewer, 'Recent delivery'),
          at: now.subtract(const Duration(minutes: 1)),
        );

        final result = await page();
        expect(result.keys, unorderedEquals(['events', 'nextCursor']));
        expect(result['nextCursor'], isNull);
        final events = jsonRows(result['events']);
        expect(events, hasLength(1));
        final visible = events.single;
        expect(visible['kind'], 'outcome_confirmation');
        expect(visible['actorUserId'], actor);
        expect(visible['beacon'], containsPair('id', request));
        expect(visible['occurredAt'], day.toIso8601String());

        await add(
          3,
          actor,
          beacon: await data.createRequest(viewer, 'Anonymous delivery'),
          at: now.subtract(const Duration(days: 2)),
          anonymous: true,
        );
        expect(await page(), result);
      },
    );

    test('tentura.read alone returns structured events', () async {
      await add(1, viewer, beacon: request);
      final result = await page();
      expect(result['events'], [containsPair('kind', 'forward')]);
      expect(result['nextCursor'], isNull);
    });

    test(
      'confirmations, forwards and picks match the viewer’s GraphQL profile in order',
      () async {
        await add(3, actor, beacon: request);
        await add(1, viewer, beacon: request);
        await add(4, actor);
        await add(1, viewer, tag: 'pets');
        final profile = await profilePage();
        final expected = jsonRows(profile['events']);
        expect(expected.map((e) => e['kind']), [
          'outcome_confirmation',
          'forward',
          'seed',
        ]);
        expect(expected.map((e) => e['role']), [
          'confirmer',
          'forwarder',
          'picker',
        ]);
        expect(expected.map((e) => e['actorUserId']), [actor, viewer, actor]);
        expect(expected.first['beacon'], {'id': request, 'title': _title});
        final result = await page();
        expect(
          jsonRows(result['events']).map(_profileFields),
          equals(expected),
        );
        expect(
          jsonRows(result['events']).map((e) => e['occurredAt']),
          everyElement(endsWith('T00:00:00.000Z')),
        );
        expect(result['nextCursor'], isNull);
      },
    );

    for (final blocked in [false, true]) {
      final hidden = blocked
          ? 'blocked by the viewer'
          : 'outside mutual visibility';
      test(
        'omits a confirmation from a source $hidden',
        () async {
          final confirmer = blocked
              ? actor
              : await data.createUser('Hidden mover');
          await add(3, confirmer, beacon: request);
          if (blocked) await block(confirmer);
          final result = await page();
          expect(result['events'], isEmpty);
          expect(result['nextCursor'], isNull);
          expect(jsonEncode(result), isNot(contains(request)));
          expect(jsonEncode(result), isNot(contains(confirmer)));
          expect(
            jsonEncode(result),
            isNot(contains(blocked ? _actorName : 'Hidden mover')),
          );
        },
      );
    }

    test(
      'an unreadable Request is described without its id or title',
      () async {
        const title = 'Confidential delivery';
        final private = await data.createRequest(actor, title);
        final access = await harness.oauth.query(
          'SELECT public.beacon_can_read_content(@id, @viewer)',
          {'id': private, 'viewer': viewer},
        );
        expect(access.single.single, isFalse);
        await add(1, actor, beacon: private);
        final result = await page();
        expect(result['events'], hasLength(1));
        final event = jsonRows(result['events']).single;
        expect(event['kind'], 'forward');
        expect(event['actorUserId'], actor);
        expect(event, containsPair('beacon', null));
        expect(event['beaconVisible'], isFalse);
        expect(jsonEncode(event), contains('a Request you cannot see'));
        expect(jsonEncode(result), isNot(contains(private)));
        expect(jsonEncode(result), isNot(contains(title)));
      },
    );

    test(
      'private labels and pairwise review details never enter the evidence page',
      () async {
        const note = 'Confidential evaluation';
        const impact = 0.73125;
        const legacyReason = 'delivered_as_promised';
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_closure
  (beacon_id, epoch, status, opened_at, closes_at, finalized_at)
VALUES (@request, 1, 1, now() - interval '1 day', now(), now())
''',
          {'request': request},
        );
        await harness.oauth.query(
          '''
INSERT INTO public.beacon_closure_result
  (beacon_id, epoch, user_id, outcome, band, helped)
VALUES (@request, 1, @subject, 1, 3, @impact)
''',
          {'request': request, 'subject': subject, 'impact': impact},
        );
        // The separate legacy reason_tags column disappeared in m0203.
        // Carry a legacy review in the ledger's private text and check the
        // complete public shape too, including nested and renamed fields.
        await add(
          3,
          actor,
          beacon: request,
          note: jsonEncode({
            'note': note,
            'value': 5,
            'reasonTags': [legacyReason],
          }),
        );
        final profile = await profilePage();
        final confirmation = jsonRows(profile['events']).single;
        expect(confirmation['kind'], 'outcome_confirmation');
        expect(confirmation['actorUserId'], actor);
        expect(confirmation['beacon'], {'id': request, 'title': _title});

        void expectPublicConfirmation(JsonObject result) {
          final encoded = jsonEncode(result);
          for (final secret in [
            note,
            legacyReason,
            '$impact',
            'Private label',
          ]) {
            expect(encoded, isNot(contains(secret)));
          }
          final event = jsonRows(result['events']).single;
          expect(result, {
            'events': [
              {
                ...confirmation,
                if (event.containsKey('actorVisible')) 'actorVisible': true,
                'beacon': {
                  'id': request,
                  'title': anyOf(_title, readText(_title)),
                },
              },
            ],
            'nextCursor': null,
          });
        }

        final before = await page();
        expectPublicConfirmation(before);
        await add(0, viewer, note: 'Private label');
        final after = await page();
        expectPublicConfirmation(after);
        expect(after, before);
      },
    );

    Future<void> expectEmptyPage({String? person, String tag = _tag}) async {
      final result = await page(person: person, tag: tag);
      expect(result['events'], isEmpty);
      expect(result['nextCursor'], isNull);
    }

    test('a subject outside mutual visibility has an empty page', () async {
      final stranger = await data.createUser('Stranger');
      await add(1, viewer, person: stranger);
      await expectEmptyPage(person: stranger);
    });

    test('blocking a subject hides even the viewer’s own forwards', () async {
      await add(1, viewer, beacon: request);
      await block(subject);
      await expectEmptyPage();
    });

    test('a phantom id never exposes a matching ledger entry', () async {
      final phantom = await data.createPhantom(viewer, 'Offline helper');
      // Ledger subjects must reference public.user. Give an unrelated user
      // the same text id in the other namespace so an unguarded lookup by
      // person_id would actually return the forward.
      await harness.oauth.query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        "VALUES (@id, 'Unrelated user', @key)",
        {'id': phantom, 'key': pgTestPublicKey('phantomEvidence', 1)},
      );
      await add(1, viewer, person: phantom, beacon: request);
      await expectEmptyPage(person: phantom);
    });

    test('an unknown tag has an empty page even with ledger entries', () async {
      await add(1, viewer, beacon: request);
      await add(1, viewer, tag: 'unknown_tag');
      await expectEmptyPage(tag: 'unknown_tag');
    });

    group('Private evidence pagination', () {
      Future<void> expectRejectedCursor(String cursor) async {
        final response = await callPeopleReadTool(harness, token, _tool, {
          'person_id': subject,
          'tag': _tag,
          'cursor': cursor,
        });
        expect(response.statusCode, 200, reason: response.body);
        final body = jsonDecode(response.body) as JsonObject;
        final result = body['result'] as JsonObject?;
        if (body['error'] case final JsonObject error) {
          expect(error['code'], -32602, reason: response.body);
          expect(error['message'], isNot('Unknown tool'));
        } else {
          expect(result?['isError'], isTrue, reason: response.body);
        }
        final structured = result?['structuredContent'] as JsonObject?;
        expect(structured?.containsKey('events'), isNot(isTrue));
      }

      for (final tied in [false, true]) {
        test(
          tied
              ? 'pages timestamp ties exactly once without revealing the boundary row'
              : 'pages same-day confirmations without revealing or accepting a readable position',
          () async {
            final day = DateTime.utc(
              occurredAt.year,
              occurredAt.month,
              occurredAt.day - 4,
            );
            final noon = day.add(const Duration(hours: 12));
            final ids = <String>[];
            for (var i = 0; i < 21; i++) {
              final id = await data.createRequest(viewer, 'Delivery $i');
              await add(
                3,
                actor,
                beacon: id,
                at: tied
                    ? noon.add(const Duration(microseconds: 123456))
                    : noon.subtract(Duration(minutes: i)),
              );
              ids.add(id);
            }

            final first = await page();
            final firstEvents = jsonRows(first['events']);
            expect(firstEvents, hasLength(20));
            expect(first['nextCursor'], isNotEmpty);
            final cursor = first['nextCursor']! as String;
            final second = await page(cursor: cursor);
            final secondEvents = jsonRows(second['events']);
            expect(secondEvents, hasLength(1));
            expect(second['nextCursor'], isNull);
            final events = [...firstEvents, ...secondEvents];
            final returned = events
                .map((e) => (e['beacon']! as JsonObject)['id']! as String)
                .toList();
            expect(returned, tied ? unorderedEquals(ids) : orderedEquals(ids));
            expect(
              events.map((e) => e['occurredAt']),
              everyElement(day.toIso8601String()),
            );

            final rows = await harness.oauth.query(
              '''
SELECT id, created_at FROM public.person_capability_event
WHERE subject_user_id = @subject AND tag_slug = @tag AND beacon_id = @request
''',
              {'subject': subject, 'tag': _tag, 'request': returned[19]},
            );
            final (:id, :at) = switch (rows.single) {
              [final String id, final DateTime at] => (id: id, at: at.toUtc()),
              _ => fail('Expected a ledger row with an ID and timestamp'),
            };
            if (!tied) {
              final readable = base64Url.encode(
                utf8.encode(jsonEncode([at.toIso8601String(), id])),
              );
              await expectRejectedCursor(readable);
              await expectRejectedCursor('$readable.sig');
            }
            expectOpaqueTagEvidenceCursor(
              cursor: cursor,
              encodedPayload: cursor.split('.').first,
              occurredAt: at,
              ledgerId: id,
            );
          },
        );
      }
    });

    test(
      'pages 21 forwards exactly once in GraphQL order and rejects altered cursors',
      () async {
        for (var i = 0; i < 21; i++) {
          await add(1, actor, beacon: request);
        }
        final first = await page();
        final firstEvents = jsonRows(first['events']);
        expect(firstEvents, hasLength(20));
        expect(first['nextCursor'], isA<String>());
        final cursor = first['nextCursor']! as String;
        expect(cursor, isNotEmpty);
        final second = await page(cursor: cursor);
        final lastEvents = jsonRows(second['events']);
        expect(lastEvents, hasLength(1));
        expect(second['nextCursor'], isNull);
        // Neither API exposes event ids. These forwards have unique UTC days.
        final all = [...firstEvents, ...lastEvents];
        expect(all.map((e) => e['occurredAt']).toSet(), hasLength(21));
        final profile = await profilePage();
        final rest = await profilePage(
          cursor: profile['nextCursor']! as String,
        );
        expect(
          firstEvents.map(_profileFields),
          equals(jsonRows(profile['events'])),
        );
        expect(
          lastEvents.map(_profileFields),
          equals(jsonRows(rest['events'])),
        );
        expect(rest['nextCursor'], isNull);

        final altered = cursor.replaceRange(
          0,
          1,
          cursor.startsWith('A') ? 'B' : 'A',
        );
        for (final invalid in ['not-a-cursor!', altered]) {
          final response = await callPeopleReadTool(harness, token, _tool, {
            'person_id': subject,
            'tag': _tag,
            'cursor': invalid,
          });
          expect(response.statusCode, 200, reason: response.body);
          final body = jsonDecode(response.body) as JsonObject;
          if (body['error'] case final JsonObject error) {
            expect(error['code'], -32602);
            expect(error['message'], isNot('Unknown tool'));
          } else {
            final result = body['result']! as JsonObject;
            expect(result['isError'], isTrue, reason: response.body);
            expect(
              result['structuredContent'],
              isNot(containsPair('events', anything)),
            );
          }
        }
      },
    );
  });
});

// MCP may wrap a user-authored title in its untrusted-text envelope. Compare
// the title itself, not transport metadata or the MCP-only fallback wording.
JsonObject _profileFields(JsonObject event) {
  const fields = [
    'kind',
    'actorUserId',
    'occurredAt',
    'beaconVisible',
    'role',
    'tier',
  ];
  expect(event.keys, containsAll([...fields, 'beacon']));
  final beacon = event['beacon'] as JsonObject?;
  return {
    for (final key in fields) key: event[key],
    'beacon': beacon == null
        ? null
        : {
            'id': beacon['id'],
            'title': switch (beacon['title']) {
              final JsonObject envelope => envelope['text'],
              final title => title,
            },
          },
  };
}
