@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/beacon_room_record.dart';
import 'package:tentura_server/domain/use_case/beacon_room_case.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show PeopleReadPgFixture;
import 'mcp_post_create_request_fixture.dart';

Future<void> main() => lifecycleTests('post_create_request', (fixture) {
  test(
    'a member publishes one Request under the Post with the given content and one notice',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final grown = await circle.caller.grow(circle.id);
      expect(grown.outcomes, isEmpty);
      expect(await circle.children(), [grown.id]);
      final request = await circle.caller.childInApp(grown.id);
      final input = growInput(circle.id);
      expect(request.author.id, circle.caller.id);
      expect(request.parentBeaconId, circle.id);
      expect(request.status, BeaconStatus.open);
      expect(request.publishedAt, isNotNull);
      expect(request.title, input['title']);
      expect(request.description, input['description']);
      expect(request.needs, {'transport', 'physical_help'});
      expect(request.primaryNeedSlug, 'physical_help');
      expect(request.startAt?.toUtc(), DateTime.utc(2027, 3, 6, 9));
      expect(request.endAt?.toUtc(), DateTime.utc(2027, 3, 6, 12));
      expect(await circle.status(), BeaconStatus.open.smallintValue);
      expect(await circle.closedNotices(), isEmpty);
      final notice = (await circle.childNotices()).single;
      expect(notice['child'], grown.id);
      expect(notice['title'], grownTitle);
      expect(notice['invited'], 0);
    },
  );

  test(
    'only selected eligible people get a private pending invitation and join the Discussion when they accept',
    () async {
      final f = fixture();
      final circle = await PostCircle.create(f);
      final mover = await circle.join('Mover');
      final driver = await circle.join('Driver');
      final neighbour = await circle.join('Former neighbour');
      await circle.block(neighbour.id, circle.caller.id);
      final unselected = await circle.join('Carpenter');
      final outsider = await writer(
        f.api,
        await PeopleReadPgFixture(f.api).createUser('Outsider'),
      );
      final votes = await circle.caller.rows('vote_user');

      final grown = await circle.caller.grow(
        circle.id,
        invitees: [
          invitee(mover, 'Bring the straps'),
          invitee(neighbour, 'Sorry about the fence'),
          invitee(driver, 'Your van fits'),
          invitee(outsider),
          invitee(mover, 'Listed twice'),
        ],
      );
      expect(grown.outcomes, [
        (mover.id, 'invited'),
        (neighbour.id, 'blocked'),
        (driver.id, 'invited'),
        (outsider.id, 'notEligible'),
      ]);

      final discussion = getIt<BeaconRoomCase>();
      Future<Object?> room(KnowledgeViewer viewer) => discussion.readDiscussion(
        beaconId: grown.id,
        userId: viewer.id,
        scope: RoomHistoryScope.discussion,
      );
      for (final (person, note) in [
        (mover, 'Bring the straps'),
        (driver, 'Your van fits'),
      ]) {
        final invite = (await person.pendingInvites()).single;
        expect(invite['beaconId'], grown.id);
        expect(invite['beaconTitle'], grownTitle);
        expect(invite['inviterId'], circle.caller.id);
        expect(invite['sourcePostId'], circle.id);
        expect(invite['note'], note);
        expect(await person.canSee(grown.id), isTrue);
        expect(await room(person), isNull, reason: 'Not admitted yet');
      }
      for (final person in [neighbour, unselected, outsider, circle.host]) {
        expect(await person.pendingInvites(), isEmpty);
      }
      expect(
        (await circle.invitations(grown.id)).map((row) => row['invitee_id']),
        unorderedEquals([mover.id, driver.id]),
      );
      // Notes stay between the two people: not in forwards or either room,
      // and nobody but the inviter can list the invitations.
      const history = 'beaconAuthorInvites(beaconId: "%") { inviteeId note }';
      Future<List<JsonObject>> listed(KnowledgeViewer viewer) async => jsonRows(
        await viewer.graph(
          'beaconAuthorInvites',
          history.replaceFirst('%', grown.id),
        ),
      );
      expect(
        (await listed(circle.caller)).map((row) => row['note']),
        unorderedEquals(['Bring the straps', 'Your van fits']),
      );
      for (final person in [mover, driver, unselected, circle.host]) {
        expect(await listed(person), isEmpty);
      }
      for (final table in ['beacon_forward_edge', 'beacon_room_message']) {
        final rows = '${await circle.caller.rows(table)}';
        for (final note in ['Bring the straps', 'Your van fits']) {
          expect(rows, isNot(contains(note)), reason: table);
        }
      }
      expect(await circle.status(), BeaconStatus.open.smallintValue);
      final notice = (await circle.childNotices()).single;
      expect(notice['title'], grownTitle);
      expect(notice['invited'], 2);

      final id = (await mover.pendingInvites()).single['inviteId'];
      await f.api.graphqlSuccess(
        mover.jwt,
        'mutation { beaconAuthorInviteAccept(inviteId: "$id") { status } }',
        'beaconAuthorInviteAccept',
      );
      expect(await room(mover), isNotNull);
      expect(await room(driver), isNull);
      expect(await circle.caller.rows('vote_user'), votes);
    },
  );
}, admission: true);
