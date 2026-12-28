@Tags(['pg', 'mr', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'package:test/test.dart';

import '../support/field_search_api.dart';
import '../support/statement_consent_fixture.dart';
import 'disclosure_accounts.dart';

void main() {
  late DisclosureAccounts s;
  late ScoreVisibility scores;
  setUpAll(() async => s = await DisclosureAccounts.start(scores: true));
  setUp(() async {
    await s.reset();
    scores = ScoreVisibility(s.f);
    addTearDown(scores.clear);
    await scores.clear();
  });

  Future<void> score({required bool visible}) async {
    if (visible) {
      await scores.show(c, a);
    } else {
      await scores.hide(c, a);
    }
    for (final (table, left, right) in [
      ('vote_user', 'subject', 'object'),
      ('user_block', 'blocker_id', 'blocked_id'),
    ]) {
      expect(
        await s.f.pg.execute(
          "SELECT 1 FROM public.$table WHERE ($left, $right) IN (('$c','$a'),('$a','$c'))",
        ),
        isEmpty,
      );
    }
    await s.api.expectSees(
      c,
      {b, d, if (visible) a},
      hidden: {if (!visible) a},
    );
  }

  for (final mode in Retrieval.values) {
    test(
      'MeritRank visibility changes protect statements and alerts with ${mode.label}',
      () async {
        await s.seed(mode);
        await s.api.expectSees(c, {b, d}, hidden: {a});
        final absent = await s.read();
        s.expectRank(absent);
        await score(visible: true);
        await s.f.disconnect(b, a);
        final withoutSubjectConsent = await s.read();
        await s.f.trust(b, a);
        await score(visible: false);
        // Keep the two authenticated observers online as C gains and loses
        // sight via scores, then B loses and regains A while C sees both.
        final subject = await DisclosureEvents.listen(s.f, b);
        final seeker = await DisclosureEvents.listen(s.f, c);
        final disclosures = <String>[];
        Future<void> checkEvents(String stage, {bool approval = false}) async {
          for (final stream in [subject, seeker]) {
            final batch = await stream.drain();
            if (approval) {
              expect(
                batch,
                isNotEmpty,
                reason: 'approval must reach the live session',
              );
            }
            disclosures.addAll(
              stream
                  .disclosures(s.probe, batch)
                  .map((error) => '$stage: $error'),
            );
          }
          await s.f.expectNoActivity(c);
        }

        await s.approve();
        await checkEvents('approval', approval: true);
        final decisions = await s.decisions();
        final hidden = await s.read();
        s.same(absent, hidden);
        await score(visible: true);
        await checkEvents('score added');
        s.expectRank(await s.read(), winning: true);
        await score(visible: false);
        s.same(absent, await s.read());
        await checkEvents('score removed');
        await score(visible: true);
        await checkEvents('score restored');
        s.expectRank(await s.read(), winning: true);
        await s.f.disconnect(b, a);
        await s.api.expectSees(c, {a, b, d});
        final lost = await s.read();
        s
          ..same(withoutSubjectConsent, lost)
          ..sameDiscovery(hidden, lost)
          ..expectRank(lost);
        await checkEvents('subject lost author');
        await s.f.trust(b, a);
        await checkEvents('subject regained author');
        s.expectRank(await s.read(), winning: true);
        await score(visible: false);
        await s.f.bond(c, a);
        await s.api.expectSees(c, {b, d}, hidden: {a});
        final bonded = await s.read();
        s
          ..sameDiscovery(hidden, bonded)
          ..expectRank(bonded);
        await score(visible: true);
        s.expectRank(await s.read(), winning: true);
        for (final (from, to) in [(c, a), (a, c)]) {
          await s.f.block(from, to);
          final blocked = await s.read();
          s
            ..sameDiscovery(hidden, blocked)
            ..expectRank(blocked);
          await s.f.unblock(from, to);
          s.expectRank(await s.read(), winning: true);
        }
        expect(await s.decisions(), decisions);
        await score(visible: false);
        await s.api.withdraw(s.weak, by: d);
        s.expectRank(await s.read(), alternative: false);
        expect(disclosures, isEmpty);
      },
    );
  }
}
