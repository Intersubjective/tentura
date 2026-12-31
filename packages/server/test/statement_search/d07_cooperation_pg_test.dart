@Tags(['pg', 'multi-connection', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
// Like the authoring contract, bind typed use-case tear-offs in the server VM.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:clock/clock.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/attention_repository.dart';
import 'package:tentura_server/data/repository/statement_review_delivery_repository.dart';
import 'package:tentura_server/domain/attention/attention_models.dart';
import 'package:tentura_server/domain/closure/finalize_reason.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/attention_ack_port.dart';
import 'package:tentura_server/domain/port/attention_clear_port.dart';
import 'package:tentura_server/domain/port/closure_finalizer_port.dart';
import 'package:tentura_server/domain/port/mutating_unit_of_work_port.dart';
import 'package:tentura_server/domain/port/notification_outbox_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/domain/port/statement_review_delivery_port.dart';
import 'package:tentura_server/domain/use_case/attention_channel_delivery_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';

import '../support/deny_direct_grants.dart';
import '../support/pg_wait.dart';
import '../support/statement_visibility_fixture.dart';
import 'review_delivery_fixture.dart'
    show ReviewDeliveryFixture, requestTitle, wording;

const _forwarded = 'Ustatement00E';
const _names = {a: 'Ada', b: 'Boris', c: 'Clara'};
const _images = {
  a: '11400000-0000-4000-8000-000000000001',
  b: '11400000-0000-4000-8000-000000000002',
  c: '11400000-0000-4000-8000-000000000003',
};
// People who may read the Request without having cooperated on it.
const _readerNames = {d: 'Dorothea', _forwarded: 'Emil'};
const _readerImages = {
  d: '11400000-0000-4000-8000-000000000004',
  _forwarded: '11400000-0000-4000-8000-000000000005',
};
const _later = Duration(days: 3);
const _promptLifetime = Duration(days: 30);
const _tick = Duration(microseconds: 1);
const _unknown = '00000000-0000-4000-8000-000000000000';

enum _Hide { disconnect, outgoingBlock, incomingBlock, lostMembership }

enum _Invalid { cancelled, deleted, lostAccess }

enum _Choice { later, dismiss }

Duration _undoWindow() {
  final policy =
      jsonDecode(
            File(
              '../../docs/plans/statement-search/policy.json',
            ).readAsStringSync(),
          )
          as Map<String, Object?>;
  final undo = policy['undo']! as Map<String, Object?>;
  expect(undo['unit'], 'seconds');
  expect(undo['value'], 10);
  return Duration(seconds: undo['value']! as int);
}

// The required calling contract, binding for the implementation in the same way
// as in the authoring suite (d04). A test has to name what it calls, and
// nothing earlier defines these names:
//
// - FeedbackPromptCase in the library below, registered in the production DI
//   graph, with the five methods typed underneath. It is resolved at run time,
//   so a missing command is a failed expectation and not a compile error.
// - cardId is the ID of the card's Activity receipt. `open` returns that
//   receipt as it is now, for the picker.
// - `later` and `dismiss` return an opaque handle for `undo`. The same
//   actionKey is the same request. An Undo that does not apply returns false or
//   throws a domain exception; any other completion means that it applied.
// - An unknown card and somebody else's card get the same answer.
//
// Not part of it: storage, the presentation key and event type of the card, and
// the key names in its payload. The payload has one map per collaborator with
// their ID, name, image ID and one boolean that marks a submission. Any other
// number in it that is not an epoch or a version is taken for a progress count.
const _useCaseLibrary =
    'package:tentura_server/domain/use_case/feedback_prompt_case.dart';
const _useCaseClass = #FeedbackPromptCase;

typedef _Choose =
    Future<String> Function({
      required String accountId,
      required String cardId,
      required String actionKey,
    });

/// Bind the server's DI registration once per device, as for authoring. Only
/// this adapter knows the use-case name; tests call checked function types.
final class _PromptActions {
  static vm.InstanceMirror _resolve() {
    final library = vm
        .currentMirrorSystem()
        .libraries[Uri.parse(_useCaseLibrary)];
    final type = library?.declarations[_useCaseClass] as vm.ClassMirror?;
    if (type == null) fail('No feedback actions registered for Activity');
    return vm.reflect(getIt.get<Object>(type: type.reflectedType as Type));
  }

  late final _case = _resolve();
  T _bind<T extends Function>(Symbol name) {
    expect(
      _case.type.instanceMembers.containsKey(name),
      isTrue,
      reason: 'Missing feedback command $name',
    );
    return _case.getField(name).reflectee as T;
  }

  late final open =
      _bind<
        Future<AttentionReceipt> Function({
          required String accountId,
          required String cardId,
        })
      >(#open);
  late final later = _bind<_Choose>(#later);
  late final dismiss = _bind<_Choose>(#dismiss);
  late final undo =
      _bind<
        Future<Object?> Function({
          required String accountId,
          required String cardId,
          required String actionId,
        })
      >(#undo);
  late final submit =
      _bind<
        Future<StatementReceipt> Function({
          required String accountId,
          required String cardId,
          required String subjectId,
          required String text,
          required String submissionKey,
        })
      >(#submit);
}

// Everything else these accounts can find in Activity. The card is recognized as
// the row that is none of these, so its own kind stays the implementer's choice.
const _otherReceipts = {
  'closure_finalized',
  'closure_cancelled',
  kStatementReviewPresentationKey,
  kStatementResponsePresentationKey,
};

bool _isPrompt(AttentionReceipt item) =>
    item.itemKind == AttentionItemKind.receipt &&
    !_otherReceipts.contains(item.presentationKey);

final class _Device {
  _Device(TenturaDb db) : attention = AttentionRepository(db);
  final AttentionRepository attention;
  final _actions = _PromptActions();

  Future<AttentionFeed> activity(String viewer) => attention.attentionFeed(
    accountId: viewer,
    view: AttentionFeedView.unread,
    surface: AttentionSurface.activity,
  );

  // Activity may show the events of one Request as a group.
  Future<List<AttentionReceipt>> prompts(String viewer) async => [
    for (final item in (await activity(viewer)).page.items)
      ...[item, ...item.eventsPreview].where(_isPrompt),
  ];

  Future<AttentionReceipt> open(String viewer, String id) =>
      _actions.open(accountId: viewer, cardId: id);

  Future<String> choose(String viewer, String id, _Choice choice, String key) {
    final command = switch (choice) {
      _Choice.later => _actions.later,
      _Choice.dismiss => _actions.dismiss,
    };
    return command(accountId: viewer, cardId: id, actionKey: key);
  }

  Future<bool> undo(String viewer, String id, String token) async =>
      await _actions.undo(accountId: viewer, cardId: id, actionId: token) !=
      false;

  // A stale picker selection must be checked by the card action, not by
  // general profile authoring. The card supplies the Request, not the caller.
  Future<StatementReceipt> fromPicker(String card, String peer) =>
      _actions.submit(
        accountId: a,
        cardId: card,
        subjectId: peer,
        text: wording,
        submissionKey: 'picker-$peer',
      );
}

/// Every person shown on the card, wherever the payload keeps them.
List<Map<Object?, Object?>> _people(Object? value) => switch (value) {
  final Map<Object?, Object?> map
      when map.values.any(
            (v) => _names.containsKey(v) || _readerNames.containsKey(v),
          ) &&
          map.values.any((v) => v is bool) =>
    [map],
  final Map<Object?, Object?> map => [...map.values.expand(_people)],
  final List<Object?> list => [...list.expand(_people)],
  _ => const [],
};

/// Both Activity and picker expose the same authorized presentation. Compare
/// every collaborator rather than accepting a matching aggregate alone.
String _checkCard(
  AttentionReceipt card,
  String request,
  List<String> peers, {
  String viewer = a,
  String? id,
  Set<String> submitted = const {},
}) {
  expect(_isPrompt(card), isTrue);
  expect(card.id, id ?? isNotEmpty);
  expect(card.accountId, viewer);
  expect(card.surface, AttentionSurface.activity);
  expect(card.isActiveOptional, isTrue);
  final facts = card.presentationPayload;
  expect(
    {
      card.beaconId,
      ...facts.values,
      ...ReviewDeliveryFixture.linkIds(card.actionUrl),
    },
    contains(request),
  );
  final people = _people([...facts.values]);
  expect(people, hasLength(peers.length), reason: 'Collaborators in $facts');
  for (final peer in peers) {
    final shown = people.where((p) => p.containsValue(peer));
    expect(shown, hasLength(1), reason: '$peer in $facts');
    expect(
      shown.single.values,
      containsAll([_names[peer], _images[peer]]),
    );
    expect(
      shown.single.values.whereType<bool>(),
      [submitted.contains(peer)],
      reason: 'Submission mark of $peer',
    );
  }
  // The rows above are the total and the progress. A stored number must agree,
  // or it would still tell the viewer about somebody who is hidden.
  for (final MapEntry(:key, :value) in facts.entries) {
    if (value is! int || RegExp('epoch|version').hasMatch(key.toLowerCase())) {
      continue;
    }
    expect(
      value,
      isIn([peers.length, submitted.length, peers.length - submitted.length]),
      reason: 'Residual count $key',
    );
  }
  // Search the whole receipt, including its copy, link and actor.
  final everything = '$card ${jsonEncode(facts)}';
  for (final hidden in [
    ..._names.keys.where((p) => p != viewer && !peers.contains(p)),
    ..._readerNames.keys,
  ]) {
    for (final secret in [
      hidden,
      (_names[hidden] ?? _readerNames[hidden])!,
      (_images[hidden] ?? _readerImages[hidden])!,
    ]) {
      expect(everything, isNot(contains(secret)));
    }
  }
  return card.id;
}

void main() {
  late ReviewDeliveryFixture f;
  late _Device phone;
  late _Device web;
  late String request;
  late Set<(String, String)> added;
  late Set<String> storage;
  late Set<String> protected;
  late List<AttentionReceipt> historical;
  var serial = 0;

  Future<void> sql(String statement) => f.pg.execute(statement);
  Future<Object?> scalar(String query) async =>
      (await f.pg.execute(query)).single.single;
  // Include new columns on existing tables in the private storage audit.
  Future<Set<(String, String)>> columns() async => {
    for (final row in await f.pg.execute('''
SELECT t.tablename, c.column_name
FROM pg_tables t JOIN information_schema.columns c
  ON (c.table_schema, c.table_name) = (t.schemaname, t.tablename)
WHERE t.schemaname = 'public'
'''))
      (row[0]! as String, row[1]! as String),
  };

  // Existing tables are compared without columns that this feature adds, such
  // as a delivery mark next to the closure: those are not settlement facts.
  Future<Map<String, Object?>> snapshot(Iterable<String> names) async => {
    for (final table in names)
      table: await scalar('''
SELECT coalesce(jsonb_agg(facts ORDER BY facts), '[]')::text
FROM public."$table" t, LATERAL (
  SELECT to_jsonb(t) - '{${protected.contains(table) ? added.where((c) => c.$1 == table).map((c) => c.$2).join(',') : ''}}'::text[] AS facts
) row
'''),
  };

  Future<void> identify(String person, String name, String image) async {
    await sql('''
INSERT INTO public.image (id, author_id, height, width, hash)
VALUES ('$image', '$person', 48, 64, 'blur489')
''');
    await sql('''
UPDATE public."user" SET image_id = '$image', display_name = '$name'
WHERE id = '$person'
''');
  }

  Future<void> epoch(int number) async {
    await sql('''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$request', $number, 0, now() - interval '3 days', now() + interval '4 days')
''');
    await sql('''
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES ('$request', $number, '$b', true), ('$request', $number, '$c', true)
''');
  }

  Future<void> seedRequest() async {
    request = 'Bcoop${(++serial).toString().padLeft(8, '0')}';
    await sql('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$request', '$a', '$requestTitle', '', ${BeaconKind.request.value},
        ${BeaconStatus.reviewOpen.smallintValue}, false, now())
''');
    await sql('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$request', '$b', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted}),
       ('$request', '$c', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted})
''');
    await epoch(1);
    await sql('''
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$request', '$b', 1), ('$request', '$c', 1)
''');
  }

  Future<void> seed() async {
    await f.reset();
    f.devices.recipients = _names.keys.toSet();
    for (final (left, right) in requiredPairs) {
      await f.trust(left, right);
    }
    for (final person in _names.keys) {
      await identify(person, _names[person]!, _images[person]!);
    }
    await seedRequest();
  }

  // New worker each pass: no cadence gates or in-memory work from the writer.
  Future<TaskWorkerCase> worker() async {
    final instance = await getIt.getAsync<TaskWorkerCase>();
    await getIt.resetLazySingleton<TaskWorkerCase>();
    return instance;
  }

  Future<void> sweep() async => (await worker()).tick();

  final cardsByDefault =
      StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
  tearDownAll(
    () => StatementReviewDeliveryRepository.feedbackPromptCardsEnabled =
        cardsByDefault,
  );
  setUpAll(() async {
    StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
    // Capture every new relation, even if the event, progress and action
    // stores use unrelated names. Leave a real pre-upgrade closed Request.
    final reviews = migrationsForTesting.singleWhere(
      (m) => m.statements.any(
        (s) => s.contains(
          'CREATE UNIQUE INDEX notification_outbox__statement_review',
        ),
      ),
    );
    f = await ReviewDeliveryFixture.provision(
      lastInclusiveVersion: reviews.version,
    );
    final before = await columns();
    // Evaluation data lives with the closure roster, votes and outcomes.
    // Do not include publisher jobs/leases: the worker legitimately drains them.
    protected = before
        .map((col) => col.$1)
        .where(
          (name) =>
              name.startsWith('beacon_closure') ||
              name.startsWith('beacon_evaluation') ||
              name.startsWith('trust_evidence') ||
              name == 'vote_user' ||
              name == 'user_trust_edge',
        )
        .toSet();
    expect(
      protected,
      containsAll([
        'beacon_closure_result',
        'beacon_closure_outcome',
        'beacon_closure_member',
        'trust_evidence',
      ]),
    );
    await seed();
    await sql('''
UPDATE public.beacon SET status = ${BeaconStatus.closed.smallintValue} WHERE id = '$request'
''');
    await sql('''
UPDATE public.beacon_closure SET status = 1, finalized_at = now(), finalize_reason = 1
WHERE beacon_id = '$request'
''');
    await sql('''
INSERT INTO public.beacon_closure_result (beacon_id, epoch, user_id, outcome, band, helped)
VALUES ('$request', 1, '$b', 1, 1, 1), ('$request', 1, '$c', 1, 1, 1)
''');
    await migrateDbSchema(f.pg);
    final after = await columns();
    // Only the retired label ledger leaves the settlement snapshot.
    const retired = 'beacon_closure_acknowledgement';
    expect(protected.remove(retired), isTrue);
    expect(after.map((col) => col.$1), isNot(contains(retired)));
    added = after.difference(before)
      // Not storage of prompts: how a forward was delivered, on a table that
      // Hasura tracks. post_inbox_hasura_pg_test proves that column private.
      ..remove(('beacon_forward_edge', 'quiet_delivery'))
      // Request and Post visuals are readable on the tracked beacon row,
      // not private prompt data. Audit any other new beacon columns as usual.
      ..remove(('beacon', 'hero_icon_id'))
      ..remove(('beacon', 'hero_color_id'));
    storage = added.map((col) => col.$1).toSet();
    phone = _Device(f.primary);
    web = _Device(f.db);
    await sweep();
    historical = await phone.prompts(a);
  });
  setUp(seed);

  Future<void> close([int number = 1]) => getIt<ClosureCase>().closeNow(
    authorId: a,
    beaconId: request,
    expectedEpoch: number,
  );

  /// Finalizes the first epoch again.
  Future<void> replayFinalization() =>
      getIt<MutatingUnitOfWorkPort>().run<void>(
        actorUserId: a,
        action: () async {
          await getIt<ClosureCase>().lockRequest(request);
          await getIt<ClosureFinalizerPort>().finalize(
            beaconId: request,
            epoch: 1,
            reason: FinalizeReason.authorCloseNow,
          );
        },
      );

  Future<void> replay() async {
    await replayFinalization();
    await sweep();
  }

  // The ordinary Request closed notification is unrelated to feedback.
  // Keep it in History but remove its independent dot and unread contribution.
  Future<void> clearClosure([String? beaconId]) => sql('''
UPDATE public.notification_outbox SET seen_at = now(), cleared_at = now(), clear_reason = 'sweep'
WHERE beacon_id = '${beaconId ?? request}' AND presentation_key IN ('closure_finalized', 'closure_cancelled')
''');

  Future<void> finalize([int number = 1]) async {
    await close(number);
    await clearClosure();
    await sweep();
  }

  Future<void> summary(
    _Device device,
    String viewer,
    int count,
  ) async {
    final result = await device.attention.surfaceSummary(accountId: viewer);
    expect(
      result.historySummary.unreadTotal,
      count,
      reason: 'Unread for $viewer',
    );
    expect(result.historySummary.needsYouTotal, 0);
    expect(result.myDeskCount, 0);
    if (count == 0) expect(result.forYouDot, isFalse);
    final feed = await device.activity(viewer);
    expect(feed.summary.unreadTotal, count);
    expect(feed.page.items, hasLength(count));
    expect(await device.prompts(viewer), hasLength(count));
  }

  Future<String> listed({
    _Device? on,
    String viewer = a,
    String? id,
    List<String>? peers,
    Set<String> submitted = const {},
    bool checkSummary = true,
  }) async {
    final device = on ?? phone;
    final cards = await device.prompts(viewer);
    expect(
      cards,
      hasLength(1),
      reason: 'One optional feedback card for $viewer / $request',
    );
    if (checkSummary) await summary(device, viewer, 1);
    return _checkCard(
      cards.single,
      request,
      peers ?? (_names.keys.where((p) => p != viewer).toList()),
      id: id,
      viewer: viewer,
      submitted: submitted,
    );
  }

  Future<void> absent([String viewer = a]) async {
    for (final device in [web, phone]) {
      await summary(device, viewer, 0);
      expect(await device.prompts(viewer), isEmpty);
    }
  }

  Future<String> start() async {
    await finalize();
    return listed();
  }

  Future<StatementReceipt> submit(
    String peer, {
    String text = wording,
    bool linked = true,
  }) => f.author.submit(
    authorId: a,
    subjectId: peer,
    text: text,
    submissionKey: 'feedback-$peer-$linked',
    requestId: linked ? request : null,
  );

  Future<void> rollback(Future<void> Function() action) async {
    final abort = StateError('abort after successful write');
    await expectLater(
      f.primary.withMutatingUser<void>(a, () async {
        await action();
        throw abort;
      }),
      throwsA(same(abort)),
    );
  }

  // Lease both sessions, then hold them inside [first] and [second] until
  // PostgreSQL itself reports both waiting for a table the card may live in.
  // This proves that the work runs on these two connections, also when a
  // worker reaches its repositories through the application graph.
  Future<List<T>> race<T>(
    Future<T> Function() first,
    Future<T> Function() second,
  ) async {
    final ready = Completer<void>();
    final pids = <int>[];
    var finished = 0;
    Future<T> run(Future<T> Function() action) => f.primary
        .withConnectionScope(() async {
          final pid = await f.primary
              .customSelect('SELECT pg_backend_pid() AS pid')
              .getSingle();
          pids.add(pid.read<int>('pid'));
          if (pids.length == 2) ready.complete();
          await ready.future.timeout(kStableStateWait);
          expect(pids.toSet(), hasLength(2));
          return action();
        })
        .whenComplete(() => finished++);
    late final Future<List<T>> running;
    await sql('BEGIN');
    try {
      final tables = {'notification_outbox', ...storage};
      await sql(
        'LOCK TABLE ${tables.map((t) => 'public."$t"').join(', ')} IN ACCESS EXCLUSIVE MODE',
      );
      running = Future.wait([run(first), run(second)])..ignore();
      final waited = Stopwatch()..start();
      while (await scalar(
            "SELECT count(DISTINCT pid)::int FROM pg_locks WHERE NOT granted AND pid = ANY('{${pids.join(',')}}'::int[])",
          ) !=
          2) {
        // Report the command's own failure rather than the missing contest.
        if (finished > 0) {
          await sql('ROLLBACK');
          await running;
        }
        if (finished > 0 || waited.elapsed > kStableStateWait) {
          fail('The two sessions $pids never competed for the card');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } finally {
      await sql('ROLLBACK');
    }
    return running.timeout(kCompletionWait);
  }

  /// The cards exist before anybody looks: reading them must write nothing, or
  /// the read could be hiding a worker that did not recover the event.
  Future<Map<String, String>> recovered({bool checkSummary = true}) async {
    final tables = {'notification_outbox', ...storage};
    final before = await snapshot(tables);
    final cards = {
      for (final viewer in _names.keys)
        viewer: await listed(viewer: viewer, checkSummary: checkSummary),
    };
    expect(
      await snapshot(tables),
      before,
      reason: 'The worker must project the card, not its first reader',
    );
    return cards;
  }

  Future<String> promptId() async =>
      (await scalar("""
SELECT id FROM public.feedback_prompt WHERE beacon_id = '$request' AND account_id = '$a'
"""))!
          as String;

  Future<DateTime> promptCreatedAt() async =>
      (await scalar("""
SELECT created_at FROM public.feedback_prompt WHERE beacon_id = '$request' AND account_id = '$a'
"""))!
          as DateTime;

  Future<void> setPromptCreation(DateTime at, {String? forRequest}) => sql("""
UPDATE public.feedback_prompt SET created_at = '${at.toUtc().toIso8601String()}'
WHERE beacon_id = '${forRequest ?? request}'
""");

  // Use the saved target ID even if expiry deletes the prompt itself. Include
  // withheld receipts so a hidden but newly created card does not go unnoticed.
  Future<List<String>> storedPromptCards(
    String prompt, {
    String? forRequest,
  }) async => [
    for (final row in await f.pg.execute("""
SELECT id FROM public.notification_outbox
WHERE presentation_key = '$kFeedbackPromptPresentationKey' AND account_id = '$a'
  AND (target_entity_id = '$prompt' OR target_entity_id IN (
    SELECT id FROM public.feedback_prompt WHERE beacon_id = ${forRequest == null ? 'NULL' : "'$forRequest'"}
      AND account_id = '$a'
  ))
"""))
      row.single! as String,
  ];

  // Count on the actual application connection, not by replaying SQL. The
  // transaction pins the connection and lets us subtract any unflushed calls
  // from previous transactions. SQL visibility wrappers can be inlined, so
  // count the registered predicates including their PL/pgSQL callees.
  Future<int> visibilityCalls(Future<void> Function() action) =>
      f.primary.withTransaction(() async {
        Future<int> count() async => (await f.primary.customSelect("""
SELECT coalesce(sum(calls), 0)::int AS total
FROM pg_stat_xact_user_functions
WHERE schemaname = 'public' AND funcname IN (
  'beacon_can_read_content', 'block_hides', 'person_are_mutually_visible',
  'person_visible_peer_ids_tx'
)
""").getSingle()).read<int>('total');

        await f.primary.customStatement("SET LOCAL track_functions = 'all'");
        final before = await count();
        await action();
        return await count() - before;
      });

  // Add real finalized Requests for the same three participants. Project the
  // first half while young; leave the second half never shown. Remove ordinary
  // closure receipts so their unrelated visibility work cannot affect the
  // comparison, and do not read between backdating and the measured read.
  Future<void> addExpiredHistory(DateTime at) async {
    final liveRequest = request;
    final previouslyShown = <String>[];
    final neverShown = <String>[];
    for (var i = 0; i < 30; i++) {
      await seedRequest();
      await close();
      await sql("""
DELETE FROM public.notification_outbox
WHERE beacon_id = '$request' AND presentation_key = 'closure_finalized'
""");
      if (i < 15) {
        previouslyShown.add(await promptId());
      } else {
        neverShown.add(await promptId());
      }
      if (i == 14) await sweep();
    }
    for (final prompt in previouslyShown) {
      expect(await storedPromptCards(prompt), hasLength(1));
    }
    for (final prompt in neverShown) {
      expect(await storedPromptCards(prompt), isEmpty);
    }
    await sql("""
UPDATE public.feedback_prompt SET created_at = '${at.toUtc().toIso8601String()}'
WHERE beacon_id <> '$liveRequest'
""");
    request = liveRequest;
  }

  group('While no client can answer a card', () {
    setUp(
      () =>
          StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = false,
    );
    tearDown(
      () => StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true,
    );

    test('no card or dot appears, and the prompt waits for the switch', () async {
      await finalize();
      for (final viewer in _names.keys) {
        await absent(viewer);
      }
      expect(
        await scalar(
          "SELECT count(*)::int FROM public.notification_outbox WHERE presentation_key = '$kFeedbackPromptPresentationKey'",
        ),
        0,
      );
      expect(
        await scalar(
          "SELECT count(*)::int FROM public.feedback_prompt WHERE beacon_id = '$request'",
        ),
        _names.length,
      );
      StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
      await sweep();
      await listed();
    });

    for (final readFirst in [false, true]) {
      test(
        'turning cards on never gives an expired prompt its first card on ${readFirst ? 'a read' : 'a worker tick'}',
        () async {
          await finalize();
          final old = await promptId();
          final oldRequest = request;
          await seedRequest();
          await finalize();
          final young = await promptId();
          final now = await promptCreatedAt();
          await setPromptCreation(
            now.subtract(_promptLifetime),
            forRequest: oldRequest,
          );
          expect(await storedPromptCards(old), isEmpty);
          expect(await storedPromptCards(young), isEmpty);

          StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
          await withClock(Clock.fixed(now), () async {
            final firstRead = readFirst
                ? await phone.prompts(a)
                : <AttentionReceipt>[];
            final oldAfterRead = await storedPromptCards(old);
            await sweep();
            final oldAfterTick = await storedPromptCards(old);
            final youngAfterTick = await storedPromptCards(young);
            expect(youngAfterTick, hasLength(1));
            final cards = await web.prompts(a);
            expect(cards.map((card) => card.id), youngAfterTick);
            _checkCard(cards.single, request, [b, c]);
            expect(
              firstRead.map((card) => card.targetEntityId),
              isNot(contains(old)),
            );
            expect(oldAfterRead, isEmpty);
            expect(oldAfterTick, isEmpty);
            expect(await storedPromptCards(old), isEmpty);
          });
        },
      );
    }
  });

  group('Feedback prompt lifetime', () {
    for (final badge in [true, false]) {
      test(
        'repeated ${badge ? 'badge' : 'unread Activity'} reads spend no visibility calls on expired history',
        () async {
          final id = await start();
          final now = (await promptCreatedAt()).add(const Duration(days: 1));
          Future<void> read() async {
            if (badge) {
              await phone.attention.surfaceSummary(accountId: a);
            } else {
              await phone.activity(a);
            }
          }

          Future<int> measure() => withClock(
            Clock.fixed(now),
            () => visibilityCalls(read),
          );
          final baseline = await measure();
          expect(
            baseline,
            greaterThan(0),
            reason: 'The live prompt is checked',
          );
          await addExpiredHistory(now.subtract(_promptLifetime + _tick));
          final withHistory = [await measure(), await measure()];
          expect(withHistory, [baseline, baseline]);
          await withClock(Clock.fixed(now), () => listed(id: id));
        },
      );
    }

    Future<void> disconnectRoster() async {
      for (final (left, right) in requiredPairs) {
        await f.disconnect(left, right);
      }
    }

    test(
      'background reconcile retires never-visible prompts even if a peer returns',
      () async {
        await disconnectRoster();
        await finalize();
        final prompt = await promptId();
        final expires = (await promptCreatedAt()).add(_promptLifetime);
        final delivery = getIt<StatementReviewDeliveryPort>();
        Future<int> promptVisibilityCalls(DateTime at) => withClock(
          Clock.fixed(at),
          () async {
            // Measure the same reconcile at the same time with only this
            // viewer's prompt omitted. Roll back the control so all other
            // prompts, closure data and review work remain the same.
            final rollbackControl = StateError('roll back the control tick');
            late final int withoutPrompt;
            await expectLater(
              f.primary.withTransaction<void>(() async {
                await f.primary.customStatement(
                  r'DELETE FROM public.feedback_prompt WHERE id = $1',
                  [prompt],
                );
                withoutPrompt = await visibilityCalls(delivery.reconcileAll);
                throw rollbackControl;
              }),
              throwsA(same(rollbackControl)),
            );
            return await visibilityCalls(delivery.reconcileAll) - withoutPrompt;
          },
        );

        final before = await promptVisibilityCalls(expires.subtract(_tick));
        expect(await storedPromptCards(prompt), isEmpty);
        final expired = await promptVisibilityCalls(expires);
        expect(await storedPromptCards(prompt), isEmpty);
        await f.trust(a, b);
        final afterTrust = await promptVisibilityCalls(expires.add(_tick));
        final cardsAfterTrust = await storedPromptCards(
          prompt,
          forRequest: request,
        );

        expect(
          before,
          greaterThan(0),
          reason: 'The never-visible roster is still tried before expiry',
        );
        expect(
          {
            'visibility calls at expiry': expired,
            'visibility calls after trust returns': afterTrust,
            'stored cards after trust returns': cardsAfterTrust,
          },
          {
            'visibility calls at expiry': 0,
            'visibility calls after trust returns': 0,
            'stored cards after trust returns': isEmpty,
          },
          reason: 'The worker must not retry or project an expired prompt',
        );
      },
    );

    test(
      'a worker picks up a newly visible peer on day 29 but not on day 30',
      () async {
        await disconnectRoster();
        await finalize();
        final old = await promptId();
        final now = (await promptCreatedAt()).add(_promptLifetime);
        await seedRequest();
        await finalize();
        await setPromptCreation(now.subtract(const Duration(days: 29)));
        final young = await promptId();

        await withClock(Clock.fixed(now), () async {
          await sweep();
          expect(await storedPromptCards(young), isEmpty);
          expect(await storedPromptCards(old), isEmpty);
          await f.trust(a, b);
          await sweep();
          // Observe the stored results before the Activity read can reconcile.
          final cardsFromWorker = await storedPromptCards(young);
          expect(cardsFromWorker, hasLength(1));
          final oldAfterTick = await storedPromptCards(old);
          final cards = await web.prompts(a);
          final youngCard = cards.singleWhere(
            (card) => card.id == cardsFromWorker.single,
          );
          _checkCard(youngCard, request, [b]);
          expect(oldAfterTick, isEmpty);
          expect(cards.map((card) => card.id), cardsFromWorker);
          expect(await storedPromptCards(old), isEmpty);
        });
      },
    );

    for (final badgeFirst in [true, false]) {
      test(
        'a card expires on both devices at 30 days when the first read at expiry is the ${badgeFirst ? 'badge' : 'feed'}',
        () async {
          final id = await start();
          final expires = (await promptCreatedAt()).add(_promptLifetime);
          await withClock(Clock.fixed(expires.subtract(_tick)), () async {
            for (final device in [phone, web]) {
              await listed(on: device, id: id);
              expect(
                (await device.attention.surfaceSummary(accountId: a)).forYouDot,
                isTrue,
              );
            }
          });
          await withClock(Clock.fixed(expires), () async {
            if (badgeFirst) {
              final badge = await web.attention.surfaceSummary(accountId: a);
              expect(badge.historySummary.unreadTotal, 0);
              expect(badge.forYouDot, isFalse);
            } else {
              final feed = await web.activity(a);
              expect(feed.page.items, isEmpty);
              expect(feed.summary.unreadTotal, 0);
            }
            await absent();
          });
        },
      );
    }

    for (final (event, steps) in <(String, List<Future<void> Function()>)>[
      ('another worker tick', [sweep]),
      ('replayed finalization of the same epoch', [replayFinalization, sweep]),
      (
        'a peer disconnecting and returning',
        [
          () async {
            await f.disconnect(a, b);
            await f.disconnect(a, c);
          },
          () async {
            await f.trust(a, b);
            await f.trust(a, c);
          },
          sweep,
        ],
      ),
    ]) {
      test('an expired card stays gone after $event', () async {
        final card = await start();
        final prompt = await promptId();
        Future<List<String>> receipts() =>
            storedPromptCards(prompt, forRequest: request);
        expect(await receipts(), [card]);
        await withClock(
          Clock.fixed((await promptCreatedAt()).add(_promptLifetime + _tick)),
          () async {
            // Let the first tick/transition happen before any expiry read.
            // Even before the read retires the original receipt, no new one
            // may have been created under the old or a replacement prompt ID.
            await steps.first();
            expect(await receipts(), everyElement(card));
            await absent();
            expect(await receipts(), isEmpty);
            for (final step in steps.skip(1).followedBy([steps.first])) {
              await step();
              expect(await receipts(), isEmpty);
              await absent();
              expect(await receipts(), isEmpty);
            }
          },
        );
      });
    }

    test(
      'Later on day 29 cannot restore a card when the snooze ends on day 32',
      () async {
        await close();
        await clearClosure();
        // The card is first projected well after the prompt was recorded.
        // Expiry must not run from the receipt's newer creation time.
        await setPromptCreation(
          (await promptCreatedAt()).subtract(const Duration(days: 10)),
        );
        await sweep();
        final id = await listed();
        final day29 = (await promptCreatedAt()).add(const Duration(days: 29));
        await withClock(Clock.fixed(day29), () async {
          expect(
            await phone.choose(a, id, _Choice.later, 'day-29'),
            isNotEmpty,
          );
          await absent();
        });
        await withClock(Clock.fixed(day29.add(_later)), () async {
          expect(await web.prompts(a), isEmpty);
          await absent();
          await sweep();
          await absent();
        });
      },
    );

    for (final (name, action) in <(String, Future<Object> Function(String))>[
      ('open', (id) => web.open(a, id)),
      ('Later', (id) => web.choose(a, id, _Choice.later, 'stale-later')),
      ('Dismiss', (id) => web.choose(a, id, _Choice.dismiss, 'stale-dismiss')),
      ('submit a new statement', (id) => web.fromPicker(id, b)),
    ]) {
      test(
        '$name treats an unread expired card ID as unknown without a refresh',
        () async {
          final id = await start();
          // Establish the unknown-ID response while the real card is still
          // live; open on an unknown ID may itself reconcile the account.
          Future<Map<String, Object>?> notFound(String card) async {
            try {
              await action(card);
            } on IdNotFoundException catch (error) {
              return error.toMap;
            }
            return null;
          }

          final unknown = await notFound(_unknown);
          expect(
            unknown,
            isNotNull,
            reason: 'Unknown IDs return IdNotFoundException',
          );
          final expires = (await promptCreatedAt()).add(_promptLifetime);
          // Inspect storage as well as listOwn: a statement hidden from the
          // author must not conceal a committed write followed by an error.
          Future<Object?> storedStatements() => scalar("""
SELECT count(*)::int FROM public.attributed_statement WHERE author_id = '$a'
""");
          final before = await storedStatements();
          expect(before, 0, reason: 'The viewer has not written a statement');
          await withClock(Clock.fixed(expires), () async {
            final expired = await notFound(id);
            expect(
              await storedStatements(),
              before,
              reason: 'An expired card action must not persist a statement',
            );
            expect(await f.author.listOwn(authorId: a), isEmpty);
            expect(
              expired,
              unknown,
              reason: 'Expired IDs must look like unknown IDs',
            );
          });
        },
      );
    }
  });

  group('Finalized cooperation in For You', () {
    test(
      'only roster members get one optional card, never readers or forward recipients',
      () async {
        await f.insertUsers([_forwarded]);
        for (final viewer in [d, _forwarded]) {
          await identify(
            viewer,
            _readerNames[viewer]!,
            _readerImages[viewer]!,
          );
          for (final peer in _names.keys) {
            await f.trust(viewer, peer);
          }
        }
        // A pending offer grants content access but no membership.
        await sql(
          "INSERT INTO public.beacon_help_offer (beacon_id, user_id, status) VALUES ('$request', '$d', 0)",
        );
        await sql(
          "INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id) VALUES ('$request', '$a', '$_forwarded')",
        );
        await finalize();
        final ids = <String>{};
        for (final viewer in _names.keys) {
          final id = await listed(viewer: viewer);
          ids.add(id);
          _checkCard(
            await web.open(viewer, id),
            request,
            _names.keys.where((p) => p != viewer).toList(),
            viewer: viewer,
            id: id,
          );
        }
        expect(ids, hasLength(3));
        for (final viewer in [d, _forwarded]) {
          expect(
            await scalar(
              "SELECT public.beacon_can_read_content('$request', '$viewer')",
            ),
            isTrue,
          );
          expect(await phone.prompts(viewer), isEmpty);
        }
      },
    );

    test(
      'catch-up ignores rolled-back work, direct closes and pre-upgrade closures',
      () async {
        expect(historical, isEmpty);
        await rollback(close);
        expect(
          await scalar(
            "SELECT status FROM public.beacon_closure WHERE beacon_id = '$request'",
          ),
          0,
        );
        await sweep();
        await absent();
        const direct = 'Bdirect000001';
        await sql('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, published_at)
VALUES ('$direct', '$a', 'Direct close', '', ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, now())
''');
        await getIt<ClosureCase>().close(authorId: a, beaconId: direct);
        expect(
          await scalar("SELECT status FROM public.beacon WHERE id = '$direct'"),
          BeaconStatus.closed.smallintValue,
        );
        await clearClosure(direct);
        await sweep();
        expect(await web.prompts(a), isEmpty);
        await start();
      },
    );

    test(
      'fresh workers recover a committed close exactly once before any Activity read',
      () async {
        await close();
        await clearClosure();
        final first = await worker();
        final second = await worker();
        await race(first.tick, second.tick);
        final receipts = await recovered();
        expect(receipts.values.toSet(), hasLength(3));
        await replay();
        expect(await recovered(), receipts);
      },
    );

    test(
      'concurrent catch-up preserves progress, Later and Dismiss for the same epoch',
      () async {
        final id = await start();
        final other = await listed(viewer: c);
        await submit(b);
        await listed(id: id, submitted: {b});
        var now = DateTime.timestamp();
        await withClock(Clock(() => now), () async {
          await phone.choose(a, id, _Choice.later, 'waiting');
          await web.choose(c, other, _Choice.dismiss, 'finished');
          final first = await worker();
          final second = await worker();
          await race(first.tick, second.tick);
          await absent();
          await absent(c);
          now = now.add(_later);
          await listed(id: id, submitted: {b});
          await listed(on: web, id: id, submitted: {b});
          await absent(c);
        });
      },
    );

    test(
      'reopening cancels the first epoch; only the second can be prompted',
      () async {
        await getIt<ClosureCase>().reopen(
          authorId: a,
          beaconId: request,
          expectedEpoch: 1,
        );
        expect(
          await scalar(
            "SELECT status FROM public.beacon_closure WHERE beacon_id = '$request'",
          ),
          2,
        );
        await clearClosure();
        await replay();
        await absent();
        await sql(
          "UPDATE public.beacon SET status = ${BeaconStatus.reviewOpen.smallintValue} WHERE id = '$request'",
        );
        await epoch(2);
        await finalize(2);
        await replay();
        for (final viewer in _names.keys) {
          await listed(viewer: viewer);
        }
        // The card stands for the second epoch and ends with it.
        await sql(
          "UPDATE public.beacon_closure SET status = 2 WHERE beacon_id = '$request' AND epoch = 2",
        );
        for (final viewer in _names.keys) {
          await absent(viewer);
        }
      },
    );
  });

  Future<void> inaccessible(String viewer, String id, String token) async {
    // Compare the entire domain response with an unknown card, including
    // description and path. A distinct forbidden error leaks ownership.
    for (final action in <Future<Object> Function(String)>[
      (key) => web.open(viewer, key),
      for (final choice in _Choice.values)
        (key) => web.choose(viewer, key, choice, 'foreign-${choice.name}'),
      (key) => web.undo(viewer, key, token),
    ]) {
      Future<Object> response(String key) async {
        try {
          if (await action(key) == false) return false;
        } on ExceptionBase catch (error) {
          return error.toMap;
        }
        fail('An inaccessible card accepted an operation');
      }

      final unknown = await response(_unknown);
      expect(await response(id), unknown);
    }
  }

  // An expired or superseded action may report refusal as a negative
  // result or a domain error. Never turn a runtime/transport error into one.
  Future<bool> applied(Future<bool> action) async {
    try {
      return await action;
    } on ExceptionBase {
      return false;
    }
  }

  Future<void> membership(String person, {required bool admitted}) => sql('''
UPDATE public.beacon_participant SET room_access = ${admitted ? RoomAccessBits.admitted : RoomAccessBits.left}
WHERE beacon_id = '$request' AND user_id = '$person'
''');

  for (final reason in _Invalid.values) {
    test(
      '${reason.name} removes the card, counts and authority of a saved ID',
      () async {
        await finalize();
        final id = await listed(viewer: b);
        switch (reason) {
          case _Invalid.cancelled:
            await sql(
              "UPDATE public.beacon_closure SET status = 2 WHERE beacon_id = '$request'",
            );
          case _Invalid.deleted:
            await sql(
              "UPDATE public.beacon SET status = ${BeaconStatus.deleted.smallintValue} WHERE id = '$request'",
            );
          case _Invalid.lostAccess:
            await membership(b, admitted: false);
            expect(
              await scalar(
                "SELECT public.beacon_can_read_content('$request', '$b')",
              ),
              isFalse,
            );
        }
        await inaccessible(b, id, 'stale');
        await absent(b);
        await replay();
        await absent(b);
      },
    );
  }

  test('losing Request access invalidates a still-live Undo token', () async {
    await finalize();
    final id = await listed(viewer: b);
    await withClock(Clock.fixed(DateTime.timestamp()), () async {
      final token = await phone.choose(b, id, _Choice.dismiss, 'before-loss');
      await membership(b, admitted: false);
      await inaccessible(b, id, token);
      await membership(b, admitted: true);
      await absent(b);
    });
  });

  Future<void> visibility(_Hide change, {required bool restore}) async {
    switch (change) {
      case _Hide.disconnect:
        await (restore ? f.trust(a, c) : f.disconnect(a, c));
      case _Hide.outgoingBlock:
        await (restore ? f.unblock(a, c) : f.block(a, c));
      case _Hide.incomingBlock:
        await (restore ? f.unblock(c, a) : f.block(c, a));
      case _Hide.lostMembership:
        await membership(c, admitted: restore);
    }
  }

  group('Current collaborators only', () {
    test(
      'an initially empty roster has no receipt until a peer becomes visible',
      () async {
        await f.disconnect(a, b);
        await f.disconnect(a, c);
        await finalize();
        await absent();
        await f.trust(a, b);
        await summary(web, a, 1);
        final id = await listed(peers: [b]);
        _checkCard(await web.open(a, id), request, [b], id: id);
        await f.trust(a, c);
        await listed(id: id);
      },
    );

    for (final change in _Hide.values) {
      test(
        '${change.name} removes names, faces and submitted progress from picker and resume',
        () async {
          final id = await start();
          await submit(c);
          await listed(id: id, submitted: {c});
          await visibility(change, restore: false);
          _checkCard(await web.open(a, id), request, [b], id: id);
          await listed(on: web, id: id, peers: [b]);
          await f.disconnect(a, b);
          await absent();
          await expectLater(
            phone.open(a, id),
            throwsA(isA<ExceptionBase>()),
          );
          await f.trust(a, b);
          await visibility(change, restore: true);
          await listed(id: id, submitted: {c});
        },
      );

      test(
        'submission after ${change.name} cannot complete a stale picker selection',
        () async {
          final id = await start();
          _checkCard(await phone.open(a, id), request, [b, c], id: id);
          if (change == _Hide.lostMembership) {
            // Still a reader: a link alone is not shared participation.
            await sql(
              "INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id) VALUES ('$request', '$b', '$c')",
            );
          }
          await visibility(change, restore: false);
          await expectLater(
            phone.fromPicker(id, c),
            throwsA(isA<ExceptionBase>()),
          );
          expect(await f.author.listOwn(authorId: a), isEmpty);
          // Refresh the still-open picker on the same connection after the
          // rejected action. It must not retain C's face or the old total.
          _checkCard(await phone.open(a, id), request, [b], id: id);
          await listed(on: web, id: id, peers: [b]);
          await visibility(change, restore: true);
          await listed(id: id);
          final saved = await phone.fromPicker(id, c);
          expect(saved.subjectId, c);
          final written = (await f.author.listOwn(authorId: a)).single;
          expect(written.revisionId, saved.revisionId);
          expect(written.request?.beaconId, request);
          await listed(on: web, id: id, submitted: {c});
        },
      );
    }
  });

  group('Progress belongs to the submitting participant', () {
    test(
      'closing the picker, validation failure, rollback and unlinked writing leave zero progress',
      () async {
        final id = await start();
        _checkCard(await phone.open(a, id), request, [b, c], id: id);
        await listed(id: id, on: web);
        await listed(id: id);
        await expectLater(
          submit(b, text: ' '),
          throwsA(isA<ExceptionBase>()),
        );
        expect(await f.author.listOwn(authorId: a), isEmpty);
        await listed(id: id);
        await rollback(() async {
          await submit(b);
        });
        expect(await f.author.listOwn(authorId: a), isEmpty);
        await listed(id: id, on: web);
        await submit(b, linked: false);
        await replay();
        await listed(id: id, on: web);
        await listed(id: id);
      },
    );

    for (final outcome in [null, ...StatementOutcome.values]) {
      test(
        'linked submission counts once through retry, ${outcome?.name ?? 'no decision'} and withdrawal',
        () async {
          final id = await start();
          final revision = await submit(b);
          await listed(on: web, id: id, submitted: {b});
          final retry = await submit(b);
          expect(retry.revisionId, revision.revisionId);
          _checkCard(
            await web.open(a, id),
            request,
            [b, c],
            id: id,
            submitted: {b},
          );
          if (outcome != null) {
            await f.reviews.decide(
              subjectId: b,
              revisionId: revision.revisionId,
              outcome: outcome,
            );
            // Read the independent decision notification before counting
            // the remaining feedback prompt on both devices.
            final feed = await phone.activity(a);
            final response = feed.page.items.singleWhere(
              (item) =>
                  item.presentationKey == kStatementResponsePresentationKey,
            );
            final ack = getIt<AttentionAckPort>();
            expect(await ack.markSeen(accountId: a, ids: [response.id]), 1);
          }
          await replay();
          await listed(id: id, submitted: {b});
          await f.author.withdraw(
            authorId: a,
            statementId: revision.statementId,
          );
          await listed(on: web, id: id, submitted: {b});
        },
      );
    }

    test(
      'retrying the submission that finished the card returns its receipt',
      () async {
        final id = await start();
        await submit(b);
        final saved = await phone.fromPicker(id, c);
        await absent();
        expect((await web.fromPicker(id, c)).revisionId, saved.revisionId);
        expect(await f.author.listOwn(authorId: a), hasLength(2));
        await absent();
      },
    );

    test(
      'finishing the visible roster retires the card and dot across devices and replay',
      () async {
        final id = await start();
        await submit(b);
        await listed(id: id, submitted: {b});
        await f.disconnect(a, c);
        await absent();
        await f.trust(a, c);
        await listed(id: id, submitted: {b});
        await submit(c);
        await absent();
        await replay();
        await absent();
      },
    );
  });

  group('Viewer-scoped prompt actions', () {
    test(
      'Later lasts exactly three days per choice across devices and retries',
      () async {
        final id = await start();
        final other = await listed(viewer: b);
        await submit(b);
        var now = DateTime.timestamp();
        await withClock(Clock(() => now), () async {
          for (final key in ['first', 'again']) {
            final deadline = now.add(_later);
            final token = await phone.choose(a, id, _Choice.later, key);
            expect(token, isNotEmpty);
            await absent();
            now = now.add(const Duration(hours: 1));
            expect(await web.choose(a, id, _Choice.later, key), token);
            await replay();
            await absent();
            await listed(viewer: b, id: other, checkSummary: false);
            now = deadline.subtract(_tick);
            await absent();
            now = deadline;
            await listed(on: web, id: id, submitted: {b});
            await listed(id: id, submitted: {b});
          }
        });
      },
    );

    test(
      'Dismiss survives the snooze period, replay and collaborator return only for its owner',
      () async {
        final id = await start();
        final other = await listed(viewer: b);
        var now = DateTime.timestamp();
        await withClock(Clock(() => now), () async {
          await submit(b);
          expect(await web.choose(a, id, _Choice.dismiss, 'end'), isNotEmpty);
          await absent();
          now = now.add(_later + const Duration(days: 1));
          await absent();
          await replay();
          await absent();
          await f.disconnect(a, c);
          await absent();
          await f.trust(a, c);
          await replay();
          await absent();
          await listed(viewer: b, id: other, checkSummary: false);
        });
      },
    );

    for (final choice in _Choice.values) {
      test(
        'concurrent retries of ${choice.name} produce one reversible action',
        () async {
          final id = await start();
          final now = DateTime.timestamp();
          await withClock(Clock.fixed(now), () async {
            final ids = await race(
              () => phone.choose(a, id, choice, 'same'),
              () => web.choose(a, id, choice, 'same'),
            );
            expect(ids.first, isNotEmpty);
            expect(ids.last, ids.first);
            await absent();
            expect(await web.undo(a, id, ids.first), isTrue);
            await listed(id: id);
            await listed(on: web, id: id);
          });
        },
      );

      test(
        'Undo for ${choice.name} uses the policy deadline and retains progress on both devices',
        () async {
          final window = _undoWindow();
          final id = await start();
          await submit(b);
          var now = DateTime.timestamp();
          await withClock(Clock(() => now), () async {
            final first = await phone.choose(a, id, choice, 'before');
            await absent();
            // Exactly at the limit is left open: the policy gives a length,
            // not whether the last instant still belongs to it.
            now = now.add(window - _tick);
            expect(await web.undo(a, id, first), isTrue);
            await listed(id: id, submitted: {b});
            await listed(on: web, id: id, submitted: {b});
            final next = await web.choose(a, id, choice, 'after');
            expect(next, isNot(first));
            now = now.add(window + _tick);
            expect(await applied(phone.undo(a, id, next)), isFalse);
            await absent();
            now = now.add(_later);
            if (choice == _Choice.later) {
              await listed(id: id, submitted: {b});
            } else {
              await absent();
            }
          });
        },
      );
    }

    test(
      'Read all, Dismiss all and a generic clear leave the card to its own actions',
      () async {
        final id = await start();
        final ack = getIt<AttentionAckPort>();
        await ack.markSeen(accountId: a, ids: [id]);
        await ack.markAllSeen(a);
        await listed(id: id);
        final clear = getIt<AttentionClearPort>();
        expect(
          (await clear.captureEligible(accountId: a, receiptId: id)).receiptIds,
          isEmpty,
        );
        final summary = await web.attention.surfaceSummary(accountId: a);
        expect(summary.forYouDot, isTrue);
        expect(summary.forYouSweepEligible, isFalse);
        expect(summary.forYouReceiptSweepEligible, isFalse);
        await listed(on: web, id: id);
      },
    );

    test(
      'racing Later and Dismiss cannot leave two independently undoable choices',
      () async {
        final id = await start();
        await withClock(Clock.fixed(DateTime.timestamp()), () async {
          Future<String?> tryAction(_Device device, _Choice choice) async {
            try {
              return await device.choose(a, id, choice, choice.name);
            } on ExceptionBase {
              // The other device may already have hidden the card.
              return null;
            }
          }

          final tokens = await race(
            () => tryAction(phone, _Choice.later),
            () => tryAction(web, _Choice.dismiss),
          );
          await absent();
          final accepted = tokens.nonNulls.toList();
          expect(accepted, isNotEmpty);
          expect(accepted.toSet(), hasLength(accepted.length));
          final results = [
            for (final token in accepted)
              await applied(phone.undo(a, id, token)),
          ];
          expect(results.where((ok) => ok), hasLength(1));
          await replay();
          await listed(id: id);
          await listed(on: web, id: id);
        });
      },
    );

    test(
      'foreign IDs reveal nothing and an older Undo cannot reverse a later decision',
      () async {
        final id = await start();
        await withClock(Clock.fixed(DateTime.timestamp()), () async {
          await inaccessible(b, id, 'guess');
          await listed(id: id);
          final old = await web.choose(a, id, _Choice.later, 'old');
          await inaccessible(b, id, old);
          await absent();
          expect(await phone.undo(a, id, old), isTrue);
          final current = await phone.choose(a, id, _Choice.dismiss, 'current');
          expect(await applied(web.undo(a, id, old)), isFalse);
          await absent();
          expect(await web.undo(a, id, current), isTrue);
          await listed(id: id);
          await listed(viewer: b);
        });
      },
    );
  });

  group('Isolation from closure and delivery', () {
    test(
      'closing without choosing an action writes no snooze or dismissal; storage is private',
      () async {
        final id = await start();
        expect(
          storage,
          isNotEmpty,
          reason: 'Audit the durable prompt and event relations',
        );
        final before = await snapshot(storage);
        _checkCard(await web.open(a, id), request, [b, c], id: id);
        expect(await snapshot(storage), before);
        await listed(id: id);
        await listed(on: web, id: id);
        await phone.choose(a, id, _Choice.later, 'private');
        await web.choose(
          b,
          await listed(viewer: b),
          _Choice.dismiss,
          'private-b',
        );
        // This shared assertion reads hasura/metadata.json for every source
        // as well as probing actual SELECT and write privileges as a non-owner.
        await expectNoDirectGrants(
          f.pg,
          {'notification_outbox', ...storage}.toList(),
        );
      },
    );

    test(
      'projection, Later, Undo, Dismiss and submission never change settlement or trust',
      () async {
        await close();
        final baseline = await snapshot(protected);
        expect(baseline['beacon_closure_result'], isNot('[]'));
        expect(baseline['trust_evidence'], isNot('[]'));
        Future<void> unchanged() async =>
            expect(await snapshot(protected), baseline);
        await clearClosure();
        await sweep();
        final id = await listed();
        await unchanged();
        await withClock(Clock.fixed(DateTime.timestamp()), () async {
          for (final choice in _Choice.values) {
            final token = await phone.choose(a, id, choice, choice.name);
            await absent();
            await unchanged();
            expect(await web.undo(a, id, token), isTrue);
            await unchanged();
          }
          await submit(b);
          await listed(id: id, submitted: {b});
          await unchanged();
        });
      },
    );

    test(
      'failed card writes leave closure committed and retryable by a later worker',
      () async {
        // Every write to a table that can hold the card or its event fails, but
        // only after the closure itself has committed: until then its row was
        // written by a transaction that is still in progress. A sequence is not
        // rolled back with the write, so it shows that the fault was hit.
        await sql('CREATE SEQUENCE prompt_write_attempt');
        await sql(r'''
CREATE FUNCTION fail_prompt_write() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.beacon_closure
    WHERE status = 1 AND pg_xact_status(xmin::text::xid8) = 'committed'
  ) THEN
    PERFORM nextval('prompt_write_attempt');
    RAISE EXCEPTION 'Prompt storage unavailable';
  END IF;
  RETURN NEW;
END $$
''');
        for (final table in {'notification_outbox', ...storage}) {
          await sql('''
CREATE TRIGGER unavailable_prompt BEFORE INSERT ${table == 'notification_outbox' ? '' : 'OR UPDATE'}
ON public."$table" FOR EACH ROW
${table == 'notification_outbox' ? "WHEN (NEW.presentation_key IS DISTINCT FROM 'closure_finalized')" : ''}
EXECUTE FUNCTION fail_prompt_write()
''');
        }
        try {
          await close();
          await sweep();
          expect(
            await scalar(
              "SELECT status FROM public.beacon_closure WHERE beacon_id = '$request'",
            ),
            1,
          );
          expect(
            await scalar(
              "SELECT status FROM public.beacon WHERE id = '$request'",
            ),
            BeaconStatus.closed.smallintValue,
          );
          expect(
            await scalar(
              "SELECT count(*)::int FROM public.beacon_closure_result WHERE beacon_id = '$request'",
            ),
            2,
          );
          // A card that needs no write of its own cannot fail to be written.
          if (await scalar('SELECT is_called FROM prompt_write_attempt') ==
              false) {
            await listed(checkSummary: false);
          }
        } finally {
          await sql('DROP FUNCTION fail_prompt_write() CASCADE');
          await sql('DROP SEQUENCE prompt_write_attempt');
        }
        await clearClosure();
        await withClock(
          Clock.fixed(DateTime.timestamp().add(const Duration(days: 1))),
          sweep,
        );
        await recovered();
      },
    );

    test(
      'one optional card per account sends neither pairwise push nor email',
      () async {
        // Keep the ordinary Request closed notification live: only that one may
        // be waiting for a channel or for the email digest.
        await close();
        final closures = {
          for (final row in await f.pg.execute('''
SELECT id, account_id FROM public.notification_outbox
WHERE presentation_key = 'closure_finalized' AND beacon_id = '$request'
'''))
            row[0]! as String: row[1]! as String,
        };
        expect(
          closures.values,
          unorderedEquals(_names.keys.where((id) => id != a)),
        );
        // Neither an immediate alert nor the email digest may pick up a card.
        Future<void> onlyClosureQueued() async {
          for (final job in await f.jobs()) {
            expect(closures[job.card], job.recipient, reason: 'Queued alert');
          }
          for (final viewer in _names.keys) {
            final digest = await getIt<NotificationOutboxRepositoryPort>()
                .pendingForAccount(viewer);
            for (final item in digest) {
              expect(closures[item.id], viewer, reason: 'Email digest');
            }
          }
        }

        Future<void> deliver(Duration later) {
          final due = DateTime.timestamp().add(later);
          return withClock(
            Clock.fixed(due),
            () => getIt<AttentionChannelDeliveryCase>().runDue(
              workerId: 'drain',
              now: due,
            ),
          );
        }

        await onlyClosureQueued();
        // A live Request row in Activity looks up its forwarders' scores, and
        // this suite runs without MeritRank. Clearing the notification leaves
        // its pending channel and digest work as it is.
        await clearClosure();
        await onlyClosureQueued();
        await sweep();
        final prompts = await recovered(checkSummary: false);
        await onlyClosureQueued();
        final id = prompts[a]!;
        await withClock(Clock.fixed(DateTime.timestamp()), () async {
          final token = await phone.choose(a, id, _Choice.later, 'later');
          await onlyClosureQueued();
          expect(await web.undo(a, id, token), isTrue);
          await onlyClosureQueued();
          await phone.choose(a, id, _Choice.dismiss, 'dismiss');
          await onlyClosureQueued();
          await replay();
        });
        await withClock(
          Clock.fixed(DateTime.timestamp().add(const Duration(days: 8))),
          sweep,
        );
        await deliver(const Duration(days: 8));
        await onlyClosureQueued();
        expect(f.devices.pushTargets, isEmpty);
        expect(f.devices.emailTargets, isEmpty);
        // The same ports do record the existing alert for a submitted statement,
        // so their silence about the card is not a disconnected recorder.
        await submit(b);
        await deliver(const Duration(minutes: 5));
        expect(
          [for (final push in f.devices.pushTargets) push.$1],
          ['device-$b'],
        );
      },
    );
  });
}
