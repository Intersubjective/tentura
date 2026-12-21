@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

/// The Request reads name how the viewer relates to each readable Request,
/// including Requests read through stewardship, a pending help offer or the
/// Request hierarchy.
Future<void> main() => McpPgFixture.register('people_read', (fixture) {
  group('Request relation', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String viewer;
    late String author;
    late String token;

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      viewer = await data.createUser('Garden volunteer');
      author = await data.createUser('Neighbourhood organizer');
      token = await data.token(viewer);
    });

    Future<String> request(String title, {String? parent}) async {
      final id = generateId('B');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status,
  is_discoverable, published_at, parent_beacon_id)
VALUES (@id, @author, @title, '', 0, 0, false, now(), @parent)
''',
        {'id': id, 'author': author, 'title': title, 'parent': parent},
      );
      return id;
    }

    Future<Map<Object?, Object?>> relations(
      String tool,
      JsonObject args,
    ) async {
      final output = readToolOutput(
        await callPeopleReadTool(harness, token, tool, args),
      );
      return {
        for (final row in jsonRows(output['items'])) row['id']: row['relation'],
      };
    }

    test('each way of reading a Request is named in list and search, and '
        'search filters by it', () async {
      final stewarded = await request('Mend the orchard gate');
      await harness.oauth.query(
        'INSERT INTO public.beacon_steward (beacon_id, user_id) '
        'VALUES (@id, @viewer)',
        {'id': stewarded, 'viewer': viewer},
      );

      // The pending offer is the viewer's only relation once the share that
      // let them offer is retired.
      final offered = await request('Sort the seed library');
      await harness.oauth.query(
        'INSERT INTO public.beacon_forward_edge '
        '(beacon_id, sender_id, recipient_id) VALUES (@id, @author, @viewer)',
        {'id': offered, 'author': author, 'viewer': viewer},
      );
      await getIt<HelpOfferCase>().offerHelp(
        beaconId: offered,
        userId: viewer,
        message: 'I can label packets.',
      );
      await harness.oauth.query(
        'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
        'WHERE beacon_id = @id AND recipient_id = @viewer',
        {'id': offered, 'viewer': viewer},
      );

      final parent = await request('Community allotment');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @viewer, @role, @access)
''',
        {
          'id': parent,
          'viewer': viewer,
          'role': BeaconParticipantRoleBits.helper,
          'access': RoomAccessBits.admitted,
        },
      );
      final child = await request('Water the pumpkin beds', parent: parent);
      // Not readable at all: no relation, so it is listed nowhere.
      await request('Private allotment plan');

      const expected = {
        'steward': 'stewarded',
        'offered': 'offered',
        'helper': 'parent',
        'context': 'child',
      };
      final ids = {
        'stewarded': stewarded,
        'offered': offered,
        'parent': parent,
        'child': child,
      };
      final named = {
        for (final MapEntry(key: relation, value: label) in expected.entries)
          ids[label]: relation,
      };
      expect(await relations('tentura_requests_list', const {}), named);
      for (final relation in ['steward', 'offered', 'context']) {
        expect(
          await relations('tentura_request_search', {'relation': relation}),
          {ids[expected[relation]]: relation},
          reason: relation,
        );
      }
    });
  });
});
