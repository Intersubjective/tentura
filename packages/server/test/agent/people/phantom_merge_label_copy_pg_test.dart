@Tags(['pg', 'multi-connection'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Variable, driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:tentura_root/domain/capability/capability_slugs.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/capability_cell_repository.dart';
import 'package:tentura_server/domain/capability/capability_event_source.dart';
import 'package:tentura_server/domain/capability/capability_event_visibility.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/lock_step_hook_contract.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';
import '../../support/session_database_di_harness.dart';

const _owner = 'U000000000051';
const _user = 'U000000000052';
const _pair = "observer_user_id = '$_owner' AND subject_user_id = '$_user'";
const _seedKey =
    "hashtextextended('cap:seed:$_owner' || chr(31) || '$_user', 4242)";

typedef _Job = ({String state, int attempts});
typedef _Label = ({String id, String slug, bool deleted});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_MERGE_LABEL_COPY_TEST_DB',
    defaultNamePrefix: 'tentura_test_merge_labels',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Private capability labels on linked accounts', () {
    late Connection db;
    late _SeedBarrier hook;
    late PhantomMergeCase merges;
    late PhantomCase phantoms;
    late List<String> jobTables;

    setUpAll(() async {
      final warning = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(
        () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = warning,
      );
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      db = session.writer;
      await enforceOwnerScope(session);
      addTearDown(resetLockStepGraph);
      hook = _SeedBarrier(db);
      getIt
        ..registerSingleton<LockStepHook>(hook)
        ..registerSingleton<PhantomMergeWakePort>(
          const PhantomMergeWakePort.disabled(),
        );
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      expect(resolveLockStepHook(), same(hook));
      merges = getIt<PhantomMergeCase>();
      phantoms = getIt<PhantomCase>();

      // Observe durable leases by their merge key, without prescribing a
      // particular queue name or assuming the invitation queue was extended.
      final tables = await db.execute('''
SELECT quote_ident(table_name) FROM information_schema.columns
WHERE table_schema = 'public' AND column_name IN ('merge_id', 'state', 'attempts')
GROUP BY table_name HAVING count(*) = 3
''');
      jobTables = [for (final row in tables) row.single! as String];
    });

    setUp(() async {
      await db.execute(
        'TRUNCATE public."user", public.attention_occurrence CASCADE',
      );
      for (final (index, id) in [_owner, _user].indexed) {
        await db.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('merge-labels', index + 1),
          },
        );
      }
      await db.executeWithOwnerScopes(
        [_owner],
        '''
INSERT INTO public.vote_user (subject, object, amount) VALUES ('$_owner', '$_user', 1)
''',
      );
    });

    Future<String> create(List<String> labels, {String name = 'Rosa'}) async {
      final id = await phantoms.create(ownerId: _owner, name: name);
      for (final slug in labels) {
        await db.executeWithOwnerScopes(
          [_owner],
          Sql.named(
            'INSERT INTO public.phantom_capability_label(owner_id,phantom_id,tag_slug) VALUES (@owner,@phantom,@slug)',
          ),
          parameters: {'owner': _owner, 'phantom': id, 'slug': slug},
        );
      }
      return id;
    }

    Future<String> merge(String phantom) async {
      final result = await merges.merge(
        ownerId: _owner,
        phantomId: phantom,
        userId: _user,
      );
      expect(result, isA<PhantomMerged>());
      return (result as PhantomMerged).mergeId;
    }

    Future<void> unmerge(String phantom, String id) async {
      expect(
        await merges.unmerge(ownerId: _owner, phantomId: phantom, mergeId: id),
        isTrue,
      );
    }

    Future<void> runDue([int hour = 1]) {
      final now = DateTime.now().toUtc().add(Duration(hours: hour));
      return merges.runDue(leaseOwner: 'copy-$hour', clock: () => now);
    }

    Future<List<_Label>> history() async {
      final rows = await db.execute('''
SELECT id, tag_slug, deleted_at IS NOT NULL FROM public.person_capability_event
WHERE $_pair AND source_type = ${CapabilityEventSource.privateLabel.dbValue}
  AND visibility = ${CapabilityEventVisibility.private.dbValue} AND NOT is_negative
''');
      return [
        for (final row in rows)
          (
            id: row[0]! as String,
            slug: row[1]! as String,
            deleted: row[2]! as bool,
          ),
      ];
    }

    Future<List<String>> seeds() async {
      final rows = await db.execute('''
SELECT tag_slug FROM public.capability_evidence_edge WHERE $_pair AND s_seed > 0
''');
      return [for (final row in rows) row.single! as String];
    }

    // Model edits by an older client without relying on a live seed API.
    Future<void> seedHistory(List<String> labels) async {
      final existing = await history();
      final active = {
        for (final row in existing)
          if (!row.deleted) row.slug: row.id,
      };
      for (final slug in active.keys.where((s) => !labels.contains(s))) {
        await db.execute(
          Sql.named(
            'UPDATE person_capability_event SET deleted_at=now() WHERE id=@id',
          ),
          parameters: {'id': active[slug]},
        );
      }
      for (final slug in labels.where((s) => !active.containsKey(s))) {
        await db.execute(
          Sql.named(
            "INSERT INTO person_capability_event(id,observer_user_id,subject_user_id,source_type,tag_slug) VALUES (@id,'$_owner','$_user',0,@slug)",
          ),
          parameters: {'id': 'old-${existing.length}-$slug', 'slug': slug},
        );
      }
      // Older writes also materialized the seed. A new claim must not do it.
      final cells = CapabilityCellRepository(getIt<TenturaDb>());
      for (final slug in {...active.keys, ...labels}) {
        await cells.rebuildCell(
          CellRef(observerUserId: _owner, subjectUserId: _user, tagSlug: slug),
        );
      }
      expect(await seeds(), unorderedEquals(labels));
    }

    Future<void> expectActive(List<String> labels) async {
      final rows = await history();
      expect(
        [
          for (final row in rows)
            if (!row.deleted) row.slug,
        ],
        unorderedEquals(labels),
        reason: 'Active private labels from $_owner on $_user',
      );
    }

    Future<List<_Job>> jobs(String id) async {
      final result = <_Job>[];
      // The ambient transaction matters when observing an uncommitted merge.
      for (final table in jobTables) {
        final rows = await getIt<TenturaDb>()
            .customSelect(
              'SELECT state, attempts FROM public.$table WHERE merge_id = \$1',
              variables: [Variable.withString(id)],
            )
            .get();
        for (final row in rows) {
          result.add((
            state: row.read<String>('state'),
            attempts: row.read<int>('attempts'),
          ));
        }
      }
      return result;
    }

    Future<List<String>> undo(String id, {bool allowCascade = false}) async {
      final rows = await db.execute(
        Sql.named('SELECT undo::text FROM public.phantom_merge WHERE id = @id'),
        parameters: {'id': id},
      );
      if (allowCascade && rows.isEmpty) return [];
      // The undo format may store slug -> event id or a list of entries.
      // Keep occurrences (not a set) so repeated copies are visible.
      final slugs = <String>[];
      jsonDecode(
        rows.single.single! as String,
        reviver: (key, value) {
          for (final item in [key, value]) {
            if (item is String && kCapabilitySlugRank.containsKey(item)) {
              slugs.add(item);
            }
          }
          return value;
        },
      );
      return slugs;
    }

    // A link recorded by an older worker can still be undone. Construct the
    // historical record explicitly rather than asking a new claim to copy it.
    Future<void> oldCopy(String id, List<String> slugs) async {
      expect(await undo(id), isEmpty);
      final existing = await history();
      await seedHistory([
        ...existing.where((r) => !r.deleted).map((r) => r.slug),
        ...slugs,
      ]);
      final labels = {
        for (final row in await history())
          if (slugs.contains(row.slug)) row.slug: row.id,
      };
      await db.executeWithOwnerScopes(
        [_owner],
        Sql.named(
          "UPDATE public.phantom_merge SET undo=jsonb_set(undo,'{copiedLabels}',@labels::jsonb) WHERE id=@id",
        ),
        parameters: {'labels': jsonEncode(labels), 'id': id},
      );
      expect(await undo(id), unorderedEquals(slugs));
    }

    test(
      'linking creates neither a private label nor a routing seed after commit',
      () async {
        final phantom = await create(['translation']);
        await merge(phantom);
        expect(await history(), isEmpty);
        expect(await seeds(), isEmpty);
        await runDue();
        expect(await history(), isEmpty);
        expect(await seeds(), isEmpty);
      },
    );

    test(
      'claim preserves unrelated labels without putting slugs in undo',
      () async {
        await seedHistory(['transport', 'tools']);
        final id = await merge(await create(['tools', 'translation']));
        await runDue();
        await expectActive(['transport', 'tools']);
        expect(await undo(id), isEmpty);
      },
    );

    test(
      'unlinking retires the copied event but preserves earlier and later owner labels',
      () async {
        await seedHistory(['transport']);
        final phantom = await create(['translation']);
        final id = await merge(phantom);
        await runDue();
        await oldCopy(id, ['translation']);
        await expectActive(['transport', 'translation']);
        final copied = (await history()).singleWhere(
          (r) => r.slug == 'translation',
        );
        await seedHistory(['transport', 'translation', 'writing']);
        await unmerge(phantom, id);
        await expectActive(['transport', 'writing']);
        expect(
          await history(),
          contains((id: copied.id, slug: copied.slug, deleted: true)),
        );
        expect(await seeds(), unorderedEquals(['transport', 'writing']));
      },
    );

    test(
      'two contacts linked to one account create neither shared nor independent labels',
      () async {
        final first = await merge(await create(['translation']));
        final second = await merge(await create(['tools'], name: 'Alina'));
        await runDue();
        expect(await history(), isEmpty);
        expect(await undo(first), isEmpty);
        expect(await undo(second), isEmpty);
      },
    );

    test(
      'a failed completion retries without ever writing events or label undo',
      () async {
        final id = await merge(await create(['translation', 'tools']));
        // Sequence increments survive transaction rollback. Interrupt only
        // the first completion, before it can commit.
        await db.execute('CREATE SEQUENCE job_completions');
        await db.execute(r'''
CREATE FUNCTION interrupt_copy_once() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF nextval('job_completions') = 1 THEN RAISE EXCEPTION 'interrupted copy'; END IF;
  RETURN NEW;
END $$
''');
        await db.execute('''
CREATE TRIGGER interrupt_copy AFTER UPDATE ON public.phantom_merge_label_job
FOR EACH ROW WHEN (NEW.state = 'done') EXECUTE FUNCTION interrupt_copy_once()
''');
        addTearDown(() async {
          await db.execute(
            'DROP TRIGGER interrupt_copy ON public.phantom_merge_label_job',
          );
          await db.execute('DROP FUNCTION interrupt_copy_once()');
          await db.execute('DROP SEQUENCE job_completions');
        });
        await runDue();
        final first = await jobs(id);
        final inserted = await db.execute(
          'SELECT CASE WHEN is_called THEN last_value ELSE 0 END FROM job_completions',
        );
        await runDue(2);
        expect(
          inserted.single.single,
          1,
          reason: 'The first completion must reach the injected interruption',
        );
        expect(first, hasLength(1));
        expect(first.single.state, isNot('done'));
        expect(first.single.attempts, 1);
        expect(await jobs(id), [(state: 'done', attempts: 2)]);
        expect(await history(), isEmpty);
        expect(await undo(id), isEmpty);
      },
    );

    test(
      'unlinking before dispatch completes the pending job without copying',
      () async {
        final phantom = await create(['translation']);
        final id = await merge(phantom);
        await unmerge(phantom, id);
        await runDue();
        expect(await history(), isEmpty);
        expect(await undo(id), isEmpty);
        expect(await jobs(id), [(state: 'done', attempts: 1)]);
      },
    );

    test(
      'one job per merge is visible inside the transaction and disappears on rollback',
      () async {
        final phantom = await create(['tools']);
        final abort = StateError('roll back the owner transaction');
        late String rolledBack;
        late List<_Job> pending;
        await expectLater(
          getIt<OwnerGraphTransactionPort>().run<void>({_owner}, _owner, (
            _,
          ) async {
            rolledBack = await merge(phantom);
            pending = await jobs(rolledBack);
            throw abort;
          }),
          throwsA(same(abort)),
        );
        await runDue();
        expect(await jobs(rolledBack), isEmpty);
        expect(await history(), isEmpty);
        final committed = await merge(phantom);
        expect(pending, [
          (state: 'queued', attempts: 0),
        ], reason: 'The merge itself must enqueue its follow-up');
        expect(await jobs(committed), [(state: 'queued', attempts: 0)]);
        await runDue(2);
        expect(await jobs(committed), [(state: 'done', attempts: 1)]);
        expect(await history(), isEmpty);
      },
    );

    test(
      'claim leaves the original phantom label rows and timestamps intact',
      () async {
        final phantom = await create(['translation', 'tools']);
        Future<List<Map<String, Object?>>> rows() async {
          final result = await db.execute(
            Sql.named('''
SELECT * FROM public.phantom_capability_label WHERE phantom_id = @id ORDER BY tag_slug
'''),
            parameters: {'id': phantom},
          );
          return result.map((r) => r.toColumnMap()).toList();
        }

        final before = await rows();
        expect(before, hasLength(2));
        await merge(phantom);
        await runDue();
        expect(await rows(), before);
        expect(await history(), isEmpty);
      },
    );

    test(
      'an overlapping private label survives unlinking with its original identity',
      () async {
        await seedHistory(['tools']);
        final original = (await history()).single;
        final phantom = await create(['tools', 'translation']);
        final id = await merge(phantom);
        await runDue();
        expect(await history(), [original]);
        expect(await undo(id), isEmpty);
        await unmerge(phantom, id);
        await expectActive(['tools']);
        expect(await history(), contains(original));
      },
    );

    test(
      'claim preserves the complete owner edit made between commit and dispatch',
      () async {
        await seedHistory(['transport']);
        final id = await merge(
          await create(['transport', 'translation', 'tools']),
        );
        await seedHistory(['transport', 'storage']);
        await expectActive(['transport', 'storage']);
        await runDue();
        await expectActive(['transport', 'storage']);
        expect(await undo(id), isEmpty);
      },
    );

    test(
      'deleting the phantom before dispatch finishes the job once without evidence or undo',
      () async {
        final phantom = await create(['translation']);
        final id = await merge(phantom);
        // Normal owner deletion rejects linked entries. Exercise the database
        // cascade, which can remove the merge record along with the phantom.
        final deleted = await db.executeWithOwnerScopes(
          [_owner],
          Sql.named('DELETE FROM public.phantom WHERE id = @id RETURNING id'),
          parameters: {'id': phantom},
        );
        expect(deleted.single.single, phantom);
        await runDue();
        final finished = await jobs(id);
        await runDue(2);
        expect(await history(), isEmpty);
        expect(await seeds(), isEmpty);
        expect(await undo(id, allowCascade: true), isEmpty);
        expect(finished, [(state: 'done', attempts: 1)]);
        expect(await jobs(id), finished);
      },
    );

    test(
      'unlinking racing the worker produces no copied events or tombstones',
      () async {
        await seedHistory(['transport']);
        final phantom = await create(['translation', 'tools']);
        final id = await merge(phantom);
        hook.armed = true;
        final worker = runDue()..ignore();
        Future<void>? unlink;
        try {
          // A no-op worker need not acquire a seed lock. If it does,
          // unlink must still serialize with it.
          final pid = await Future.any<int?>([
            hook.reached.future,
            worker.then<int?>((_) => null),
          ]).timeout(ownerGraphWriteLimit);
          unlink = unmerge(phantom, id)..ignore();
          if (pid != null) await _expectBlockedBy(db, pid, unlink);
        } finally {
          hook.armed = false;
          hook.release.complete();
          await worker.timeout(ownerGraphWriteLimit);
          await unlink?.timeout(ownerGraphWriteLimit);
        }
        expect(await jobs(id), [(state: 'done', attempts: 1)]);
        await expectActive(['transport']);
        expect(
          (await history()).where((r) => r.deleted).map((r) => r.slug),
          isEmpty,
        );
        expect(await seeds(), ['transport']);
      },
    );

    test(
      'unlinking a completed copy waits for the real-user seed pair lock alone',
      () async {
        final phantom = await create(['translation']);
        final id = await merge(phantom);
        await runDue();
        await oldCopy(id, ['translation']);
        await expectActive(['translation']);

        // The worker may also hold the owner graph and merge row locks.
        // Hold only the seed pair here to distinguish these blockers.
        final holder = await db.execute(
          'SELECT pg_backend_pid(), pg_advisory_lock($_seedKey)',
        );
        final unlink = unmerge(phantom, id)..ignore();
        try {
          await _expectBlockedBy(db, holder.single.first! as int, unlink);
        } finally {
          await db.execute('SELECT pg_advisory_unlock($_seedKey)');
          await unlink.timeout(ownerGraphWriteLimit);
        }
        await expectActive([]);
        expect(await seeds(), isEmpty);
      },
    );

    test(
      'unlinking keeps a removed and re-added slug but removes the untouched copy',
      () async {
        final phantom = await create(['translation', 'tools']);
        final id = await merge(phantom);
        await runDue();
        await oldCopy(id, ['translation', 'tools']);
        await expectActive(['translation', 'tools']);
        await seedHistory(['tools']);
        await expectActive(['tools']);
        await seedHistory(['translation', 'tools']);
        final replacement = (await history()).singleWhere(
          (r) => !r.deleted && r.slug == 'translation',
        );
        await unmerge(phantom, id);
        await expectActive(['translation']);
        expect(await history(), contains(replacement));
        expect(await seeds(), ['translation']);
      },
    );
  }, skip: skip);
}

