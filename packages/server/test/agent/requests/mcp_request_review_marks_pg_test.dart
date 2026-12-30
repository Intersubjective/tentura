@Tags(['pg', 'repo-files'])
library;

import 'package:test/test.dart';

import 'package:tentura_server/domain/trust/trust_evidence_kind.dart';

import 'mcp_request_review_fixture.dart';

Future<void> main() => lifecycleTests('review_marks', (fixture) {
  for (final asAuthor in [true, false]) {
    test(
      '${asAuthor ? 'author' : 'member'} marks stay private and only finalized marks create retractable evidence',
      () async {
        final r = await Review.open(fixture());
        final marker = asAuthor ? r.author : r.a;
        final outsider = await r.f.reader(r.id);
        Future<void> check({required bool on}) async {
          for (final who in [r.author, ...r.helpers]) {
            final expected = [if (who == marker && on) r.b.id];
            expect((await r.state(who))['myMarks'], expected);
            expect((await r.read(who))['myMarks'], expected);
          }
        }

        Future<List<Object?>> evidence() async => [
          for (final row in await r.f.api.oauth.query(
            '''
SELECT retracted_at IS NOT NULL FROM public.trust_evidence
WHERE beacon_id=@id AND closure_epoch=@epoch AND kind=@kind
AND subject_user_id=@marker AND object_user_id=@target
''',
            {
              'id': r.id,
              'epoch': r.epoch,
              'kind': TrustEvidenceKind.marked.code,
              'marker': marker.id,
              'target': r.b.id,
            },
          ))
            row.single,
        ];
        for (final finalCheckEnded in [false, true]) {
          if (finalCheckEnded) await r.finish();
          await r.act('mark', who: marker);
          if (finalCheckEnded) {
            // A second operation for the same mark must reuse its evidence.
            expect(await evidence(), [false]);
            await r.act('mark', who: marker);
          }
          await check(on: true);
          expect(await evidence(), [if (finalCheckEnded) false]);
          for (final bad in [marker, outsider]) {
            await r.invalid('mark', {'user_id': bad.id}, who: marker);
          }
          await r.act('mark', who: marker, args: {'on': false});
          await check(on: false);
          expect(await evidence(), [if (finalCheckEnded) true]);
        }
      },
    );
  }
}, lastInclusiveVersion: '0436');
