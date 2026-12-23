@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'mcp_request_reuse_fixture.dart';

Future<void> main() => lifecycleTests('request_reuse_facts', (fixture) {
  test(
    'selected Facts become independent copies and unavailable ones are skipped without being named',
    () async {
      final f = fixture();
      final source = await f.seed();
      final helper = await admitWriter(f, source);
      final owner = f.author.id;
      final public = await pinFact(source, owner, 'Library address');
      final photo = await pinPhotoFact(source, owner, 'Side gate');
      await pinFact(source, owner, 'Not selected');
      final removed = await pinFact(source, owner, 'Removed');
      await unpinFact(source, owner, removed);
      final elsewhere = await pinFact(await f.seed(), owner, 'Other Request');
      final unknown = generateId('F');
      String? body;
      helper.onToolResponse = (_, response) => body = response.body;
      final reused = await helper.reuse(
        source,
        extra: {
          'fact_ids': [photo.id, unknown, public, removed, elsewhere],
        },
      );
      expect(reused.facts, unorderedEquals([public, photo.id]));
      for (final skipped in [unknown, removed, elsewhere]) {
        expect(body, isNot(contains(skipped)));
      }
      final copies = await factSnapshots(f, reused.id);
      expect(
        copies.map((row) => row['origin']),
        unorderedEquals([public, photo.id]),
      );
      final copy = {for (final row in copies) row['origin']: row};
      await expectOwnSnapshot(
        copy[public]!,
        owner: helper.id,
        text: 'Library address',
      );
      await expectOwnSnapshot(
        copy[photo.id]!,
        owner: helper.id,
        text: 'Side gate',
        photo: photo,
      );
      // Facts can only be corrected once the Request is published.
      await helper.publishChild(reused.id);
      for (final (id, seq) in [(public, 1), (photo.id, photo.seq)]) {
        await expectIndependentHistories(
          f,
          from: (place: source, author: owner),
          source: id,
          seq: seq,
          to: (place: reused.id, author: helper.id),
          copy: copy[id]!['id']! as String,
        );
      }
    },
  );

  test(
    'a reader who is not admitted copies a public Fact but not a Discussion-only one',
    () async {
      final f = fixture();
      final source = await f.seed();
      final reader = await f.reader(source);
      final public = await pinFact(source, f.author.id, 'Library address');
      final room = await pinFact(source, f.author.id, 'Gate code', room: true);
      String? body;
      reader.onToolResponse = (_, response) => body = response.body;
      final reused = await reader.reuse(
        source,
        extra: {
          'fact_ids': [room, public],
        },
      );
      expect(reused.facts, [public]);
      expect(body, isNot(contains(room)));
      expect(
        (await factSnapshots(f, reused.id)).map((row) => row['fact_text']),
        ['Library address'],
      );
    },
  );

  test(
    'more than twenty distinct Fact ids refuses the whole draft before copying',
    () async {
      final f = fixture();
      final source = await f.seed();
      final real = await pinFact(source, f.author.id, 'Bring a trolley');
      final before = await workEffects(f);
      expectMcpRefusal(
        await f.author.call(
          reuseTool,
          reuseInput(
            source,
            extra: {
              'fact_ids': [real, for (var i = 0; i < 20; i++) generateId('F')],
            },
          ),
        ),
        'invalid_request',
      );
      expect(await workEffects(f), before);
    },
  );
});
