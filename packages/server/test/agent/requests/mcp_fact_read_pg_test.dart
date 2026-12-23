@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import 'mcp_fact_fixture.dart';

Future<void> main() => lifecycleTests('fact_reads', (fixture) {
  for (final role in ['Request member', 'Request recipient', 'Post member']) {
    test(
      '$role lists only live facts in app order, including across page boundaries',
      () async {
        final api = fixture().api;
        final post = role == 'Post member';
        final outside = role == 'Request recipient';
        final room = await FactRoom.create(api, post: post);
        final who = await factReader(api, await room.invite(member: !outside));
        final first = await room.pin('First map');
        final hidden = await room.pin('Team notes', visibility: 1);
        final removed = await room.pin('Withdrawn map');
        await room.remove(removed);
        final last = await room.pin('Second map');
        final rows = await room.appList(who);
        final ids = rows.map((r) => r['id']).toList();
        expect(ids, unorderedEquals([first, if (!outside) hidden, last]));
        final seen = <Object?>[];
        String? cursor;
        do {
          final reply = await who.call(factsList, {
            'request_id': room.id,
            'limit': 1,
            'cursor': ?cursor,
          });
          final page = readToolOutput(reply);
          absent(reply.body, [
            removed,
            'Withdrawn map',
            if (outside) ...[hidden, 'Team notes'],
          ]);
          expect(page.keys, unorderedEquals(['items', 'nextCursor']));
          final item = jsonRows(page['items']).single;
          expect(item['visibility'], rows[seen.length]['visibility']);
          if (post || outside) expect(item['visibility'], post ? 1 : 0);
          seen.add(item['id']);
          cursor = page['nextCursor'] as String?;
          expect(seen.length, lessThanOrEqualTo(rows.length));
        } while (cursor != null);
        expect(seen, ids);
      },
    );
  }

  for (final post in [false, true]) {
    test(
      '${post ? 'Post' : 'Request'} draft allows only its author to list and open a copied fact',
      () async {
        final api = fixture().api;
        final source = await FactRoom.create(api);
        final draft = await FactRoom.create(
          api,
          owner: source.author,
          post: post,
          draft: true,
        );
        final fact = await draft.copyIn(await source.pin('Draft map'));
        final author = await factReader(api, draft.author);
        final other = await factReader(api, await source.invite());
        final app = (await draft.appList(author)).single;
        expect(app['originBeaconKind'], 0);
        final list = await author.read(factsList, {'request_id': draft.id});
        expect(jsonRows(list['items']).single['id'], fact);
        expectDetail(await author.read(factGet, target(draft.id, fact)), app);
        for (final tool in [factsList, factGet]) {
          final denied = await other.call(tool, factArgs(tool, draft.id, fact));
          refused(denied);
          absent(denied.body, [draft.id, fact, 'Draft map']);
          expect(
            denied.bodyBytes,
            (await other.call(
              tool,
              factArgs(tool, generateId('B'), fact),
            )).bodyBytes,
          );
        }
      },
    );
  }

  test(
    'detail matches the app snapshot, attachments and latest editor after a correction',
    () async {
      final api = fixture().api;
      final room = await FactRoom.create(api);
      final member = await factReader(api, await room.invite());
      final fact = await room.pin('Original map', files: true);
      final original = (await room.appList(member)).single;
      expect(appFiles(original), hasLength(2));
      expect(original, containsPair('originBeaconKind', null));
      final args = target(room.id, fact);
      final before = await member.call(factGet, args);
      await room.edit(fact, 'Correct map', by: member.id);
      final edited = (await room.appList(member)).single;
      expect(edited['revisionSeq'], 2);
      expect(edited['factText'], 'Correct map');
      expect(edited['lastEditedBy'], member.id);
      final after = await member.call(factGet, args);
      expectDetail(readToolOutput(before), original);
      expectDetail(readToolOutput(after), edited);
    },
  );
});
