@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';
import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _tool = 'tentura_person_tag_evidence';
const _tag = 'transport';
const _actorName = 'Piano mover';
const _title = 'Move a piano';

Future<void> main() => McpPgFixture.register('person_tag_evidence', (fixture) {
  group('Neither API exposes tag evidence', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String subject;
    late String actor;
    late String request;
    late String token;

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
    });
    test(
      'historical evidence is inaccessible even to a connected reader',
      () async {
        await harness.oauth.query(
          '''
INSERT INTO public.person_capability_event
  (id, subject_user_id, observer_user_id, tag_slug, source_type, beacon_id)
VALUES (@id, @subject, @actor, @tag, 1, @request)
''',
          {
            'id': generateId('CE'),
            'subject': subject,
            'actor': actor,
            'tag': _tag,
            'request': request,
          },
        );
        final jwt = await harness.humanJwt(user: viewer);
        final denied = await harness.graphqlBody(
          jwt,
          '{ capabilityTagEvidence(targetId: "$subject", slug: "$_tag") { events { actorUserId } } }',
        );
        expect(
          denied['errors'],
          contains(
            containsPair(
              'message',
              'Cannot query field "capabilityTagEvidence" on type "Query".',
            ),
          ),
        );
        for (final extra in [
          <String, Object?>{},
          {'include_explanation': true},
          {'cursor': 'not-a-cursor!'},
        ]) {
          final response = await callPeopleReadTool(harness, token, _tool, {
            'person_id': subject,
            'tag': _tag,
            ...extra,
          });
          expectUnknownTool(response);
          expect(response.body, isNot(contains(actor)));
        }
        final profile = readToolOutput(
          await callPeopleReadTool(harness, token, personGetTool, {
            'person_id': subject,
          }),
        );
        expect(profile, containsPair('id', subject));
        expect(profile, isNot(contains('help_tags')));
        expect(profile, isNot(contains('capabilityCues')));
        expect(jsonEncode(profile), isNot(contains(_title)));
      },
    );
  });
}, lastInclusiveVersion: '0436');
