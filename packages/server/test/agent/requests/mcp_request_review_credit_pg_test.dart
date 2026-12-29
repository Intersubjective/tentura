@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/capability/capability_event_source.dart';

import '../mcp/mcp_people_read_pg_fixture.dart' show readText;
import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_credit', (fixture) {
  test(
    'acknowledging needs or offered skills stores no selections for any reviewer',
    () async {
      final r = await Review.open(fixture());
      Future<void> expectNoDrafts() async {
        final rows = await r.f.api.oauth.query(
          '''
SELECT evaluator_id,tag_slug,attribution FROM public.beacon_closure_acknowledgement
WHERE beacon_id=@id AND epoch=@epoch AND subject_id=@subject
''',
          {'id': r.id, 'epoch': r.epoch, 'subject': r.a.id},
        );
        expect(rows, isEmpty);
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
      await expectNoDrafts();
      for (final tags in [
        ['pets'],
        ['repair', 'tools'],
      ]) {
        await r.act('acknowledge', args: {'tags': tags});
        await expectNoDrafts();
      }
      const needs = ['transport', 'storage', 'tools'];
      await r.act('acknowledge', args: {'tags': needs});
      await expectNoDrafts();
      // All four are valid for A individually, including the offered repair.
      await r.act(
        'acknowledge',
        args: {
          'user_id': r.a.id,
          'tags': [...needs, 'repair'],
        },
      );
      await expectNoDrafts();
      await r.act(
        'acknowledge',
        args: {
          'user_id': r.b.id,
          'tags': ['repair'],
        },
      );
      await r.invalid('acknowledge', {}, who: r.a);
      await r.invalid('acknowledge', {
        'tags': ['unknown_tag'],
      });
      await r.act('acknowledge', args: {'tags': []});
      await expectNoDrafts();
    },
  );
  for (final outcome in ['done', 'notDone']) {
    test(
      'finalization creates no profile credit; the helper sees $outcome and the closing story',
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
        expect(await r.credits(r.author), isEmpty);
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
        expect(rows, isEmpty);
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
