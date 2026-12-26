@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:fake_async/fake_async.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/domain/port/field_search_repository_port.dart';
import 'package:tentura_server/domain/port/query_encoder_port.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';
import 'package:tentura_server/domain/use_case/field_search_case.dart';
import 'package:tentura_server/env.dart';

import '../support/disposable_pg_target.dart';
import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/hybrid_search_scenarios.dart';
import '../support/search_index_maintenance.dart';
import '../support/statement_consent_fixture.dart';
import '../support/statement_visibility_fixture.dart' show a, b;
import 'crash_recovery_fixture.dart' hide query;

/// Shares no word with [rankedQuery].
const _unrelated = 'Repaired a bicycle';

void main() {
  final encoder = SwitchableEncoder();
  late ForwardSuggestionsApi forward;

  Future<void> provision() async {
    forward = ForwardSuggestionsApi(
      FieldSearchApi(
        await StatementConsentFixture.provision(
          register: encoder.register,
          semanticSearchTimeout: HeldDeadline.duration,
        ),
      ),
    );
    await forward.search.installEmptyScores();
  }

  group('With keywords and vectors,', () {
    setUpAll(provision);

    test('neither operation lets its caller choose how to search', () {
      List<String> arguments(String name) => [
        for (final input
            in queriesAll.singleWhere((field) => field.name == name).inputs)
          input.name,
      ];
      expect(
        arguments('fieldSearch'),
        unorderedEquals(['query', 'context', 'cursor']),
      );
      expect(
        arguments('forwardSuggestions'),
        unorderedEquals(['beaconId', 'query', 'context']),
      );
    });

    group('and a hidden author,', () {
      setUp(() => forward.search.reset());

      Future<ConsentVisibility> connect() async {
        await forward.search.trustAll([
          (subjectId, authorId),
          (subjectId, otherAuthorId),
          (seekerId, subjectId),
          (seekerId, otherAuthorId),
        ]);
        return ExplicitTrustVisibility(forward.f);
      }

      group('in Field search', () {
        registerHiddenAuthorTests(() => forward.search, encoder, connect);
      });
      group('in Forward suggestions', () {
        registerHiddenAuthorSuggestionTests(() => forward, encoder, connect);
      });
    });

    registerHybridSearchTests(
      encoder: encoder,
      api: () => forward,
      connectEveryone: () => forward.search.trustAll(everyPair),
    );
  });

  group('The deadline of the encoder', () {
    for (final operation in SearchOperation.values) {
      /// Asks at time zero. [status] and [encode] take their time from there.
      ({_RecordingRepository repository, SemanticSearchState? Function() state})
      ask({
        required Future<QueryEncoding> Function() encode,
        Duration status = Duration.zero,
      }) {
        // Without a setting: the default is part of the contract.
        final env = Env(environment: Environment.test);
        expect(env.semanticSearchTimeout, const Duration(milliseconds: 500));
        final repository = _RecordingRepository();
        final search = FieldSearchCase(
          repository,
          QueryEncoderPort((_) => encode()),
          _SlowStatus(status),
          env,
        );
        SemanticSearchState? state;
        unawaited(() async {
          state = switch (operation) {
            SearchOperation.field => (await search.search(
              viewerId: seekerId,
              query: rankedQuery,
              context: '',
            )).availability,
            SearchOperation.forward => (await search.recipients(
              viewerId: seekerId,
              beaconId: 'B1',
              query: rankedQuery,
              context: '',
            )).availability,
          };
        }());
        return (repository: repository, state: () => state);
      }

      final vector = [
        1.0,
        for (var i = 1; i < kEmbeddingDimension; i++) 0.0,
      ];
      Future<QueryEncoding> answerAfter(int milliseconds) => Future.delayed(
        Duration(milliseconds: milliseconds),
        () => QueryEncoded(vector),
      );

      test('lets ${operation.label} use an answer after 499 ms', () {
        fakeAsync((async) {
          final asked = ask(encode: () => answerAfter(499));
          async.elapse(const Duration(milliseconds: 499));
          expect(asked.repository.vectors, [vector]);
          expect(asked.state(), SemanticSearchState.ready);
        });
      });

      test('ends the wait of ${operation.label} by 501 ms, not at 499 ms', () {
        fakeAsync((async) {
          final asked = ask(encode: () => Completer<QueryEncoding>().future);
          async.elapse(const Duration(milliseconds: 499));
          expect(asked.repository.vectors, isEmpty);
          async.elapse(const Duration(milliseconds: 2));
          expect(asked.repository.vectors, [null]);
          expect(asked.state(), SemanticSearchState.degraded);
        });
      });

      test('covers the status and the answer together in '
          '${operation.label}', () {
        fakeAsync((async) {
          final asked = ask(
            status: const Duration(milliseconds: 300),
            encode: () => answerAfter(300),
          );
          async.elapse(const Duration(milliseconds: 501));
          expect(asked.repository.vectors, [null]);
          expect(asked.state(), SemanticSearchState.degraded);
        });
      });

      for (final (label, late) in [
        ('answer', () => answerAfter(700)),
        (
          'error',
          () => Future<QueryEncoding>.delayed(
            const Duration(milliseconds: 700),
            () => throw StateError('Too late'),
          ),
        ),
      ]) {
        // An unhandled error would leave the fake zone and fail the test.
        test('leaves a later $label without effect on ${operation.label}', () {
          fakeAsync((async) {
            final asked = ask(encode: late);
            async.elapse(const Duration(seconds: 2));
            expect(asked.repository.vectors, [null]);
            expect(asked.state(), SemanticSearchState.degraded);
          });
        });
      }
    }
  });

  // The server process has a connection pool of its own.
  group('A running server', tags: ['multi-connection'], () {
    late CrashRecoveryFixture f;

    setUpAll(() async {
      final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
      );
      final build = await Directory.systemTemp.createTemp('live_hybrid_');
      addTearDown(() => build.delete(recursive: true));
      final server = await compileKernel(
        'test/statement_search/encoder_server_probe.dart',
        build,
      );
      final library = buildCrashingEncoder(build);
      final session = await setUpDisposablePgWriter(
        target: CrashRecoveryFixture.newTarget('live_hybrid'),
        createPgmer2Extension: true,
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      f = await CrashRecoveryFixture.prepare(
        session,
        server: [Platform.resolvedExecutable, server],
        command: const [],
        library: library,
      );
      addTearDown(f.people.db.close);
      await installEmptyMeritRankScores(f.db);
    });

    test('indexes statements, Requests and Posts and finds them by meaning in '
        'both operations, until it restarts with search by meaning '
        'disabled', () async {
      await f.reset();
      for (final person in [a, b]) {
        await f.people.trust(owner, person);
      }
      final statement = await f.statement(_unrelated);
      final described = await f.request(_unrelated);
      final post = await f.post(_unrelated);
      final own = await f.request('', title: rankedQuery);

      const selection =
          'people { id reason quote { statementId revisionId authorId text '
          'highlights { start end kind } } } availability';
      Future<Json> field(EncoderServer server, String query) async =>
          (await f.query(
                server,
                webWorkers.first,
                '{ fieldSearch(query: "$query", context: "") '
                '{ $selection requests { id reason } posts { id reason } } }',
              ))['fieldSearch']!
              as Json;
      Future<Json> suggest(EncoderServer server, {String? query}) async =>
          (await f.query(
                server,
                webWorkers.last,
                '{ forwardSuggestions(beaconId: "${own.id}", context: ""'
                '${query == null ? '' : ', query: "$query"'}) { $selection } }',
              ))['forwardSuggestions']!
              as Json;
      Matcher quoted(String reason, Matcher highlights) => isQuoted(
        b,
        reason,
        isQuote(
          (statementId: statement.id, revisionId: statement.revision),
          by: a,
          text: _unrelated,
          highlights: highlights,
        ),
      );

      final enabled = await f.start();
      await f.awaitIndexed([statement, described, post, own], enabled);
      await soon(
        () async => (await f.index.current()).length == 4,
        'The complete generation never became active.\n${enabled.output}',
      );
      await enabled.awaitState('ready');
      expect(enabled.mappedFiles, contains('crashing_encoder'));

      const strange = 'telescope';
      final byMeaning = await field(enabled, strange);
      expectAvailability(byMeaning, SemanticSearchState.ready);
      expect(people(byMeaning), [quoted('semantic', isEmpty)]);
      expect(
        hits(byMeaning, requestsGroup),
        unorderedMatches([
          isHit(described.id, 'semantic'),
          isHit(own.id, 'semantic'),
        ]),
      );
      expect(hits(byMeaning, postsGroup), [isHit(post.id, 'semantic')]);
      final suggested = await suggest(enabled);
      expectAvailability(suggested, SemanticSearchState.ready);
      expect(people(suggested), [quoted('semantic', isEmpty)]);

      enabled.process.kill(ProcessSignal.sigkill);
      await enabled.ended;
      final disabled = await f.start(enabled: false);

      final nothing = await field(disabled, strange);
      expectAvailability(nothing, SemanticSearchState.disabled);
      for (final group in searchGroups) {
        expect(hits(nothing, group), isEmpty, reason: group);
      }
      final nobody = await suggest(disabled);
      expectAvailability(nobody, SemanticSearchState.disabled);
      expect(people(nobody), isEmpty);

      const known = 'bicycle';
      final byKeyword = await field(disabled, known);
      expectAvailability(byKeyword, SemanticSearchState.disabled);
      expect(people(byKeyword), [quoted('wholeQuery', isNotEmpty)]);
      expect(hitIds(byKeyword, requestsGroup), [described.id]);
      expect(hitIds(byKeyword, postsGroup), [post.id]);
      final typed = await suggest(disabled, query: known);
      expectAvailability(typed, SemanticSearchState.disabled);
      expect(people(typed), [quoted('wholeQuery', isNotEmpty)]);
      expect(disabled.mappedFiles, isNot(contains('crashing_encoder')));
    });
  });
}

/// Remembers with which query vector each search was made.
final class _RecordingRepository implements FieldSearchRepositoryPort {
  final vectors = <List<double>?>[];

  @override
  Future<FieldSearchMatches> search({
    required String viewerId,
    required String context,
    required String query,
    required List<String> words,
    required int offset,
    required int limit,
    List<double>? queryVector,
  }) async {
    vectors.add(queryVector);
    return emptyFieldSearchMatches;
  }

  @override
  Future<List<FieldSearchPersonMatch>> recipients({
    required String viewerId,
    required String beaconId,
    required String context,
    required String query,
    required List<String> words,
    required int limit,
    List<double>? queryVector,
  }) async {
    vectors.add(queryVector);
    return const [];
  }

  @override
  Future<FieldSearchEmptyReason> emptyReason({
    required String viewerId,
    required String context,
  }) async => FieldSearchEmptyReason.noMatches;
}

/// An encoder that takes its time to say that it is ready.
final class _SlowStatus implements SemanticSearchStatusPort {
  const _SlowStatus(this._delay);

  final Duration _delay;

  @override
  Future<SemanticSearchState> status() async {
    if (_delay > Duration.zero) await Future<void>.delayed(_delay);
    return SemanticSearchState.ready;
  }
}
