@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/repository/search_index_repository.dart';
import 'package:tentura_server/data/service/native_query_encoder.dart';
import 'package:tentura_server/data/service/server_session.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/use_case/search_indexing_case.dart';
import 'package:tentura_server/env.dart';

import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/statement_consent_fixture.dart';

void main() {
  final library = Platform.environment['TENTURA_ENCODER_LIBRARY'];
  final bundle = Platform.environment['TENTURA_ENCODER_DIR'];
  test(
    'Native retrieval from stored revisions through Field and Forward',
    () async {
      const timeout = Duration(seconds: 10);
      final encoder =
          await NativeQueryEncoder.load(
                Env(
                  environment: Environment.test,
                  encoderLibrary: library,
                  encoderDirectory: bundle,
                  semanticSearchTimeout: timeout,
                ),
              )
              as NativeQueryEncoder;
      addTearDown(encoder.close);
      final search = FieldSearchApi(
        await StatementConsentFixture.provision(
          semanticSearchTimeout: timeout,
          register: () => getIt
            ..registerSingleton<QueryEncoderPort>(encoder)
            ..registerSingleton<SemanticSearchStatusPort>(
              SwitchableEncoder()..ready(),
            ),
        ),
      );
      await search.installEmptyScores();
      await search.reset();
      final api = ForwardSuggestionsApi(search);
      final bob = await api.acquaintance(1);
      final carol = await api.acquaintance(2);
      final dave = await api.acquaintance(3);
      const plumbing =
          'Чинит сантехнику, меняет смесители, устраняет течи и прочищает трубы.';
      const bike = 'I repair bicycles, patch inner tubes and adjust brakes.';
      // The last skill is beyond the native tokenizer's 256-token window.
      final solar =
          'I repair cargo bikes and build trailers in Delft.\n'
          '${'Happy to help with practical projects and lend tools to neighbours on weekends.\n' * 18}'
          'I install off-grid solar inverters and batteries.';
      final pipes = await search.selfDescription(bob, plumbing);
      final tubes = await search.selfDescription(bob, bike);
      final batteries = await search.selfDescription(bob, solar);
      const taxes =
          'Helps with Dutch tax returns, forms and letters from the Belastingdienst in Delft.';
      final forms = await search.selfDescription(carol, taxes);
      await search.selfDescription(
        carol,
        'Юрист: проверяю договоры аренды и трудовые контракты.',
      );
      await search.selfDescription(
        dave,
        'I bake sourdough bread and teach beginners how to make a starter.',
      );
      const dutch = 'Fietsreparatie: ik repareer bakfietsen en remmen.';
      final fiets = await search.selfDescription(dave, dutch);
      const title = 'Need help fixing a leaking kitchen sink faucet';
      const description =
          'Water keeps dripping from the tap. Who can help with this repair on Saturday in Delft?';
      final request = await api.request(title: title, description: description);
      final taxRequest = await api.request(
        title: 'Help with Dutch tax forms in Delft',
        description: 'I need help filing my Dutch tax return this year.',
      );
      final session = ServerSession(getIt<Env>());
      final run =
          (await session.execute(
                'SELECT public.start_semantic_encoder_run()',
              )).single.single!
              as int;
      final index = SearchIndexingCase(
        SearchIndexRepository(session, run, retryDelay: Duration.zero),
        encoder,
        onError: (e) => fail('$e'),
      );
      final work = index.run();
      try {
        final deadline = DateTime.now().add(const Duration(minutes: 1));
        while ((await search.index.jobs()).isNotEmpty) {
          if (DateTime.now().isAfter(deadline)) fail('Index did not drain');
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } finally {
        index.stop();
        await work;
        await session.execute('SELECT public.end_semantic_encoder_run($run)');
      }
      final plumbingHit = isQuoted(
        bob,
        'semantic',
        isQuote(pipes, by: bob, text: plumbing),
      );
      final bikeHit = isQuoted(
        bob,
        'semantic',
        isQuote(tubes, by: bob, text: bike),
      );
      final dutchHit = isQuoted(
        dave,
        'semantic',
        isQuote(fiets, by: dave, text: dutch),
      );
      final solarHit = isQuoted(
        bob,
        'semantic',
        isQuote(batteries, by: bob, text: solar),
      );
      final leaking = hits(await search.search('leaky tap'), peopleGroup);
      expect(leaking.first, plumbingHit);
      for (final (q, expected) in [
        ('flat tire', bikeHit),
        ('lekke band', dutchHit),
        ('солнечные панели', solarHit),
        ('ремонт велосипеда и тормозов', bikeHit),
      ]) {
        final found = hits(await search.search(q), peopleGroup);
        expect(found, contains(expected), reason: q);
        expect(found, isNot(contains(isHit(carol, anything))), reason: q);
      }
      final taxHit = isQuoted(
        carol,
        anything,
        isQuote(forms, by: carol, text: taxes),
      );
      expect(hits(await search.search('Dutch tax forms Delft'), peopleGroup), [
        taxHit,
      ]);
      final nonsense = await search.search(
        'quantum teleportation unicorn 9999',
      );
      expect(nonsense['availability'], 'ready');
      for (final group in searchGroups) {
        expect(hits(nonsense, group), isEmpty, reason: group);
      }
      final suggestions = await api.suggest(request);
      expect(suggestions['query'], '$title $description');
      expect(hits(suggestions, peopleGroup), [plumbingHit]);
      expect(
        hits(await api.suggest(taxRequest), peopleGroup),
        [taxHit],
      );
      expect(
        hits(await api.suggest(request, {'query': 'flat tire'}), peopleGroup),
        contains(bikeHit),
      );
    },
    skip: library == null || bundle == null
        ? 'Set TENTURA_ENCODER_LIBRARY and TENTURA_ENCODER_DIR to evaluate the native model.'
        : false,
  );
}
