@Tags(['pg'])
library;

import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/repository/search_index_repository.dart';
import 'package:tentura_server/data/service/server_session.dart';
import 'package:tentura_server/env.dart';

import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  test('backfill keeps the previous match until all passages commit, '
      'then withdrawal removes the whole revision', () async {
    final encoder = SwitchableEncoder()..ready();
    final search = FieldSearchApi(
      await StatementConsentFixture.provision(register: encoder.register),
    );
    await search.installEmptyScores();
    await search.reset();
    final person = await ForwardSuggestionsApi(search).acquaintance(1);
    const text = 'Paints portraits\nRepairs bicycles';
    final mixed = await search.selfDescription(person, text);
    await search.selfDescription(person, 'Bakes bread');
    await search.embed(mixed.statementId, .85, mean: .6);
    await search.embedRemaining();
    // Replay the migration's enqueue step against old single-vector rows.
    final session = ServerSession(getIt<Env>());
    await session.execute(m0445.statements.last);
    expect(await search.index.jobs(), hasLength(1));
    final run =
        (await session.execute(
              'SELECT public.start_semantic_encoder_run()',
            )).single.single!
            as int;
    addTearDown(() async {
      await session.execute('SELECT public.end_semantic_encoder_run($run)');
    });
    final index = SearchIndexRepository(
      session,
      run,
      retryDelay: Duration.zero,
    );
    final job = (await index.claim())!;
    expect(job.sourceId, mixed.statementId);
    expect(await index.begin(job), isTrue);
    Future<void> check() async =>
        expect(hits(await search.search('flat tire'), peopleGroup), [
          isQuoted(person, 'semantic', isQuote(mixed, by: person, text: text)),
        ]);
    await check();
    final far = Float32List(kEncoderDimension)..[1] = 1;
    final near = Float32List(kEncoderDimension)..[0] = 1;
    expect(
      await index.store(
        job,
        far,
        .5,
        passages: [(vector: Float32List(1), mean: .5)],
      ),
      isFalse,
    );
    await check();
    expect(
      await index.store(
        job,
        far,
        .5,
        passages: [(vector: far, mean: .5), (vector: near, mean: .5)],
      ),
      isTrue,
    );
    expect(await search.index.jobs(), isEmpty);
    // A replay of the now-expired lease cannot remove the new vectors.
    expect(await index.store(job, far, .5), isFalse);
    await check();
    await search.withdraw(mixed, by: person);
    expect(hits(await search.search('flat tire'), peopleGroup), isEmpty);
  });
}