/// Stop at a worker checkpoint only when the actual seed lock is held, not
/// merely when the owner graph or the merge row has been locked.
final class _SeedBarrier implements LockStepHook {
  _SeedBarrier(this.db);
  final Connection db;
  final reached = Completer<int>();
  final release = Completer<void>();
  bool armed = false;

  @override
  Future<void> pause(String point) async {
    if (!armed) return;
    final rows = await db.execute('''
WITH seed AS (SELECT $_seedKey AS key)
SELECT pid FROM pg_locks, seed
WHERE locktype = 'advisory' AND objsubid = 1 AND granted
  AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
  AND classid::bigint = ((key >> 32) & 4294967295)
  AND objid::bigint = (key & 4294967295)
''');
    if (rows.isEmpty) return;
    armed = false;
    reached.complete(rows.single.single! as int);
    await release.future;
  }
}

Future<void> _expectBlockedBy(
  Connection db,
  int pid,
  Future<void> unlink,
) async {
  var completed = false;
  unlink.whenComplete(() => completed = true).ignore();
  final watch = Stopwatch()..start();
  while (!completed && watch.elapsed < kStableStateWait) {
    final blocked = await db.execute('''
SELECT 1 FROM pg_stat_activity WHERE datname = current_database()
  AND $pid = ANY(pg_blocking_pids(pid))
''');
    if (blocked.isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  fail('Unlink must wait for the session holding the seed pair lock');
}
