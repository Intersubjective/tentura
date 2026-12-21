@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

const _tool = 'tentura_request_state';

/// Request media (tentura_request_state, expand media) is shown only to a
/// viewer who may read the Request at the moment the media is read.
Future<void> main() => McpPgFixture.register('request_media', (fixture) {
  group('Request media visibility', () {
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

    Future<String> image(String request) async {
      final id = const Uuid().v4();
      await harness.oauth.query(
        'INSERT INTO public.image (id, author_id, width, height) '
        'VALUES (@image, @author, 640, 480)',
        {'image': id, 'author': author},
      );
      await harness.oauth.query(
        'INSERT INTO public.beacon_image (beacon_id, image_id, position) '
        'VALUES (@request, @image, 0)',
        {'request': request, 'image': id},
      );
      return id;
    }

    Future<void> steward(String request) => harness.oauth.query(
      'INSERT INTO public.beacon_steward (beacon_id, user_id) '
      'VALUES (@id, @viewer)',
      {'id': request, 'viewer': viewer},
    );

    Future<void> forward(String request) => harness.oauth.query(
      'INSERT INTO public.beacon_forward_edge '
      '(beacon_id, sender_id, recipient_id) VALUES (@id, @author, @viewer)',
      {'id': request, 'author': author, 'viewer': viewer},
    );

    Future<http.Response> readMedia(String request) =>
        callPeopleReadTool(harness, token, _tool, {
          'request_id': request,
          'expand': ['media'],
        });

    Future<List<Object?>> mediaIds(String request) async {
      final output = readToolOutput(await readMedia(request));
      final media = output['media']! as JsonObject;
      return jsonRows(media['items']).map((item) => item['id']).toList();
    }

    group('a viewer who may read the Request sees its media', () {
      test('as its steward', () async {
        final id = await request('Mend the orchard gate');
        final photo = await image(id);
        await steward(id);

        expect(await mediaIds(id), [photo]);
      });

      test('through a pending helper offer', () async {
        final id = await request('Sort the seed library');
        final photo = await image(id);
        // The offer goes through the app path; the share that let the viewer
        // offer is then retired directly (no domain path cancels a share
        // once its recipient has an active offer), so the pending offer is
        // the viewer's only relation.
        await forward(id);
        await getIt<HelpOfferCase>().offerHelp(
          beaconId: id,
          userId: viewer,
          message: 'I can label packets.',
        );
        await harness.oauth.query(
          'UPDATE public.beacon_forward_edge SET cancelled_at = now() '
          'WHERE beacon_id = @id AND recipient_id = @viewer',
          {'id': id, 'viewer': viewer},
        );

        expect(await mediaIds(id), [photo]);
      });

      test('as a child Request readable through its parent', () async {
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
        final photo = await image(child);

        expect(await mediaIds(child), [photo]);
      });
    });

    test('a viewer who cannot read the Request gets no media', () async {
      final id = await request('Private allotment plan');
      await image(id);

      // Refused like any unreadable Request, with no media in the answer.
      final response = await readMedia(id);
      expect(response.body, isNot(contains('"media"')));
      expect(response.body, contains('"error"'), reason: response.body);
    });

    test(
      'a steward removed while the Request is read gets no media',
      () async {
        final id = await request('Mend the orchard fence');
        final photo = await image(id);
        await steward(id);
        // The answer to a Request the viewer was never allowed to read.
        final unreadable = await request("Someone else's fence");
        await image(unreadable);
        final refusal =
            (jsonDecode((await readMedia(unreadable)).body)
                as JsonObject)['error'];
        expect(refusal, isNotNull, reason: 'Setup: unreadable is refused');
        // The stewardship ends between the read of the Request itself and
        // the read of its media, as when the author removes the steward
        // while the agent's call is in flight. beacon_access_reasons is
        // computed only by the Request read, so a wrapper around it ends
        // the stewardship right after that read has passed its visibility
        // check.
        await harness.oauth.query('''
CREATE TABLE public.test_media_revocation (beacon_id text, user_id text)
''');
        await harness.oauth.query(
          'ALTER FUNCTION public.beacon_access_reasons(text, text) '
          'RENAME TO test_beacon_access_reasons_real',
        );
        addTearDown(() async {
          await harness.oauth.query(
            'DROP FUNCTION IF EXISTS public.beacon_access_reasons(text, text)',
          );
          await harness.oauth.query(
            'ALTER FUNCTION public.test_beacon_access_reasons_real(text, text) '
            'RENAME TO beacon_access_reasons',
          );
          await harness.oauth.query(
            'DROP TABLE IF EXISTS public.test_media_revocation',
          );
        });
        await harness.oauth.query(r'''
CREATE FUNCTION public.beacon_access_reasons(p_beacon_id text, p_viewer_id text)
RETURNS integer LANGUAGE plpgsql VOLATILE AS $$
DECLARE
  reasons integer := public.test_beacon_access_reasons_real(
    p_beacon_id, p_viewer_id);
BEGIN
  WITH armed AS (
    DELETE FROM public.test_media_revocation
    WHERE beacon_id = p_beacon_id AND user_id = p_viewer_id
    RETURNING beacon_id, user_id
  )
  DELETE FROM public.beacon_steward bs USING armed
  WHERE bs.beacon_id = armed.beacon_id AND bs.user_id = armed.user_id;
  RETURN reasons;
END $$
''');
        await harness.oauth.query(
          'INSERT INTO public.test_media_revocation VALUES (@id, @viewer)',
          {'id': id, 'viewer': viewer},
        );

        final response = await readMedia(id);
        final stewards = await harness.oauth.query(
          'SELECT count(*)::int FROM public.beacon_steward '
          'WHERE beacon_id = @id AND user_id = @viewer',
          {'id': id, 'viewer': viewer},
        );
        expect(
          stewards.single.single,
          0,
          reason: 'Setup: the stewardship ended during the call',
        );
        // The photo must not reach the viewer in any shape of answer.
        expect(
          response.body,
          isNot(contains(photo)),
          reason: 'Media must be read only while the viewer may read it',
        );
        final body = jsonDecode(response.body) as JsonObject;
        if (body.containsKey('error')) {
          // Refused exactly like a Request the viewer cannot read.
          expect(body['error'], refusal, reason: response.body);
          expect(body.containsKey('result'), isFalse, reason: response.body);
        } else {
          final result = requireResult(response);
          expect(result['isError'], isNot(true), reason: response.body);
          final media = readToolOutput(response)['media']! as JsonObject;
          expect(
            media['items'],
            isEmpty,
            reason: 'Media must be read only while the viewer may read it',
          );
        }
      },
    );
  });
});
