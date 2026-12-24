@Tags(['pg', 'repo-files', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
// The server VM supports mirrors; the Flutter workspace analyzer hides them.
// ignore: uri_does_not_exist
import 'dart:mirrors' as vm;

import 'package:clock/clock.dart';
import 'package:postgres/postgres.dart' show Connection, ServerException;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/repository/beacon_room_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../support/deny_direct_grants.dart';
import '../support/disposable_pg_target.dart';
import '../support/pg_wait.dart';
import '../support/statement_visibility_fixture.dart';

// The profile surface uses the default context, not a per-Request context
// (§16.1).
const _profileContext = '';
const _shared = (beaconId: 'Bshared000001', title: 'Restore the archive');
const _other = (beaconId: 'Bshared000002', title: 'Confidential event');
const _unknown = 'Bmissing00001';
const _tick = Duration(microseconds: 1);
final _start = DateTime.utc(2026, 1, 31, 16, 45);
final _targets = [for (var i = 10; i <= 21; i++) 'Urecipient0$i'];

// Fresh pairs only, so a probe measures the author window, not pair limits.
final _probes = [for (var i = 30; i <= 40; i++) 'Urecipient0$i'];

DateTime _day(int days) => _start.add(Duration(days: days));

enum _Excluded {
  post,
  outsider,
  watcher,
  forwarded,
  forwarder,
  pending,
  declined,
  draft,
  deleted,
}

enum _Revoked { removed, left, blockedByOwner, blockedOwner }

enum _History {
  visible,
  invisible,
  blocked,
  approved,
  declined,
  withdrawn,
  lostVisibility,
}

void main() {
  late StatementVisibilityFixture f;
  late List<String> added;
  late Set<String> tableCreations;
  setUpAll(() async {
    // Locate the revision storage baseline even when migrations are renumbered.
    final migrations = migrationsForTesting;
    final revisionTable = RegExp(
      r'\bCREATE\s+TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?(?:public\.)?statement_revision\b',
      caseSensitive: false,
    );
    final baseline = migrations.indexWhere(
      (m) => m.statements.any(
        (sql) => revisionTable.hasMatch(sql.replaceAll('"', '')),
      ),
    );
    expect(baseline, isNonNegative, reason: 'Missing revision storage');
    final createTable = RegExp(
      r'\bCREATE\s+(?:(?:UNLOGGED|TEMP(?:ORARY)?)\s+)?TABLE\s+'
      r'(?:IF\s+NOT\s+EXISTS\s+)?(?:public\s*\.\s*)?([\w]+)',
      caseSensitive: false,
    );
    tableCreations = {
      for (final m in migrations.skip(baseline + 1))
        for (final sql in m.statements)
          for (final match in createTable.allMatches(sql.replaceAll('"', '')))
            match.group(1)!,
    };
    final session = await setUpDisposablePgWriter(
      target: DisposablePgTarget.fromNamedEnvironment(
        envVarName: 'TENTURA_STATEMENT_LINKS_TEST_DB',
        defaultNamePrefix: 'tentura_test_statement_links',
      ),
      // Use the ordinary non-MR disposable schema. m0222 authorizes real
      // reciprocal votes before consulting scores. No MR service or patching
      // of installed functions; the serial score path has its own MR suite.
      lastInclusiveVersion: migrations[baseline].version,
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    final before = await _tables(f.pg);
    await migrateDbSchema(f.pg);
    added = (await _tables(f.pg)).difference(before).toList()..sort();
    final scores = await f.pg.execute(
      "SELECT to_regprocedure('public.mr_mutual_scores(text,text)') IS NULL",
    );
    expect(scores.single.single, isTrue, reason: 'Expected the non-MR schema');
  });

  Future<void> reset() async {
    await f.reset();
    // Counters need not have a foreign key to the user table.
    for (final table in added) {
      await f.pg.execute('TRUNCATE public."$table" CASCADE');
    }
    await f.insertUsers([..._targets, ..._probes]);
  }

  setUp(reset);

  group('shared Request selection and validation', () {
    for (final (owner, steward) in [(a, b), (b, a), (d, a), (d, b)]) {
      test(
        'owner ${label(owner)}, steward ${label(steward)} and admitted members remain eligible after closure',
        () async {
          await _beacon(f, _shared, owner: owner);
          await BeaconRoomRepository(f.db).setBeaconSteward(
            beaconId: _shared.beaconId,
            stewardUserId: steward,
            authorUserId: owner,
          );
          for (final person in [a, b]) {
            if (person != owner && person != steward) {
              await _participant(f, _shared, person);
            }
          }
          await _sharedPair(f, _other);
          await _expectChoices(f, [_shared, _other]);
          await _status(f, _shared, BeaconStatus.closed);
          await _status(f, _other, BeaconStatus.closed);
          await _expectChoices(f, [_shared, _other]);
        },
      );
    }

    for (final exclusion in _Excluded.values) {
      for (final person in [a, b]) {
        test(
          '${exclusion.name} for ${label(person)} is absent and indistinguishable from an unknown ID',
          () async {
            await _sharedPair(f, _shared);
            await _excluded(f, person, exclusion);
            await _expectChoices(f, [_shared]);
            expect(
              await _rejection(f, _other.beaconId),
              await _rejection(f, _unknown),
            );
          },
        );
      }
    }

    test(
      'all inaccessible links have one error across categories and parties',
      () async {
        // Keep one reference across the entire matrix, not a fresh unknown-ID
        // response that might change with the current fixture or membership.
        final reference = await _rejection(f, _unknown);
        expect(
          await _rejection(f, 'https://example.invalid/request'),
          reference,
        );
        for (final person in [a, b]) {
          for (final exclusion in _Excluded.values) {
            await reset();
            await _sharedPair(f, _shared);
            await _excluded(f, person, exclusion);
            expect(
              await _rejection(f, _other.beaconId),
              reference,
              reason: '${exclusion.name} for ${label(person)}',
            );
          }
          for (final change in _Revoked.values) {
            await reset();
            await _sharedPair(f, _shared);
            await _revoke(f, person, change);
            expect(
              await _rejection(f, _shared.beaconId),
              reference,
              reason: '${change.name} for ${label(person)}',
            );
          }
        }
      },
    );

    for (final change in _Revoked.values) {
      for (final person in [a, b]) {
        test(
          'rechecks both access and membership when ${label(person)} is ${change.name}',
          () async {
            await _sharedPair(f, _shared);
            await _expectChoices(f, [_shared]);
            await _revoke(f, person, change);
            await _expectChoices(f, []);
            expect(
              await _rejection(f, _shared.beaconId),
              await _rejection(f, _unknown),
            );
          },
        );
      }
    }

    test(
      'strangers can submit without a Request but cannot invent a link',
      () async {
        await _expectVisibility(f, visible: false);
        expect(await f.people.bondPeerIds(viewerId: a), isEmpty);
        expect(await _validate(f, null), isNull);
        expect(
          await _rejection(f, 'https://example.invalid/request'),
          await _rejection(f, _unknown),
        );
      },
    );
  });

  group('reader sees the entire related Request or no association', () {
    late Candidate linked;
    late Candidate plain;
    setUp(() async {
      for (final (left, right) in requiredPairs) {
        await f.trust(left, right);
      }
      await _sharedPair(f, _shared);
      // Both decisions get the same PostgreSQL transaction timestamp, so a
      // redacted projection must match even the full review and decidedAt.
      await f.db.withTransaction(() async {
        linked = await _approved(f, _shared.beaconId);
        plain = await _approved(f, null);
      });
    });

    Future<void> check({required bool linkedVisible}) async {
      final rows = await f.db.withConnectionScope(
        () => f.people.discoverStatements(
          viewerId: c,
          candidates: [linked, plain],
          context: _profileContext,
        ),
        actorUserId: c,
      );
      expect(
        rows,
        hasLength(2),
        reason: 'Filtering a link must not hide the statement',
      );
      final withLink = rows.singleWhere(
        (r) => r.revisionId == linked.revisionId,
      );
      final unlinked = rows.singleWhere(
        (r) => r.revisionId == plain.revisionId,
      );
      expect(unlinked.decision, 'approved');
      expect(unlinked.decidedAt, isNotNull);
      expect(unlinked.requestId, isNull);
      expect(withLink.requestId, linkedVisible ? _shared.beaconId : null);
      expect(unlinked.requestTitle, isNull);
      expect(withLink.requestTitle, linkedVisible ? _shared.title : null);
      if (!linkedVisible) {
        // Catch a separate presence bit or a redaction marker as well as a
        // leaked title. The rest of the statement must remain unchanged.
        expect(_readerFields(withLink), _readerFields(unlinked));
      }
    }

    test(
      'a private Request is omitted until the reader can read it, and omitted again on a block',
      () async {
        await check(linkedVisible: false);
        // Merely reading the Request suffices for C; C is not a participant.
        await _forward(f, _shared, c);
        await check(linkedVisible: true);
        await f.block(d, c);
        await check(linkedVisible: false);
      },
    );

    for (final change in ['removed', 'left', 'blocked', 'deleted']) {
      test(
        'the link disappears for an admitted reader after $change',
        () async {
          await _participant(f, _shared, c);
          await check(linkedVisible: true);
          switch (change) {
            case 'removed':
              await _revoke(f, a, _Revoked.removed);
            case 'left':
              await _revoke(f, b, _Revoked.left);
            case 'blocked':
              await _revoke(f, b, _Revoked.blockedByOwner);
            case 'deleted':
              await _status(f, _shared, BeaconStatus.deleted);
          }
          await check(linkedVisible: false);
        },
      );
    }
  });

  group('rolling submission allowances', () {
    Future<void> fill(int count) async {
      for (final (i, person) in _targets.take(count).indexed) {
        await _reserve(f, person, _start.add(Duration(minutes: i)));
      }
    }

    test(
      'the eleventh subject waits for the oldest slot, without charging another author',
      () async {
        await fill(10);
        final time = _start.add(const Duration(minutes: 10));
        expect(await _stored(f, time), 10);
        await _limited(f, _targets[10], time);
        expect(await _stored(f, time), 10);
        await _limited(f, _targets[10], _day(1).subtract(_tick));
        expect(await _stored(f, _day(1).subtract(_tick)), 10);
        await _reserve(f, _targets[10], _day(1).subtract(_tick), author: c);
        await _reserve(f, _targets[10], _day(1));
        // Only the first slot has rolled out, not an entire calendar day.
        await _limited(f, _targets[11], _day(1));
        await _reserve(
          f,
          _targets[11],
          _day(1).add(const Duration(minutes: 1)),
        );
      },
    );

    test(
      'the same author can reserve another subject during the first pair cooldown',
      () async {
        await _reserve(f, b, _start);
        await _limited(f, b, _day(1));
        await _reserve(f, c, _day(1));
        expect(await _stored(f, _day(1)), 1);
        await _limited(f, c, _day(1).add(_tick));
      },
    );

    test(
      'the pair cooldown is seven days and the fourth reservation waits for day thirty',
      () async {
        await _reserve(f, b, _start);
        await _reserve(f, c, _start);
        await _limited(f, b, _day(7).subtract(_tick));
        await _reserve(f, b, _day(7));
        await _limited(f, b, _day(14).subtract(_tick));
        await _reserve(f, b, _day(14));
        await _limited(f, b, _day(21));
        await _limited(f, b, _day(30).subtract(_tick));
        await _reserve(f, b, _day(30));
      },
    );

    test(
      'visibility, review and withdrawal give identical deadlines, errors and remaining slots',
      () async {
        final baseline = await _history(f, _History.visible);
        for (final history in _History.values.skip(1)) {
          await reset();
          expect(await _history(f, history), baseline, reason: history.name);
        }
      },
    );

    for (final visibility in [
      'visible',
      'never visible',
      'lost and restored',
    ]) {
      test(
        'pending expiry is exactly thirty days after submission: $visibility',
        () async {
          final visible = visibility != 'never visible';
          if (visible) await f.trust(a, b);
          await _expectVisibility(f, visible: visible);
          // Align the injected submission clock with the transaction-stable
          // created_at default, down to the microsecond.
          final pending = await f.db.withTransaction(() async {
            final row = await f.db
                .customSelect(
                  'SELECT (extract(epoch FROM now()) * 1000000)::bigint AS micros',
                )
                .getSingle();
            return _reserve(
              f,
              b,
              DateTime.fromMicrosecondsSinceEpoch(
                row.read<int>('micros'),
                isUtc: true,
              ),
            );
          });
          final revisionId = pending.revisionId;
          final created = await f.pg.execute(
            "SELECT created_at FROM public.statement_revision WHERE id = '$revisionId'",
          );
          final submitted = (created.single.single! as DateTime).toUtc();
          final expires = submitted.add(const Duration(days: 30));
          if (visibility == 'lost and restored') {
            await f.disconnect(a, b);
            await _expectVisibility(f, visible: false);
            expect(
              await _expired(
                f,
                pending,
                submitted.add(const Duration(days: 20)),
              ),
              isFalse,
            );
            await f.trust(a, b);
            await _expectVisibility(f, visible: true);
          }
          expect(
            (await f.store.readCurrent(pending.statementId))!.decision,
            isNull,
          );
          await _expiryBoundary(f, pending, expires);
        },
      );
    }

    for (final samePair in [false, true]) {
      test(
        'independent transactions can consume only one ${samePair ? 'pair cooldown' : 'last author slot'}',
        () async {
          if (!samePair) await fill(9);
          final time = _start.add(const Duration(hours: 1));
          final contenders = [b, if (samePair) b else c];
          final outcomes = await _race(f, contenders, time);
          expect(outcomes, unorderedEquals([true, false]));
          // Read the committed allowance outside both racing transactions.
          expect(await _stored(f, time), samePair ? 1 : 10);
          final winner = contenders[outcomes.indexOf(true)];
          if (!samePair) {
            final loser = contenders[outcomes.indexOf(false)];
            // No author slot remains. As soon as one rolls out, the loser
            // can use it: its failed attempt did not start a cooldown.
            await _limited(f, loser, time);
            await _reserve(f, loser, _day(1));
            expect(await _stored(f, _day(1)), 10);
          }
          // After the daily limit clears only the winning pair is relevant.
          await _limited(f, winner, _day(2));
        },
      );
    }

    test(
      'rolling back the enclosing transaction restores the last slot and the pair cooldown',
      () async {
        await fill(9);
        final time = _start.add(const Duration(hours: 1));
        expect(await _stored(f, time), 9);
        final abort = StateError('abort the enclosing write');
        await expectLater(
          f.db.withTransaction<void>(() async {
            await _reserve(f, b, time);
            throw abort;
          }),
          throwsA(same(abort)),
        );
        expect(await _stored(f, time), 9);
        await _reserve(f, b, time);
        expect(await _stored(f, time), 10);
        await _limited(f, c, time);
      },
    );

    test(
      'reservation and link storage denies direct access and is not tracked by Hasura',
      () async {
        // Reconcile both ways, including an empty diff. A table created
        // through unrecognized DDL is still present in the catalog delta.
        expect(
          added,
          unorderedEquals(tableCreations),
          reason: 'Audit every table created since revision storage',
        );
        // This helper checks hasura/metadata.json for every table as well as
        // table and column ACLs and real non-owner CRUD attempts.
        await expectNoDirectGrants(f.pg, ['statement_revision', ...added]);
        await _reserve(f, b, _start);
        expect(await _stored(f, _start), 1);
      },
    );
  });
}

var _sequence = 0;

Future<StatementRevisionView> _write(
  StatementRepositoryPort store, {
  required String author,
  required String subject,
  String? requestId,
  bool reserve = false,
}) async {
  final request = await store.validateRequest(
    authorId: author,
    subjectId: subject,
    requestId: requestId,
  );
  expect(request?.beaconId, requestId);
  final key = 'submission-${++_sequence}';
  if (reserve) {
    await store.reserveSubmission(
      authorId: author,
      subjectId: subject,
      submissionKey: key,
    );
  }
  final ids = await store.create(
    authorId: author,
    subjectId: subject,
    text: 'Restored our archive.',
    submissionKey: key,
    requestId: requestId,
  );
  final saved = await store.readRevision(ids.revisionId);
  expect(saved, isNotNull, reason: 'Missing submitted revision');
  expect(saved!.statementId, ids.statementId);
  expect(saved.authorId, author);
  expect(saved.subjectId, subject);
  return saved;
}

// Probe a real write but leave it uncommitted. A validation must neither
// consume a slot nor influence later validations of the same ID.
Future<T> _probe<T>(
  StatementVisibilityFixture f,
  Future<T> Function() body,
) async {
  final abort = Exception('roll back probe');
  late T result;
  try {
    await f.db.withTransaction<void>(() async {
      result = await body();
      throw abort;
    });
  } on Exception catch (error) {
    if (!identical(error, abort)) rethrow;
  }
  return result;
}

Future<String?> _validate(StatementVisibilityFixture f, String? id) =>
    _probe(f, () async {
      final saved = await _write(f.store, author: a, subject: b, requestId: id);
      return saved.requestId;
    });

Future<void> _expectChoices(
  StatementVisibilityFixture f,
  List<SharedContext> expected,
) async {
  final choices = await f.store.sharedRequests(authorId: a, subjectId: b);
  expect(choices, unorderedEquals(expected));
  for (final choice in choices) {
    expect(await _validate(f, choice.beaconId), choice.beaconId);
  }
}

Future<(Type, int, String, String)> _rejection(
  StatementVisibilityFixture f,
  String id,
) async {
  try {
    await _validate(f, id);
    fail('Accepted a non-shared Request');
  } on ServerException catch (error) {
    if (error.code != '23503') rethrow;
    fail(
      'An unknown link reached the foreign key instead of a uniform domain rejection',
    );
  } on ExceptionBase catch (error) {
    final message = error.description;
    expect(message, isNotEmpty);
    for (final secret in [id, _shared.title, _other.title]) {
      expect(error.toString(), isNot(contains(secret)));
    }
    expect(
      message,
      isNot(
        matches(
          RegExp(
            r'\b(exists|deleted|draft|blocked|declined|participant|post)\b',
            caseSensitive: false,
          ),
        ),
      ),
    );
    return (
      error.runtimeType,
      error.code.codeNumber,
      message,
      error.toString(),
    );
  }
}

// Ignore only object and row identity. Compare all public data, including
// review, decidedAt and any future indicator of a hidden association.
Map<Symbol, Object?> _readerFields(StatementRevisionView row) {
  const varying = {#hashCode, #statementId, #revisionId};
  final instance = vm.reflect(row);
  return {
    for (final member in instance.type.instanceMembers.values)
      if (member.isGetter &&
          !member.isPrivate &&
          !varying.contains(member.simpleName))
        member.simpleName: instance.getField(member.simpleName).reflectee,
  };
}

Future<Candidate> _approved(
  StatementVisibilityFixture f,
  String? request,
) async {
  final ids = await f.store.create(
    authorId: a,
    subjectId: b,
    requestId: request,
    text: 'Restored our archive.',
    submissionKey: request ?? 'plain',
  );
  await f.store.decide(
    statementId: ids.statementId,
    revisionId: ids.revisionId,
    decision: 'approved',
  );
  return (authorId: a, subjectId: b, revisionId: ids.revisionId);
}

Future<void> _beacon(
  StatementVisibilityFixture f,
  SharedContext link, {
  String owner = d,
  BeaconKind kind = BeaconKind.request,
  BeaconStatus status = BeaconStatus.open,
}) async {
  final post = kind == BeaconKind.post;
  await f.pg.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at, expires_at)
VALUES ('${link.beaconId}', '$owner', '${post ? '' : link.title}', '',
        ${kind.value}, ${status.smallintValue}, false,
        ${status == BeaconStatus.draft ? 'NULL' : 'now()'},
        ${post ? "now() + interval '1 day'" : 'NULL'})
''');
}

Future<void> _participant(
  StatementVisibilityFixture f,
  SharedContext link,
  String person, {
  int role = BeaconParticipantRoleBits.helper,
  int access = RoomAccessBits.admitted,
}) => f.pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('${link.beaconId}', '$person', $role, $access)
''');

Future<void> _forward(
  StatementVisibilityFixture f,
  SharedContext link,
  String person,
) => f.pg.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('${link.beaconId}', '$d', '$person')
''');

Future<void> _sharedPair(
  StatementVisibilityFixture f,
  SharedContext link,
) async {
  await _beacon(f, link);
  await _participant(f, link, a);
  await _participant(f, link, b);
}

Future<void> _status(
  StatementVisibilityFixture f,
  SharedContext link,
  BeaconStatus status,
) async {
  final updated = await f.pg.execute('''
UPDATE public.beacon SET status = ${status.smallintValue}
WHERE id = '${link.beaconId}' RETURNING status
''');
  expect(updated.single.single, status.smallintValue);
}

Future<void> _excluded(
  StatementVisibilityFixture f,
  String person,
  _Excluded reason,
) async {
  final id = _other.beaconId;
  await _beacon(
    f,
    _other,
    owner: reason == _Excluded.draft || reason == _Excluded.deleted
        ? person
        : d,
    kind: reason == _Excluded.post ? BeaconKind.post : BeaconKind.request,
    status: switch (reason) {
      _Excluded.draft => BeaconStatus.draft,
      _Excluded.deleted => BeaconStatus.deleted,
      _ => BeaconStatus.open,
    },
  );
  await _participant(f, _other, person == a ? b : a);
  switch (reason) {
    case _Excluded.outsider:
      return;
    case _Excluded.watcher:
      await _participant(
        f,
        _other,
        person,
        role: BeaconParticipantRoleBits.watcher,
        access: RoomAccessBits.none,
      );
    case _Excluded.forwarded:
      await _forward(f, _other, person);
    case _Excluded.forwarder:
      await _participant(
        f,
        _other,
        person,
        role: BeaconParticipantRoleBits.forwarder,
        access: RoomAccessBits.none,
      );
    case _Excluded.pending:
    case _Excluded.declined:
      final declined = reason == _Excluded.declined;
      await _participant(
        f,
        _other,
        person,
        role: BeaconParticipantRoleBits.candidate,
        access: declined ? RoomAccessBits.none : RoomAccessBits.requested,
      );
      await f.pg.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES ('$id', '$person', ${declined ? 1 : 0})
''');
      if (declined) {
        await f.pg.execute('''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, reason)
VALUES ('HAdeclined001', '$id', '$person', '$d',
        ${HelpOfferAdmissionAction.decline.smallintValue}, 'Not a fit')
''');
      }
    case _Excluded.post:
      await _participant(
        f,
        _other,
        person,
        role: BeaconParticipantRoleBits.addressee,
      );
    case _Excluded.draft:
    case _Excluded.deleted:
      // Even the Request owner cannot link it in these states.
      return;
  }
}

