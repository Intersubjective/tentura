@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/field_search_api.dart';
import 'disclosure_accounts.dart';
import 'statement_contract_fixture.dart' show repo;

void main() {
  test(
    'cutover rejects conflicting or malformed floors before any writes',
    () async {
      Future<ProcessResult> check(String floor, String override) => Process.run(
        'bash',
        ['scripts/statement_search/rehearsal.sh', '--check-floor'],
        workingDirectory: repo.path,
        environment: {'V05_FLOOR': floor, 'MIN_CLIENT_VERSION': override},
      );
      expect((await check('8.0.1', '8.0.1')).exitCode, 0);
      expect((await check('8.0.1', '7.99.99')).exitCode, 2);
      expect((await check('dev', 'dev')).exitCode, 2);
    },
  );

  late DisclosureAccounts s;
  setUpAll(() async => s = await DisclosureAccounts.start());
  for (final mode in Retrieval.values) {
    test(
      'cutover ${mode.label}: consent, visibility and immediate subject removal in Field and Forward',
      () async {
        await s.reset();
        await s.seed(mode);
        final absent = await s.read();
        s.expectRank(absent);
        await s.approve();
        s.same(absent, await s.read());
        await s.f.trust(c, a);
        s.expectRank(await s.read(), winning: true);
        expect(
          await s.f.call<bool>(b, 'statementRemove', {
            'revisionId': s.best.revisionId,
          }),
          isTrue,
        );
        s.expectRank(await s.read());
        await s.f.refused(c, 'statementProfileDetail', {
          'revisionId': s.best.revisionId,
        });
        await s.f.disconnect(c, a);
        s.sameDiscovery(absent, await s.read());
      },
    );
  }
}
