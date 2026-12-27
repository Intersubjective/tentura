/// The compiled server when the active index belongs to another model version
/// than its own, as after a rollback of the model.
///
/// `scripts/statement_search/runtime_ci.sh` compiles the server and runs this
/// file. The name keeps it out of every ordinary test selection. The encoder is
/// `crashing_encoder.c`, so no model is needed.
@Tags(['pg', 'multi-connection', 'toolchain'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/disposable_pg_target.dart';
import '../support/field_search_api.dart';
import '../support/search_index_maintenance.dart';
import '../support/statement_visibility_fixture.dart' show a, b;
import 'crash_recovery_fixture.dart';

/// The server compiles its own version in, so the other one is simulated in
/// the database.
const _other = (encoder: 'another-model-v2', background: 'nl-en-ru-v1');

const _word = 'Repainted';

void main() {
  late CrashRecoveryFixture f;

  setUpAll(() async {
    final build = await Directory.systemTemp.createTemp('rollback_build_');
    addTearDown(() => build.delete(recursive: true));
    final session = await setUpDisposablePgWriter(
      target: CrashRecoveryFixture.newTarget('model_rollback_aot'),
      createPgmer2Extension: true,
    );
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    f = await CrashRecoveryFixture.prepare(
      session,
      server: [Platform.environment['TENTURA_CRASH_SMOKE_SERVER']!],
      command: const [],
      library: buildCrashingEncoder(build),
    );
    addTearDown(f.people.db.close);
    await installEmptyMeritRankScores(f.db);
  });

  setUp(() => f.reset());

  Future<Map<IndexSource, List<int>>> vectorsOf(
    IndexGeneration version,
  ) async => {
    for (final vector in await f.index.current())
      if (vector.key.$1 == version) vector.key.$2: vector.bytes,
  };

  /// What an installation with the other model leaves behind.
  Future<void> activateOther() async {
    await f.index.stage(_other);
    while (await f.index.backfill(100) > 0) {}
    for (final (version, source) in (await f.index.jobs()).keys.toList()) {
      if (version != _other) continue;
      expect(
        await f.index.complete(_other, source, Embedding.of(_other, source)),
        isTrue,
      );
    }
    expect(await f.index.activate(_other), isTrue);
  }

  test(
    'AOT server returns to its own model version by encoding only what '
    'changed meanwhile, and finds the changes by keyword before that',
    () async {
      for (final person in [a, b]) {
        await f.people.trust(owner, person);
      }
      final edited = await f.request('Lend a ladder');
      final unchanged = [
        await f.request('Plant an orchard'),
        await f.statement('Repairs bicycles'),
        await f.post('Bakes sourdough'),
      ];
      final first = await f.startReady();
      await soon(
        () async => (await vectorsOf(generation)).length == 4,
        'The first index never became active.\n${first.output}',
      );
      final before = await vectorsOf(generation);
      first.process.kill(ProcessSignal.sigkill);
      await first.ended;

      await activateOther();
      expect(await vectorsOf(_other), hasLength(4));
      expect(await vectorsOf(generation), isEmpty);
      final request = await f.editRequest(edited, '$_word the fence');
      final statement = await f.statement('$_word a mural');
      final seen = f.events.length;

      f.hold(_word);
      // A query waits behind the held passage, so it needs a deadline.
      final server = await f.start(settings: shortDeadline);
      await f.awaitAttempt(_word, server);
      expect(await vectorsOf(generation), isEmpty, reason: 'not caught up yet');
      final answer =
          (await f.query(
                server,
                webWorkers.first,
                '{ fieldSearch(query: "$_word", context: "") '
                '{ people { quote { statementId } } requests { id } } }',
              ))['fieldSearch']!
              as Map<String, Object?>;
      expect(answer, {
        'people': [
          {
            'quote': {'statementId': statement.id},
          },
        ],
        'requests': [
          {'id': request.id},
        ],
      });
      expect(await vectorsOf(generation), isEmpty, reason: 'still held');

      f.release();
      await soon(
        () async => (await vectorsOf(generation)).isNotEmpty,
        'The own version never became active again.\n${server.output}',
      );
      final after = await vectorsOf(generation);
      expect(after.keys, unorderedEquals([...unchanged, request, statement]));
      for (final source in unchanged) {
        expect(after[source], before[source], reason: '$source');
      }
      expect(
        [
          for (final event in f.events.skip(seen))
            if (event.name == 'start' && event.kind == passage) ...event.texts,
        ],
        unorderedEquals([
          contains('$_word the fence'),
          contains('$_word a mural'),
        ]),
      );
    },
  );
}