Future<void> _revoke(
  StatementVisibilityFixture f,
  String person,
  _Revoked change,
) async {
  switch (change) {
    case _Revoked.blockedByOwner:
      await f.block(d, person);
    case _Revoked.blockedOwner:
      await f.block(person, d);
    case _Revoked.left:
    case _Revoked.removed:
      // Preserve content access via an independent edge. Losing the room
      // alone must invalidate the association, even for a continuing reader.
      await _forward(f, _shared, person);
      final access = change == _Revoked.left
          ? RoomAccessBits.left
          : RoomAccessBits.none;
      final changed = await f.pg.execute('''
UPDATE public.beacon_participant SET room_access = $access
WHERE beacon_id = '${_shared.beaconId}' AND user_id = '$person' RETURNING room_access
''');
      expect(changed.single.single, access);
  }
  final readable = await f.pg.execute(
    "SELECT public.beacon_can_read_content('${_shared.beaconId}', '$person')",
  );
  expect(
    readable.single.single,
    change == _Revoked.left || change == _Revoked.removed,
  );
}

Future<void> _expectVisibility(
  StatementVisibilityFixture f, {
  required bool visible,
}) async {
  final seen = await f.people.mutuallyVisiblePeerIds(
    viewerId: b,
    peerIds: [a],
    context: _profileContext,
  );
  expect(seen, visible ? {a} : <String>{});
}

