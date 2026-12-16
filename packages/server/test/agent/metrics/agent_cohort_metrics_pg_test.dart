@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../operation/agent_operation_pg_fixture.dart';

const _header =
    'grant_id,day,people_added,invites_prepared,invite_merges,'
    'requests_published,admissions,undos';
const _day1 = '2026-10-12';
const _day2 = '2026-10-13';
const _day3 = '2026-10-14';
const _name = 'Private Metrics Person';
const _inviteeName = 'Metrics invitee';
const _email = 'private-metrics-person@example.test';
const _title = 'Find a rehearsal venue';
const _description = 'We need a room with a piano on Tuesday.';
const _grantLabel = 'Private Metrics Grant';
const _people = 'tentura_people_add';
const _invites = 'tentura_invites_prepare';
const _publish = 'tentura_request_publish';
const _accept = 'tentura_offer_accept';
const _replayKey = 'add-private-address-book';
const _requestResultKey = 'request_id';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_AGENT_COHORT_METRICS_TEST_DB',
    defaultNamePrefix: 'tentura_test_agent_cohort_metrics',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late _Cohort cohort;
  late ProcessResult report;
  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
    final fixture = OperationPgFixture(target, session.writer);
    await fixture.seed();
    cohort = await _seedCohort(fixture);

    // A cast from timestamptz to date in this session would put all of the
    // shortly-after-midnight UTC events on the preceding calendar day.
    await fixture.query(
      'ALTER DATABASE "${target.databaseName}" SET timezone TO '
      "'America/Los_Angeles'",
    );
    final database = target.databaseEnv;
    report = await Process.run(
      'timeout',
      [
        '--kill-after=2s',
        '40s',
        Platform.resolvedExecutable,
        'run',
        'tool/agent_cohort_metrics.dart',
      ],
      environment: {
        'ENVIRONMENT': 'test',
        'POSTGRES_HOST': database.pgHost,
        'POSTGRES_PORT': '${database.pgPort}',
        'POSTGRES_DBNAME': database.pgDatabase,
        'POSTGRES_USERNAME': database.pgUsername,
        'POSTGRES_PASSWORD': database.pgPassword,
      },
    );
  });

  List<String> lines() {
    expect(report.exitCode, 0, reason: 'CLI stderr: ${report.stderr}');
    return const LineSplitter().convert(report.stdout as String);
  }

  String metric(String grant, String day, String column) {
    final csv = lines();
    expect(csv.first, _header);
    final row = csv
        .skip(1)
        .singleWhere((line) => line.startsWith('$grant,$day,'));
    return row.split(',')[_header.split(',').indexOf(column)];
  }

  test('prints the complete cohort CSV to stdout and exits successfully', () {
    expect(lines(), [
      _header,
      '${cohort.first},$_day1,3,2,0,2,1,0',
      '${cohort.first},$_day2,0,0,1,0,0,1',
      '${cohort.second},$_day1,0,1,0,0,0,0',
      '${cohort.second},$_day2,1,0,1,0,0,0',
    ]);
  });

  test(
    'people added counts created phantoms, not skipped people or contacts',
    () {
      expect(metric(cohort.first, _day1, 'people_added'), '3');
    },
  );

  test('invites prepared counts created phantom effects, not skipped ones', () {
    expect(metric(cohort.first, _day1, 'invites_prepared'), '2');
  });

  test(
    'invite merges count both invite origins on the merge day for the preparing grant',
    () {
      // The grants share an owner. A merge of the other grant's invite must not
      // count here, nor should manual, undone, uninvited or skipped-invite merges.
      for (final grant in [cohort.first, cohort.second]) {
        expect(metric(grant, _day1, 'invite_merges'), '0');
        expect(metric(grant, _day2, 'invite_merges'), '1');
      }
    },
  );

  test(
    'Requests published counts done publishes, not failed or pending publishes',
    () {
      expect(metric(cohort.first, _day1, 'requests_published'), '2');
    },
  );

  test('admissions count done accepts, not declines or failed accepts', () {
    expect(metric(cohort.first, _day1, 'admissions'), '1');
  });

  test(
    'counts an undo on the UTC day it happens, retaining the original effects',
    () {
      expect(metric(cohort.first, _day1, 'undos'), '0');
      expect(metric(cohort.first, _day2, 'undos'), '1');
      expect(metric(cohort.first, _day1, 'people_added'), '3');
    },
  );

  test('orders one row per grant and UTC day and omits all-zero days', () {
    expect(lines().skip(1).map((line) => line.split(',').take(2).join(',')), [
      '${cohort.first},$_day1',
      '${cohort.first},$_day2',
      '${cohort.second},$_day1',
      '${cohort.second},$_day2',
    ]);
  });

  test(
    'CSV exposes only grant ids, dates and counts, never personal data or payloads',
    () {
      final csv = lines();
      expect(csv.first, _header);
      expect(csv.skip(1), isNotEmpty);
      expect(
        csv.skip(1),
        everyElement(
          matches(
            r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12},\d{4}-\d{2}-\d{2}(,\d+){6}$',
          ),
        ),
      );
      // Include the owner and grant labels from OperationPgFixture.seed().
      for (final secret in [
        'Agent fixture owner',
        'Agent fixture',
        _inviteeName,
        _name,
        _email,
        _title,
        _description,
        _grantLabel,
        _replayKey,
        _requestResultKey,
        '{',
        '}',
        ...cohort.entityIds,
      ]) {
        expect(
          report.stdout,
          isNot(contains(secret)),
          reason: 'Unexpected private data or payload marker: $secret',
        );
      }
    },
  );
}

