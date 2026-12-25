@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';

import '../../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../../agent/requests/mcp_request_lifecycle_fixture.dart';

/// A closed Request a participant has not archived moves to their Archived
/// seven days after closure; their own unarchive exempts it for good.
Future<void> main() async {
  await lifecycleTests('auto_archive', (fixture) {
    Future<String> person(Lifecycle f, String name) =>
        PeopleReadPgFixture(f.api).createUser(name);

    Future<void> offer(
      Lifecycle f,
      String id,
      String userId, {
      int status = 0,
    }) => f.api.oauth.query(
      'INSERT INTO public.beacon_help_offer (beacon_id, user_id, status) '
      'VALUES (@id, @user, @status)',
      {'id': id, 'user': userId, 'status': status},
    );

    Future<List<Object?>> archivedAt(
      Lifecycle f,
      String id,
      String user,
    ) async {
      final rows = await f.api.oauth.query(
        'SELECT archived_at FROM public.beacon_archived '
        'WHERE beacon_id = @id AND user_id = @user',
        {'id': id, 'user': user},
      );
      return [for (final row in rows) row.single];
    }

    test(
      'author and every active helper get it at seven days and not before',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        final waiting = await person(f, 'Unanswered helper');
        await offer(f, id, waiting);

        await f.ageStatusChange(id, '6 days 23 hours');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);

        await f.ageStatusChange(id, '7 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), {f.author.id, helper.id, waiting});
      },
    );

    test(
      'seven days count from closure, not from the start of the final check',
      () async {
        final f = fixture();
        final id = await f.seed();
        // Three helpers, and the review grace has passed, so it can be closed.
        await f.openReview(id, elapsed: true);
        await f.api.oauth.query(
          "UPDATE public.beacon_closure SET opened_at = now() - interval '10 days' "
          'WHERE beacon_id = @id',
          {'id': id},
        );
        await f.apply(
          closeNowTool,
          id,
          fields: {'expected_epoch': await f.epoch(id)},
        );
        expect(
          (await f.data.row(id))['status'],
          BeaconStatus.closed.smallintValue,
        );

        await f.ageStatusChange(id, '6 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), isEmpty);

        await f.ageStatusChange(id, '7 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), contains(f.author.id));
        expect(await f.archivedFor(id), hasLength(4));
      },
    );

    test(
      'a participant who archived and then unarchived it is left alone',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        await f.ageStatusChange(id, '1 day');
        await f.apply(archiveTool, id, caller: helper);
        expect(await f.archivedFor(id), {helper.id});
        await f.ageStatusChange(id, '3 days');
        await f.apply(unarchiveTool, id, caller: helper);
        expect(await f.archivedFor(id), isEmpty);

        await f.ageStatusChange(id, '8 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), {f.author.id});
      },
    );

    test('one participant unarchiving does not affect another', () async {
      final f = fixture();
      final (id, helper) = await f.closedWithHelper();
      await f.ageStatusChange(id, '8 days');
      await f.runTaskWorker();
      expect(await f.archivedFor(id), {f.author.id, helper.id});

      await f.apply(unarchiveTool, id, caller: helper);
      await f.runTaskWorker();
      expect(await f.archivedFor(id), {f.author.id});
    });

    test(
      'a manual archive keeps its own time and still works after a restore',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        await f.ageStatusChange(id, '2 days');
        await f.apply(archiveTool, id, caller: helper);
        await f.api.oauth.query(
          "UPDATE public.beacon_archived SET archived_at = now() - interval '6 days' "
          'WHERE beacon_id = @id',
          {'id': id},
        );
        final manual = await archivedAt(f, id, helper.id);
        expect(manual, hasLength(1));

        await f.ageStatusChange(id, '8 days');
        await f.runTaskWorker();
        expect(await f.archivedFor(id), {f.author.id, helper.id});
        expect(await archivedAt(f, id, helper.id), manual);

        await f.apply(unarchiveTool, id);
        await f.apply(archiveTool, id);
        final again = await archivedAt(f, id, f.author.id);
        expect(again, hasLength(1));
        await f.runTaskWorker();
        expect(await archivedAt(f, id, f.author.id), again);
      },
    );

    test('Requests that are not closed stay where they are', () async {
      final f = fixture();
      final helper = await person(f, 'Active helper');
      final untouched = <BeaconStatus, String>{};
      for (final status in [
        BeaconStatus.open,
        BeaconStatus.needsMoreHelp,
        BeaconStatus.enoughHelp,
        BeaconStatus.reviewOpen,
        BeaconStatus.draft,
        BeaconStatus.cancelled,
        BeaconStatus.deleted,
      ]) {
        final id = await f.data.seed(published: status != BeaconStatus.draft);
        await offer(f, id, helper);
        await f.api.oauth.query(
          'UPDATE public.beacon SET status = @status WHERE id = @id',
          {'id': id, 'status': status.smallintValue},
        );
        await f.ageStatusChange(id, '30 days');
        untouched[status] = id;
      }
      final (closed, closedHelper) = await f.closedWithHelper();
      await f.ageStatusChange(closed, '30 days');

      await f.runTaskWorker();

      expect(await f.archivedFor(closed), {f.author.id, closedHelper.id});
      for (final MapEntry(key: status, value: id) in untouched.entries) {
        expect(await f.archivedFor(id), isEmpty, reason: status.name);
      }
    });

    test('closed Posts are not archived', () async {
      final f = fixture();
      final post = generateId('B');
      final member = await person(f, 'Post member');
      await f.api.oauth.query(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, forward_policy,
   is_discoverable, published_at)
VALUES (@id, @author, '', '', @status, 1, 1, false, now())
''',
        {
          'id': post,
          'author': f.author.id,
          'status': BeaconStatus.closed.smallintValue,
        },
      );
      await f.api.oauth.query(
        'INSERT INTO public.beacon_participant '
        '(beacon_id, user_id, role, room_access) '
        'VALUES (@id, @user, @role, @access)',
        {
          'id': post,
          'user': member,
          'role': BeaconParticipantRoleBits.helper,
          'access': RoomAccessBits.admitted,
        },
      );
      await f.ageStatusChange(post, '30 days');
      final (request, helper) = await f.closedWithHelper();
      await f.ageStatusChange(request, '30 days');

      await f.runTaskWorker();

      expect(await f.archivedFor(request), {f.author.id, helper.id});
      expect(await f.archivedFor(post), isEmpty);
    });

    test(
      'forward recipients and withdrawn helpers get nothing in Archived',
      () async {
        final f = fixture();
        final (id, helper) = await f.closedWithHelper();
        final forwarded = await person(f, 'Forward recipient');
        await f.api.oauth.query(
          'INSERT INTO public.beacon_forward_edge '
          '(beacon_id, sender_id, recipient_id) VALUES (@id, @author, @user)',
          {'id': id, 'author': f.author.id, 'user': forwarded},
        );
        final withdrawn = await person(f, 'Withdrawn helper');
        await offer(f, id, withdrawn, status: 1);
        await f.ageStatusChange(id, '8 days');

        await f.runTaskWorker();

        expect(await f.archivedFor(id), {f.author.id, helper.id});
      },
    );

    test(
      'an archive cleared by a new response to the offer does not exempt it',
      () async {
        final f = fixture();
        final id = await f.seed();
        final helper = await writer(
          f.api,
          (await f.data.admitCommitters(id, count: 1)).single,
        );
        await f.apply(archiveTool, id, caller: helper);
        expect(await f.archivedFor(id), {helper.id});
        await f.api.oauth.query(
          '''
INSERT INTO public.beacon_help_offer_coordination AS c
  (offer_beacon_id, offer_user_id, author_user_id, response_type, updated_at)
VALUES (@id, @helper, @author, 3, now())
ON CONFLICT (offer_beacon_id, offer_user_id) DO UPDATE SET
  response_type = CASE WHEN c.response_type = 3 THEN 0 ELSE 3 END,
  updated_at = now()
''',
          {'id': id, 'helper': helper.id, 'author': f.author.id},
        );
        expect(await f.archivedFor(id), isEmpty);
        await getIt<ClosureCase>().close(authorId: f.author.id, beaconId: id);
        await f.ageStatusChange(id, '7 days');

        await f.runTaskWorker();

        expect(await f.archivedFor(id), {f.author.id, helper.id});
      },
    );
  });
}