// Observe the committed count without requiring a counter read API, raw
// identifiers or one row per reservation. Exhaust the remaining capacity on
// fresh pairs inside a transaction we roll back, including successful probes.
Future<int> _stored(StatementVisibilityFixture f, DateTime now) =>
    _probe(f, () async {
      for (final (accepted, person) in _probes.indexed) {
        try {
          await _reserve(f, person, now);
        } on RateLimitedException {
          return 10 - accepted;
        }
      }
      fail('A single author reserved more than ten fresh subjects in 24 hours');
    });

// Reserve and persist atomically; the raw storage primitive is also used
// independently by import-free revision storage and visibility fixtures.
Future<StatementRevisionView> _reserve(
  StatementVisibilityFixture f,
  String subject,
  DateTime time, {
  String author = a,
}) => withClock(
  Clock.fixed(time),
  () => f.db.withJoinedTransaction(
    () => _write(f.store, author: author, subject: subject, reserve: true),
  ),
);

Future<(String, int?)> _limited(
  StatementVisibilityFixture f,
  String subject,
  DateTime time,
) async {
  try {
    await _reserve(f, subject, time);
    fail('Reserved a submission while the allowance was exhausted');
  } on RateLimitedException catch (error) {
    return (error.toString(), error.retryAfterSeconds);
  }
}

