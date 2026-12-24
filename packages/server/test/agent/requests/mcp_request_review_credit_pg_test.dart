@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/capability/capability_event_source.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show readText;
import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_credit', (fixture) {
  test(
    'needs and offered skills share three slots per helper across reviewers; clearing affects only my selection',
    () async {
      final r = await Review.open(fixture());
      Future<void> drafts(List<String> mine) async {
        final rows = await r.f.api.oauth.query(
          '''
SELECT evaluator_id,tag_slug,attribution FROM public.beacon_closure_acknowledgement
WHERE beacon_id=@id AND epoch=@epoch AND subject_id=@subject
''',
          {'id': r.id, 'epoch': r.epoch, 'subject': r.a.id},
        );
        expect(
          rows.map((row) => row.toList()),
          unorderedEquals([
            for (final tag in mine) [r.author.id, tag, 'named'],
            [r.b.id, 'transport', 'anonymous'],
            [r.b.id, 'storage', 'anonymous'],
          ]),
        );
      }

      await r.act(
        'acknowledge',
        who: r.b,
        args: {
          'tags': ['transport', 'storage'],
          'attribution': 'anonymous',
        },
      );
      await r.act(
        'acknowledge',
        args: {
          'tags': ['transport', 'repair'],
        },
      );
      await drafts(['transport', 'repair']);
      for (final tags in [
        ['pets'],
        ['repair', 'tools'],
      ]) {
        await r.invalid('acknowledge', {'tags': tags});
        await drafts(['transport', 'repair']);
      }
      const needs = ['transport', 'storage', 'tools'];
      await r.act('acknowledge', args: {'tags': needs});
      await drafts(needs);
      // All four are valid for A individually, including the offered repair.
      await r.invalid('acknowledge', {
        'user_id': r.a.id,
        'tags': [...needs, 'repair'],
      });
      await drafts(needs);
      await r.invalid('acknowledge', {
        'user_id': r.b.id,
        'tags': ['repair'],
      });
      await r.invalid('acknowledge', {}, who: r.a);
      await r.act('acknowledge', args: {'tags': []});
      await drafts([]);
    },
  );
  for (final outcome in ['done', 'notDone']) {
    test(
      'only finalized done work earns profile credit; the helper sees $outcome and the closing story',
      () async {
        final r = await Review.open(fixture());
        await r.act('outcome', args: {'outcome': outcome});
        await r.act('story');
        await r.act('acknowledge');
        await r.act(
          'acknowledge',
          who: r.b,
          args: {'attribution': 'anonymous'},
        );
        for (final viewer in [r.author, ...r.helpers]) {
          expect(await r.credits(viewer), isEmpty);
        }
        expect(await r.credits(r.a, aboutMe: true), isEmpty);
        expect(await r.result(r.a), isNull);
        expect(await r.read(r.a), containsPair('result', isNull));
        await r.finish();
        final expected = [if (outcome == 'done') 'transport'];
        expect(await r.credits(r.author), expected);
        expect(await r.credits(r.c), isEmpty);
        final rows = await r.f.api.oauth.query(
          '''
SELECT observer_user_id,tag_slug,attribution FROM public.person_capability_event
WHERE beacon_id=@id AND subject_user_id=@helper AND source_type=@source AND deleted_at IS NULL
''',
          {
            'id': r.id,
            'helper': r.a.id,
            'source': CapabilityEventSource.closeAcknowledgement.dbValue,
          },
        );
        expect(
          rows.map((row) => row.toList()),
          unorderedEquals([
            if (outcome == 'done') ...[
              [r.author.id, 'transport', 'named'],
              [r.b.id, 'transport', 'anonymous'],
            ],
          ]),
        );
        final app = (await r.result(r.a))!;
        expect(app['outcome'], outcome);
        expect(app['story'], story);
        final review = await r.read(r.a);
        expect(review['status'], (await r.state(r.a))['status']);
        final result = review['result']! as JsonObject;
        expect(result['story'], readText(story));
        expect({...result, 'story': story}, app);
      },
    );
  }
});
