@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_knowledge_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_refusal_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'mcp_admission_pg_fixture.dart';
import 'mcp_participants_fixture.dart';

Future<void> main() async {
  final noHasura = await knowledgeHasuraSkipReason();
  await registerGrantTests('participants_read', (fixture) {
    late AdmissionOffer request;
    late Map<String, String> roles;
    setUp(() async {
      request = await AdmissionOffer.create(fixture());
      // Only forwarded users and the seeded participants can see this open Request.
      await fixture().oauth.query(
        'UPDATE public.beacon SET is_discoverable = false WHERE id = @id',
        {'id': request.id},
      );
      final helper = await request.volunteer('Driver', admit: true);
      await getIt<HelpOfferCase>().setRoleLabel(
        beaconId: request.id,
        actorUserId: request.author,
        offerUserId: helper,
        roleLabel: 'Van driver',
      );
      roles = {
        'author': request.author,
        'steward': await request.steward(),
        'candidate': request.helper,
        'admitted': helper,
      };
    });

    test(
      'an offer alone does not grant the candidate the room participant list',
      () async {
        final viewer = await request.viewer(roles['candidate']!);
        expect(await request.isAdmitted(), isFalse);
        final result = await fixture().graphqlBody(
          viewer.jwt,
          '{ BeaconParticipantList(beaconId: "${request.id}") { userId status roleLabel roomAccess } }',
        );
        // BeaconRoomCase.listParticipants uses room access, not offer visibility.
        expect(
          result['errors'],
          isA<List<Object?>>().having((errors) => errors, 'errors', isNotEmpty),
          reason: '$result',
        );
        expect(
          (result['data'] as JsonObject?)?['BeaconParticipantList'],
          isNull,
        );
        expectHiddenRead(
          await participantRead(viewer, ParticipantAction.members, request.id),
          roles.values,
        );
      },
    );

    for (final (action, query, argument) in [
      (ParticipantAction.offers, 'helpOffersWithCoordination', 'id'),
      (ParticipantAction.mine, 'myHelpOffer', 'id'),
      (ParticipantAction.members, 'BeaconParticipantList', 'beaconId'),
    ]) {
      test(
        '${action.id} shows only the app projection for each Request role',
        () async {
          final projections = <_Projection>[];
          for (final role in roles.keys) {
            if (action == ParticipantAction.members && role == 'candidate') {
              continue;
            }
            final viewer = await request.viewer(roles[role]!);
            final result = await fixture().graphqlBody(
              viewer.jwt,
              '{ $query($argument: "${request.id}") { userId status roleLabel roomAccess } }',
            );
            final response = await participantRead(viewer, action, request.id);
            expect(result['errors'], isNull, reason: '$role: $result');
            final data = result['data']! as JsonObject;
            expect(data, contains(query));
            final value = data[query];
            final app = action == ParticipantAction.mine
                ? <JsonObject>[if (value != null) value as JsonObject]
                : jsonRows(value);
            if (action == ParticipantAction.mine) {
              expect(app.map((row) => row['userId']), [
                if (role == 'candidate' || role == 'admitted') viewer.id,
              ]);
            } else {
              expect(app, contains(containsPair('userId', roles['admitted'])));
            }
            projections.add((
              role: role,
              action: action,
              response: response,
              app: app,
            ));
          }
          _expectProjections(projections);
        },
      );
    }

    test(
      'Hasura offers, admitted helpers and room access agree for all four readers',
      () async {
        final graph = await startKnowledgeHasura(fixture());
        final projections = <_Projection>[];
        for (final role in roles.keys) {
          final viewer = await request.viewer(roles[role]!);
          final id = request.id;
          final app = await graph(
            viewer,
            r'''
query HelpOffersFetch($beaconId: String!) {
  beacon_help_offer(where: {beacon_id: {_eq: $beaconId}}, order_by: {updated_at: desc}) {
    status user { id }
  }
}''',
            variables: {'beaconId': id},
          );
          final offers = jsonRows(app['beacon_help_offer']);
          expect(offers, hasLength(2), reason: role);
          projections.add((
            role: role,
            action: ParticipantAction.fetched,
            response: await participantRead(
              viewer,
              ParticipantAction.fetched,
              id,
            ),
            app: [
              for (final row in offers)
                {
                  'userId': (row['user']! as JsonObject)['id'],
                  'status': row['status'],
                },
            ],
          ));
          final roster = await appRoster(graph, viewer, id);
          projections.add((
            role: role,
            action: ParticipantAction.roster,
            response: await participantRead(
              viewer,
              ParticipantAction.roster,
              id,
            ),
            app: [
              for (final user in roster) {'userId': user},
            ],
          ));
          for (final target in {
            viewer.id,
            request.helper,
            roles['admitted']!,
          }) {
            final access = await appAccess(graph, viewer, id, target);
            projections.add((
              role: '$role reading $target',
              action: ParticipantAction.access,
              response: await participantRead(
                viewer,
                ParticipantAction.access,
                id,
                target: target,
              ),
              app: [
                for (final bits in access) {'roomAccess': bits},
              ],
            ));
          }
        }
        _expectProjections(projections);
      },
      skip: noHasura,
    );

    for (final action in participantReads) {
      test(
        '${action.id} hides IDs and counts identically for a stranger and an unknown Request',
        () async {
          final stranger = await request.viewer(
            await PeopleReadPgFixture(fixture()).createUser('Outsider'),
          );
          final missing = generateId('B');
          final hidden = await participantRead(stranger, action, request.id);
          final unknown = await participantRead(stranger, action, missing);
          for (final response in [hidden, unknown]) {
            expectHiddenRead(response, [
              ...roles.values,
              stranger.id,
              request.id,
              missing,
            ]);
          }
          expect(hidden.bodyBytes, unknown.bodyBytes);
          expect(
            listedMcpToolNames(
              await listMcpTools(fixture().probe, stranger.token),
            ),
            contains(action.tool),
          );
        },
      );
    }
  });
}

// Read all roles on the same Request before comparing the captured responses.
typedef _Projection = ({
  String role,
  ParticipantAction action,
  http.Response response,
  List<JsonObject> app,
});

void _expectProjections(List<_Projection> projections) {
  expect(projections, isNotEmpty);
  for (final (:role, :action, :response, :app) in projections) {
    final rows = participantRows(readToolOutput(response), action);
    expect(rows, hasLength(app.length), reason: '$role: ${action.id}');
    if (app.isEmpty) continue;
    expect(
      [
        for (final row in rows)
          {for (final key in app.first.keys) key: field(row, key)},
      ],
      unorderedEquals(app),
      reason: '$role: ${action.id}',
    );
  }
}

void expectHiddenRead(http.Response response, Iterable<String> ids) {
  final body = jsonDecode(response.body) as JsonObject;
  expectMcpRefusal(response, 'request_unavailable');
  final text = jsonEncode(body);
  for (final id in ids) {
    expect(text, isNot(contains(id)));
  }
  expect(
    text,
    isNot(matches(RegExp('count|total|Van driver', caseSensitive: false))),
  );
}