// Ask the store about the same undecided revision at both instants. A trial
// decision is rolled back, so the first probe cannot close the second one.
Future<bool> _expired(
  StatementVisibilityFixture f,
  StatementRevisionView pending,
  DateTime time,
) => withClock(Clock.fixed(time), () async {
  try {
    await _probe(f, () async {
      await f.store.decide(
        statementId: pending.statementId,
        revisionId: pending.revisionId,
        decision: 'approved',
      );
      final current = await f.store.readRevision(pending.revisionId);
      expect(current!.decision, 'approved');
      return true;
    });
    return false;
  } on ExceptionBase {
    return true;
  }
});

// Measure the expiry transition on persisted data rather than prescribing
// member names on an author receipt. Compare both observations across histories.
Future<(bool, bool)> _expiryBoundary(
  StatementVisibilityFixture f,
  StatementRevisionView pending,
  DateTime deadline,
) async {
  final result = (
    await _expired(f, pending, deadline.subtract(_tick)),
    await _expired(f, pending, deadline),
  );
  expect(result, (false, true), reason: 'Pending until $deadline');
  return result;
}

Future<List<Object>> _history(
  StatementVisibilityFixture f,
  _History history,
) async {
  if (history != _History.invisible) await f.trust(a, b);
  if (history == _History.blocked) await f.block(b, a);
  await _expectVisibility(
    f,
    visible: history != _History.invisible && history != _History.blocked,
  );
  final ids = await _reserve(f, b, _start);
  // Observe both sides of the actual deadline while still pending. These
  // decision probes roll back, leaving the requested review history intact.
  final firstExpiry = await _expiryBoundary(f, ids, _day(30));
  switch (history) {
    case _History.approved:
    case _History.declined:
      await withClock(
        Clock.fixed(_start),
        () => f.store.decide(
          statementId: ids.statementId,
          revisionId: ids.revisionId,
          decision: history.name,
        ),
      );
    case _History.withdrawn:
      await f.store.withdraw(statementId: ids.statementId, actorId: a);
    case _History.lostVisibility:
      await f.disconnect(a, b);
      await _expectVisibility(f, visible: false);
    case _History.visible:
    case _History.invisible:
    case _History.blocked:
      break;
  }
  final current = (await f.store.readCurrent(ids.statementId))!;
  expect(current.withdrawnAt != null, history == _History.withdrawn);
  expect(current.decision, switch (history) {
    _History.approved || _History.declined => history.name,
    _ => null,
  });
  final during = _start.add(const Duration(hours: 1));
  final cooldown = await _limited(f, b, during);
  for (final subject in _targets.take(9)) {
    await _reserve(f, subject, during);
  }
  final breadth = await _limited(f, _targets[9], during);
  final before = await _limited(f, b, _day(7).subtract(_tick));
  final next = await _reserve(f, b, _day(7));
  final nextExpiry = await _expiryBoundary(f, next, _day(37));
  final beforeNext = await _limited(f, b, _day(14).subtract(_tick));
  await _reserve(f, b, _day(14));
  final pair = await _limited(f, b, _day(21));
  return [firstExpiry, cooldown, breadth, before, nextExpiry, beforeNext, pair];
}

// Start the attempts together on independent PostgreSQL transactions.
// A writer can either wait or reject immediately: only committed results matter.
Future<List<bool>> _race(
  StatementVisibilityFixture f,
  List<String> contenders,
  DateTime time,
) async {
  final ready = Completer<void>();
  final sessions = <int>{};
  Future<bool> attempt(String person) async {
    try {
      return await f.db.withTransaction(() async {
        final row = await f.db
            .customSelect('SELECT pg_backend_pid() AS pid')
            .getSingle();
        final pid = row.read<int>('pid');
        sessions.add(pid);
        if (sessions.length == 2) ready.complete();
        await ready.future.timeout(kStableStateWait);
        await _reserve(f, person, time);
        return true;
      });
    } on RateLimitedException {
      return false;
    }
  }

  final result = await Future.wait(
    contenders.map(attempt),
  ).timeout(kCompletionWait);
  expect(sessions, hasLength(2));
  return result;
}

Future<Set<String>> _tables(Connection pg) async => {
  for (final row in await pg.execute(
    "SELECT tablename FROM pg_tables WHERE schemaname = 'public'",
  ))
    row.single! as String,
};
