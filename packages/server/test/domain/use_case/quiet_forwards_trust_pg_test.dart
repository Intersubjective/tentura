@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/quiet_forwards_harness.dart';
import '../../support/quiet_forwards_probe.dart';

/// Quieting somebody's forwards is a private matter of the viewer. It is no
/// trust evidence and publishes nothing, and it does not change what an
/// ordinary engagement records.
Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_QUIET_FORWARDS_TRUST_TEST_DB',
    defaultNamePrefix: 'tentura_test_quiet_trust',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late QuietForwardsHarness app;

  setUpAll(() async => app = await QuietForwardsHarness.start(target));
  setUp(() => app.reset());
  tearDownAll(() => app.stop());

  /// All three stores of trust, whole rows.
  Future<List<Object?>> trust() async => [
    for (final table in [
      'trust_evidence',
      'user_trust_edge',
      'trust_publish_queue',
    ])
      await app.rows(table),
  ];

  Future<void> removals(int times, {int kind = kindRequest}) async {
    for (var i = 0; i < times; i++) {
      await app.remove(await app.forward(kind: kind));
    }
  }

  test('neither misses, a threshold, any answer to the question, a manual '
      'quiet, its end nor an Undo touches trust', () async {
    // Trust that already exists must not be projected again either.
    await app.offerHelp(await app.forward());
    final before = await trust();
    expect(before.first, isNotEmpty);

    await removals(2);
    final last = await app.notForMe(await app.forward());
    expect((await app.state()).offers, hasLength(1));
    expect(await trust(), before);

    await app.undo(last);
    expect((await app.state()).offers, isEmpty);
    expect(await trust(), before);

    await removals(1);
    await app.quiet.accept(quietViewer, (await app.state()).offers.single.id);
    expect((await app.state()).quiets, hasLength(1));
    expect(await trust(), before);

    final change = await app.quiet.quietManually(quietViewer, quietSender);
    expect((await app.state()).quiets, hasLength(2));
    expect(await trust(), before);
    await app.quiet.undoManual(quietViewer, change);
    await app.quiet.showAsUsual(quietViewer, quietSender);
    expect((await app.state()).quiets, isEmpty);
    expect(await trust(), before);

    await removals(3, kind: kindPost);
    await app.quiet.decline(quietViewer, (await app.state()).offers.single.id);
    expect(await trust(), before);

    await app.quietAutomatically(enabled: true);
    await removals(3);
    expect((await app.state()).quiets, hasLength(1));
    expect(await trust(), before);
  });

  /// Trust as somebody would compare it by hand: no generated ids or times.
  Future<List<Object?>> readableTrust([Forwarded? item]) async => [
    for (final sql in [
      '''
SELECT subject_user_id, object_user_id, kind, count,
  beacon_id = '${item?.beacon}', retracted_at IS NULL,
  source_key = 'contact:${item?.edge}:engaged'
FROM public.trust_evidence ORDER BY 1, 2, 3
''',
      '''
SELECT subject, object, round(trust_w::numeric, 4)::text, wall_d,
  round(target_w::numeric, 4)::text
FROM public.user_trust_edge ORDER BY 1, 2
''',
      '''
SELECT subject_user_id, object_user_id
FROM public.trust_publish_queue ORDER BY 1, 2
''',
    ])
      [for (final row in await app.db.execute(sql)) row.toList()],
  ];

  test('the scheduled end of a quiet leaves trust as the same fortnight '
      'without a quiet does', () async {
    // The worker lets old trust fade by itself, so compare two fortnights.
    Future<List<Object?>> fortnight({required bool quiet}) async {
      await app.reset();
      await app.offerHelp(await app.forward());
      await removals(3);
      final offer = (await app.state()).offers.single;
      if (quiet) {
        await app.quiet.accept(quietViewer, offer.id);
      } else {
        await app.quiet.decline(quietViewer, offer.id);
      }
      expect((await app.state()).quiets, hasLength(quiet ? 1 : 0));
      await app.passDays(14);
      await app.runScheduledWork();
      expect((await app.state()).quiets, isEmpty);
      // The worker does it once a day at most, so only in the first of the two.
      await app.db.execute(
        "SELECT public.trust_project_pair('$quietViewer', '$quietSender')",
      );
      return readableTrust();
    }

    final ordinary = await fortnight(quiet: false);
    expect(ordinary.first, isNotEmpty);
    expect(await fortnight(quiet: true), ordinary);
  });

  final engagements = <String, (int, Future<void> Function(Forwarded))>{
    'offering help': (kindRequest, (item) => app.offerHelp(item)),
    'forwarding on': (kindRequest, (item) => app.forwardOn(item)),
    'the first message in a Post': (kindPost, (item) => app.writeInPost(item)),
  };
  for (final MapEntry(key: name, value: (kind, engage))
      in engagements.entries) {
    for (final manual in [false, true]) {
      test('$name during ${manual ? 'a manual' : 'an accepted'} quiet records '
          'the same trust as without a quiet', () async {
        Future<List<Object?>> engaged({required bool quiet}) async {
          await app.reset();
          await removals(3, kind: kind);
          if (quiet && manual) {
            await app.quiet.quietManually(quietViewer, quietSender);
          } else if (quiet) {
            await app.quiet.accept(
              quietViewer,
              (await app.state()).offers.single.id,
            );
          }
          expect((await app.state()).quiets, quiet ? isNotEmpty : isEmpty);
          final item = await app.forward(kind: kind);
          await engage(item);
          return readableTrust(item);
        }

        final ordinary = await engaged(quiet: false);
        expect(ordinary.first, [
          [quietViewer, quietSender, 6, 1, true, true, true],
        ]);
        expect(await engaged(quiet: true), ordinary);
      });
    }
  }
}