typedef _Cohort = ({String first, String second, List<String> entityIds});
typedef _Effect = ({String id, String kind, String outcome});

_Effect _phantom(String id, {String outcome = 'created'}) =>
    (id: id, kind: 'phantom', outcome: outcome);

Future<_Cohort> _seedCohort(OperationPgFixture fixture) async {
  final owner = fixture.userId;
  final otherGrant = await fixture.query(
    '''
INSERT INTO public.agent_grant
  (user_id, client_id, resource, scopes, policy, label, terms_version)
SELECT user_id, client_id, resource, scopes, policy, @label, terms_version
FROM public.agent_grant WHERE id = @grant::uuid
RETURNING id::text
''',
    {'grant': fixture.grantId, 'label': _grantLabel},
  );
  final grants = [fixture.grantId, otherGrant.single.single! as String]..sort();
  final first = grants.first;
  final second = grants.last;

  final people = List.generate(8, (_) => generateId('PH'));
  final request = generateId('B');
  final joiner = generateId('U');
  await fixture.query(
    '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @publicKey)
''',
    {'id': joiner, 'name': _inviteeName, 'publicKey': pgTestPublicKey('cm', 1)},
  );
  await fixture.query(
    '''
INSERT INTO public.beacon (id, user_id, title, description, status, published_at)
VALUES (@id, @owner, @title, @description, 0, @published::timestamptz)
''',
    {
      'id': request,
      'owner': owner,
      'title': _title,
      'description': _description,
      'published': '${_day1}T00:10:00Z',
    },
  );
  await withPgOwnerScopes(fixture.writer, [owner], (tx) async {
    for (final id in people) {
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name) VALUES (@id, @owner, @name)
'''),
        parameters: {'id': id, 'owner': owner, 'name': _name},
      );
    }
    await tx.execute(
      Sql.named('''
INSERT INTO public.phantom_contact_point
  (phantom_id, kind, value, match_hmac, hmac_key_version)
VALUES (@id, 'email', @email, decode(repeat('ab', 32), 'hex'), 1)
'''),
      parameters: {'id': people.first, 'email': _email},
    );

    for (final (person, origin, undone) in [
      (people[0], 1, false), // First grant prepared this invite.
      (people[1], 3, false), // Manual link despite a prepared invite.
      (people[2], 2, false), // No agent prepared an invite.
      (people[3], 2, false), // Only a skipped prepare effect.
      (
        people[0],
        2,
        true,
      ), // Earlier, reversed invite merge for an invited person.
      (people[4], 2, false), // Second grant prepared this invite.
    ]) {
      await tx.execute(
        Sql.named('''
INSERT INTO public.phantom_merge
  (id, phantom_id, owner_id, user_id, origin, undo, created_at, undone_at)
VALUES (@id, @phantom, @owner, @joiner, @origin, '{}'::jsonb,
        @created::timestamptz, @undone::timestamptz)
'''),
        parameters: {
          'id': generateId('PM'),
          'phantom': person,
          'owner': owner,
          'joiner': joiner,
          'origin': origin,
          'created': '${_day2}T00:${undone ? '05' : '10'}:00Z',
          'undone': undone ? '${_day2}T00:08:00Z' : null,
        },
      );
    }
  });

  Future<void> operation(
    String grant,
    String day,
    String tool,
    String key, {
    String state = 'done',
    String? undoneDay,
    Map<String, Object?> result = const {},
    List<_Effect> effects = const [],
  }) async {
    final keyParams = {'grant': grant, 'tool': tool, 'key': key};
    await fixture.query(
      '''
INSERT INTO public.agent_operation
  (grant_id, tool, operation_id, args_hash, state, result, fence, created_at, undone_at)
VALUES (@grant::uuid, @tool, @key, repeat('a', 64), @state, @result::jsonb,
        1, @created::timestamptz, @undone::timestamptz)
''',
      {
        ...keyParams,
        'state': state,
        'result': state == 'done' ? jsonEncode(result) : null,
        'created': '${day}T00:10:00Z',
        'undone': undoneDay == null ? null : '${undoneDay}T00:15:00Z',
      },
    );
    for (final (i, effect) in effects.indexed) {
      await fixture.query(
        '''
INSERT INTO public.agent_operation_effect
  (grant_id, tool, operation_id, chunk_index, effect_index, entity_kind, entity_id, outcome)
VALUES (@grant::uuid, @tool, @key, 0, @index, @kind, @entity, @outcome)
''',
        {
          ...keyParams,
          'index': i,
          'kind': effect.kind,
          'entity': effect.id,
          'outcome': effect.outcome,
        },
      );
    }
  }

  await operation(
    second,
    _day2,
    _people,
    _replayKey,
    effects: [_phantom(people[7])],
  );
  await operation(
    second,
    _day1,
    _invites,
    'prepare',
    effects: [_phantom(people[4])],
  );
  await operation(
    first,
    _day1,
    _people,
    _replayKey,
    undoneDay: _day2,
    effects: [
      _phantom(people[0]),
      _phantom(people[1]),
      _phantom(people[2]),
      _phantom(people[3], outcome: 'skipped'),
      (id: people[0], kind: 'contact', outcome: 'created'),
    ],
  );
  await operation(
    first,
    _day1,
    _invites,
    'prepare',
    effects: [
      _phantom(people[0]),
      _phantom(people[1]),
      _phantom(people[3], outcome: 'skipped'),
      (id: request, kind: 'request', outcome: 'created'),
    ],
  );
  await operation(
    first,
    _day1,
    _publish,
    'publish-first',
    result: {_requestResultKey: request},
  );
  await operation(first, _day1, _publish, 'publish-second');
  await operation(first, _day1, _publish, 'publish-failed', state: 'failed');
  await operation(
    first,
    _day1,
    _publish,
    'publish-pending',
    state: 'awaiting_confirmation',
  );
  await operation(first, _day1, _accept, 'accept-first');
  await operation(first, _day1, _accept, 'accept-failed', state: 'failed');
  await operation(first, _day1, 'tentura_offer_decline', 'decline-first');
  await operation(
    first,
    _day3,
    _publish,
    'failed-on-quiet-day',
    state: 'failed',
  );
  return (
    first: first,
    second: second,
    entityIds: [owner, joiner, request, ...people],
  );
}
