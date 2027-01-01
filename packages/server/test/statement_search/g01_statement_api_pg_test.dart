@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request, Response;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/migration/_migrations.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/help_offer_admission_event.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../support/disposable_pg_target.dart';
import '../support/session_database_di_harness.dart';
import '../support/statement_visibility_fixture.dart'
    show StatementVisibilityFixture;

/// A writes about B, C reads B's profile, D owns the Requests. An access
/// token only takes a hexadecimal account ID.
const a = 'U5a000000000a';
const b = 'U5a000000000b';
const c = 'U5a000000000c';
const d = 'U5a000000000d';

/// Who must see each other before C may read A's words about B.
const requiredPairs = [(b, a), (c, a), (c, b)];

typedef _Json = Map<String, Object?>;

/// What a signed-in client may send and select. A result without fields is
/// a bare acknowledgement.
typedef _Operation = ({
  bool mutation,
  Map<String, String> args,
  List<String> fields,
});

const _revision = {'revisionId': 'String!'};
const _submission = {'text': 'String!', 'submissionKey': 'String!'};
const _link = {'requestId': 'String'};
const _receiptFields = [
  'statementId',
  'revisionId',
  'subjectId',
  'receipt',
  'submittedAt',
  'expiresAt',
];
const _profileFields = [
  'statementId',
  'revisionId',
  'authorId',
  'subjectId',
  'text',
  'requestId',
  'requestTitle',
];
const _reviewFields = [..._profileFields, 'decision'];

/// The only operation that returns a note, and only to the statement's author.
const _responseDetail = 'statementResponseDetail';

const _operations = <String, _Operation>{
  'statementSubmit': (
    mutation: true,
    args: {'subjectId': 'String!', ..._submission, ..._link},
    fields: _receiptFields,
  ),
  'statementPublish': (
    mutation: true,
    args: {
      ..._submission,
      ..._link,
      'statementId': 'String',
      'baseRevisionId': 'String',
    },
    fields: _receiptFields,
  ),
  'statementEdit': (
    mutation: true,
    args: {
      'statementId': 'String!',
      'baseRevisionId': 'String!',
      ..._submission,
      ..._link,
    },
    fields: _receiptFields,
  ),
  'statementWithdraw': (
    mutation: true,
    args: {'statementId': 'String!'},
    fields: [],
  ),
  'statementDecide': (
    mutation: true,
    args: {..._revision, 'decision': 'String!', 'note': 'String'},
    fields: [],
  ),
  'statementRemove': (mutation: true, args: _revision, fields: []),
  'statementReport': (mutation: true, args: _revision, fields: []),
  'statementResponseReport': (mutation: true, args: _revision, fields: []),
  'statementOwnList': (
    mutation: false,
    args: {},
    fields: [
      'statementId',
      'revisionId',
      'subjectId',
      'text',
      'status',
      'submittedAt',
      'expiresAt',
      'requestId',
      'requestTitle',
    ],
  ),
  'statementSharedRequests': (
    mutation: false,
    args: {'subjectId': 'String!'},
    fields: ['id', 'title'],
  ),
  'statementReviewList': (mutation: false, args: {}, fields: _reviewFields),
  'statementReviewDetail': (
    mutation: false,
    args: _revision,
    fields: _reviewFields,
  ),
  _responseDetail: (
    mutation: false,
    args: {'responseId': 'String!'},
    fields: ['revisionId', 'subjectId', 'text', 'decision', 'note'],
  ),
  'statementProfileList': (
    mutation: false,
    args: {'subjectId': 'String!'},
    fields: _profileFields,
  ),
  'statementProfileDetail': (
    mutation: false,
    args: _revision,
    fields: _profileFields,
  ),
};

const _wrongId = '1001';
const _notFound = '1002';
const _conflict = '1003';
const _rateLimited = '1005';
const _stale = '1008';
const _unauthorized = '1102';

const _words = 'Repaired the archive — C++ and SQL.\n  Дважды.';
const _edited = 'Catalogued the archive.';
const _self = 'I restore manuscripts.';
const _selfEdited = 'I bind books.';
const _note = 'Thank you! Спасибо за помощь.';
const _unknownRevision = 'R0123456789ab';
const _unknownPerson = 'U5a00000000ff';
const _shared = (id: 'Bshared000001', title: 'Restore the reading room');
const _closed = (id: 'Bshared000002', title: 'Move the old catalogue');
const _private = [_words, _edited, _self, _selfEdited, _note];

typedef _Reply = ({int status, String raw, _Json? body});

extension on _Reply {
  List<_Json> get errors =>
      ((body?['errors'] as List<Object?>?) ?? const []).cast<_Json>();
  Object? get code => (errors.firstOrNull?['extensions'] as _Json?)?['code'];
}

/// The production route: middleware, controller, resolvers and domain cases.
final class _Api {
  _Api(this._handler);

  static final _origin = Uri.parse('http://127.0.0.1:2080');

  final Handler _handler;
  final _tokens = <String, String>{};

  /// Operations that returned data to a signed-in person at least once.
  final served = <String>{};

  Duration _elapsed = Duration.zero;

  /// Moves the server's clock, which its limits, expiries and tokens follow.
  set elapsed(Duration value) {
    _elapsed = value;
    _tokens.clear();
  }

  Duration get elapsed => _elapsed;

  Future<Response> _serve(Request request) async => withClock(
    Clock(() => DateTime.now().add(_elapsed)),
    () async => _handler(request),
  );

  Future<({String cookie, String jwt})> signIn(String account) async {
    final sessions = getIt<SessionCase>();
    final cookie =
        '${sessions.sessionCookieName()}='
        '${await sessions.createSession(accountId: account)}';
    final response = await _serve(
      Request(
        'POST',
        _origin.resolve('/api/v2/session/access-token'),
        headers: {'cookie': cookie},
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return (
      cookie: cookie,
      jwt: (jsonDecode(body) as _Json)['access_token']! as String,
    );
  }

  Future<void> signOut(String cookie) async {
    final response = await _serve(
      Request(
        'POST',
        _origin.resolve('/api/v2/session/logout'),
        headers: {'cookie': cookie},
      ),
    );
    expect(response.statusCode, 200);
  }

  Future<_Reply> query(
    String document, {
    _Json variables = const {},
    String? bearer,
  }) async {
    final response = await _serve(
      Request(
        'POST',
        _origin.resolve('/api/v2/graphql'),
        headers: {
          if (bearer != null) 'authorization': 'Bearer $bearer',
          'content-type': 'application/json',
        },
        body: jsonEncode({'query': document, 'variables': variables}),
      ),
    );
    final raw = await response.readAsString();
    return (
      status: response.statusCode,
      raw: raw,
      body: response.statusCode == 200 ? jsonDecode(raw) as _Json : null,
    );
  }

  Future<_Reply> send(String name, _Json variables, {String? bearer}) async {
    final operation = _operations[name]!;
    final declared = [
      for (final key in variables.keys) '\$$key: ${operation.args[key]!}',
    ].join(', ');
    final passed = [
      for (final key in variables.keys) '$key: \$$key',
    ].join(', ');
    final reply = await query(
      '${operation.mutation ? 'mutation' : 'query'}'
      '${declared.isEmpty ? '' : '($declared)'} { $name'
      '${passed.isEmpty ? '' : '($passed)'}'
      '${operation.fields.isEmpty ? '' : ' { ${operation.fields.join(' ')} }'}'
      ' }',
      variables: variables,
      bearer: bearer,
    );
    if (name != _responseDetail || reply.errors.isNotEmpty) {
      expect(reply.raw, isNot(contains(_note)), reason: name);
    }
    return reply;
  }

  Future<_Reply> as(String actor, String name, _Json variables) async => send(
    name,
    variables,
    bearer: _tokens[actor] ??= (await signIn(actor)).jwt,
  );

  Future<T> call<T extends Object>(
    String actor,
    String name, [
    _Json variables = const {},
  ]) async {
    final reply = await as(actor, name, variables);
    expect(reply.status, 200, reason: '$name: ${reply.raw}');
    expect(
      reply.errors,
      isEmpty,
      reason: '$name, server clock +$elapsed: ${reply.raw}',
    );
    final result = (reply.body!['data']! as _Json)[name];
    expect(result, isA<T>(), reason: '$name: ${reply.raw}');
    if (result == true || result is! bool) served.add(name);
    return result! as T;
  }

  Future<_Json> one(String actor, String name, _Json variables) async {
    final row = await call<_Json>(actor, name, variables);
    expect(row.keys, unorderedEquals(_operations[name]!.fields));
    return row;
  }

  Future<List<_Json>> list(
    String actor,
    String name, [
    _Json variables = const {},
  ]) async => (await call<List<Object?>>(actor, name, variables)).cast<_Json>();

  Future<void> done(String actor, String name, _Json variables) async =>
      expect(await call<bool>(actor, name, variables), isTrue, reason: name);

  Future<_Reply> refused(
    String actor,
    String name,
    _Json variables,
    String code,
  ) async {
    final reply = await denied(actor, name, variables);
    expect(reply.code, code, reason: '$name: ${reply.raw}');
    return reply;
  }

  /// Fails with any code, and without any protected text.
  Future<_Reply> denied(String actor, String name, _Json variables) async {
    final reply = await as(actor, name, variables);
    expect(reply.status, 200, reason: '$name: ${reply.raw}');
    expect(reply.errors, isNotEmpty, reason: '$name: ${reply.raw}');
    _expectAbsent(reply, [..._private, _shared.title, _closed.title]);
    return reply;
  }
}

void _expectAbsent(_Reply reply, Iterable<String> texts) {
  for (final text in texts) {
    // Compare with the encoded form, as the text contains a line break.
    final encoded = jsonEncode(text);
    expect(
      reply.raw,
      isNot(contains(encoded.substring(1, encoded.length - 1))),
    );
  }
}

DateTime _time(Object? value) {
  final time = DateTime.parse(value! as String);
  expect(time.isUtc, isTrue, reason: 'Ambiguous time: $value');
  return time;
}

/// A receipt or own row without what necessarily differs between two people.
_Json _anonymous(_Json row) => {
  ...row,
  'statementId': row['statementId'] is String,
  'revisionId': row['revisionId'] is String,
  'submittedAt': null,
  'expiresAt': _time(row['expiresAt']).difference(_time(row['submittedAt'])),
};

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_STATEMENT_API_TEST_DB',
    defaultNamePrefix: 'tentura_test_statement_api',
    useDevBindings: true,
  );

  late StatementVisibilityFixture f;
  late _Api api;
  late List<String> storage;
  var keys = 0;

  setUpAll(() async {
    final session = await setUpDisposablePgWriter(target: target);
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    f = StatementVisibilityFixture(session);
    addTearDown(
      () => tearDownDisposablePgWriter(session: session, drift: f.db),
    );
    final tables = await f.pg.execute(r'''
SELECT tablename FROM pg_tables WHERE schemaname = 'public'
  AND (tablename IN ('attributed_statement', 'complaint')
       OR tablename LIKE 'statement\_%')
ORDER BY 1
''');
    storage = [for (final row in tables) row.single! as String];
    expect(
      storage,
      containsAll([
        'statement_decision',
        'statement_response',
        'statement_report_copy',
        'complaint',
      ]),
      reason: 'Storage changed: adapt the row readers of this suite',
    );
    // Only reciprocal explicit votes here. The score path has its own MR suite.
    await f.pg.execute('DROP EXTENSION IF EXISTS pgmer2 CASCADE');
    await f.pg.execute(
      'DROP FUNCTION IF EXISTS public.mr_mutual_scores(text, text)',
    );
    addTearDown(() async {
      getIt.skipDoubleRegistration = false;
      await getIt.reset();
    });
    await configureSessionDatabaseTestGraph(target.databaseEnv);
    addTearDown(getIt<TenturaDb>().close);
    api = _Api((await getIt.getAsync<RootRouter>()).routeHandler());
  });

  Future<void> reset() async {
    await f.pg.execute('TRUNCATE public."user" CASCADE');
    await f.pg.execute('DELETE FROM public.person_visible_set_cache');
    await f.insertUsers([a, b, c, d]);
    // Report copies deliberately survive deletion of both people.
    await f.pg.execute(
      'TRUNCATE ${storage.map((t) => 'public."$t"').join(', ')} CASCADE',
    );
    api.elapsed = Duration.zero;
    for (final (left, right) in requiredPairs) {
      await f.trust(left, right);
    }
  }

  setUp(reset);

  Future<Map<String, List<String>>> snapshot() async => {
    for (final table in storage)
      table: [
        for (final row in await f.pg.execute(
          'SELECT to_jsonb(t)::text FROM public."$table" t ORDER BY 1',
        ))
          row.single! as String,
      ],
  };

  // No operation counts rows, so "no second row" is read from storage. These
  // four readers are the only places that name its columns.
  Future<List<List<Object?>>> stored(String columns, String table) async => [
    for (final row in await f.pg.execute(
      'SELECT $columns FROM public.$table ORDER BY 1',
    ))
      row.toList(),
  ];

  Future<List<List<Object?>>> decisions() =>
      stored('revision_id, decision', 'statement_decision');
  Future<List<List<Object?>>> returnNotes() =>
      stored('revision_id, body', 'statement_response');
  Future<List<List<Object?>>> copies() =>
      stored('revision_id, kind, body', 'statement_report_copy');
  Future<List<List<Object?>>> complaints() => stored('user_id', 'complaint');

  void advanceWeek() => api.elapsed += const Duration(days: 7, minutes: 1);

  Future<_Json> submit({
    String author = a,
    String subject = b,
    String text = _words,
    String? key,
    String? request,
  }) => api.one(author, 'statementSubmit', {
    'subjectId': subject,
    'submissionKey': key ?? 'key-${++keys}',
    'text': text,
    'requestId': ?request,
  });

  Future<_Json> publish({
    String author = b,
    String text = _self,
    String? key,
    _Json? base,
  }) => api.one(author, 'statementPublish', {
    'submissionKey': key ?? 'key-${++keys}',
    'text': text,
    if (base != null) ...{
      'statementId': base['statementId'],
      'baseRevisionId': base['revisionId'],
    },
  });

  _Json revising(_Json base, {String text = _edited}) => {
    'statementId': base['statementId'],
    'baseRevisionId': base['revisionId'],
    'text': text,
    'submissionKey': 'key-${++keys}',
  };

  _Json only(_Json row) => {'revisionId': row['revisionId']};

  Future<_Json> edit(_Json base) async {
    advanceWeek();
    return api.one(a, 'statementEdit', revising(base));
  }

  Future<void> withdraw(_Json row, [String author = a]) => api.done(
    author,
    'statementWithdraw',
    {'statementId': row['statementId']},
  );

  _Json decision(_Json row, String outcome, [String? note]) => {
    ...only(row),
    'decision': outcome,
    'note': ?note,
  };

  Future<void> decide(_Json row, String outcome, [String? note]) =>
      api.done(b, 'statementDecide', decision(row, outcome, note));

  Future<_Json> approved({String? request}) async {
    final row = await submit(request: request);
    await decide(row, 'approved');
    return row;
  }

  Future<List<_Json>> own([String author = a]) =>
      api.list(author, 'statementOwnList');
  Future<List<_Json>> reviews([String subject = b]) =>
      api.list(subject, 'statementReviewList');
  Future<List<_Json>> profile([String viewer = c, String subject = b]) =>
      api.list(viewer, 'statementProfileList', {'subjectId': subject});

  Matcher shown(
    _Json receipt, {
    String author = a,
    String subject = b,
    String text = _words,
    ({String id, String title})? request,
  }) => equals({
    'statementId': receipt['statementId'],
    'revisionId': receipt['revisionId'],
    'authorId': author,
    'subjectId': subject,
    'text': text,
    'requestId': request?.id,
    'requestTitle': request?.title,
  });

  Matcher reviewed(
    _Json receipt, {
    String? decision,
    String text = _words,
    ({String id, String title})? request,
  }) => equals({
    'statementId': receipt['statementId'],
    'revisionId': receipt['revisionId'],
    'authorId': a,
    'subjectId': b,
    'text': text,
    'requestId': request?.id,
    'requestTitle': request?.title,
    'decision': decision,
  });

  Future<_Reply> hidden(String actor, String name, _Json receipt) =>
      api.refused(actor, name, only(receipt), _notFound);

  Future<void> offProfile(_Json receipt) async {
    expect(
      (await profile()).map((row) => row['revisionId']),
      isNot(contains(receipt['revisionId'])),
    );
    final actual = await hidden(c, 'statementProfileDetail', receipt);
    final unknown = await hidden(c, 'statementProfileDetail', {
      'revisionId': _unknownRevision,
    });
    // An error may repeat the ID that was asked for, but nothing else differs.
    expect(
      actual.raw.replaceAll(receipt['revisionId']! as String, 'ID'),
      unknown.raw.replaceAll(_unknownRevision, 'ID'),
    );
  }

  Future<void> onProfile(
    _Json receipt, {
    String author = a,
    String subject = b,
    String text = _words,
    ({String id, String title})? request,
  }) async {
    final expected = shown(
      receipt,
      author: author,
      subject: subject,
      text: text,
      request: request,
    );
    expect(await profile(c, subject), contains(expected));
    expect(await api.one(c, 'statementProfileDetail', only(receipt)), expected);
  }

  Future<void> underReview(
    _Json receipt, {
    String? decision,
    String text = _words,
    ({String id, String title})? request,
  }) async {
    final expected = reviewed(
      receipt,
      decision: decision,
      text: text,
      request: request,
    );
    expect(await reviews(), [expected]);
    expect(await api.one(b, 'statementReviewDetail', only(receipt)), expected);
  }

  Future<void> offReview(_Json receipt) async {
    expect(await reviews(), isEmpty);
    await hidden(b, 'statementReviewDetail', receipt);
  }

  Future<void> beacon(
    ({String id, String title}) request, {
    BeaconKind kind = BeaconKind.request,
    BeaconStatus status = BeaconStatus.open,
    int daysAgo = 1,
  }) => f.pg.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, created_at, published_at, expires_at)
VALUES ('${request.id}', '$d', '${request.title}', '', ${kind.value},
        ${status.smallintValue}, false, now() - interval '$daysAgo days', now(),
        ${kind == BeaconKind.post ? "now() + interval '1 day'" : 'NULL'})
''');

  Future<void> participant(
    String request,
    String person, {
    int role = BeaconParticipantRoleBits.helper,
    int access = RoomAccessBits.admitted,
  }) => f.pg.execute('''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$request', '$person', $role, $access)
''');

  Future<void> participation(String person, int access) => f.pg.execute('''
UPDATE public.beacon_participant SET room_access = $access
WHERE beacon_id = '${_shared.id}' AND user_id = '$person'
''');

  Future<void> forward(String request, String person) => f.pg.execute('''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES ('$request', '$d', '$person')
''');

  Future<void> sharedRequest() async {
    await beacon(_shared);
    for (final person in [a, b]) {
      await participant(_shared.id, person);
    }
  }

  test('malformed statement IDs never reach storage as a NUL byte', () async {
    const bad = 'id\u0000suffix';
    const revision = {'revisionId': bad};
    await api.refused(b, 'statementDecide', {
      ...revision,
      'decision': 'approved',
    }, _wrongId);
    for (final name in [
      'statementRemove',
      'statementReport',
      'statementResponseReport',
      'statementReviewDetail',
      'statementProfileDetail',
    ]) {
      await api.refused(b, name, revision, _wrongId);
    }
    await api.refused(a, _responseDetail, {'responseId': bad}, _wrongId);
    for (final name in ['statementProfileList', 'statementSharedRequests']) {
      await api.refused(a, name, {'subjectId': bad}, _wrongId);
    }
    const submission = {'text': _words, 'submissionKey': 'initial'};
    await api.refused(a, 'statementSubmit', {
      ...submission,
      'subjectId': b,
      'requestId': bad,
    }, _wrongId);
    await api.refused(a, 'statementPublish', {
      ...submission,
      'submissionKey': bad,
    }, _wrongId);
    await api.refused(a, 'statementEdit', {
      ...submission,
      'statementId': bad,
      'baseRevisionId': 'original',
    }, _wrongId);
    await api.refused(a, 'statementWithdraw', {'statementId': bad}, _wrongId);
    expect(await own(), isEmpty);
  });

  test('oversized submission keys fail as input, not index errors', () async {
    // Unlike a long repeated character this does not compress into one entry.
    final random = Random(77);
    final key = base64Encode(List.generate(4096, (_) => random.nextInt(256)));
    await api.refused(a, 'statementSubmit', {
      'subjectId': b,
      'submissionKey': key,
      'text': _words,
    }, _wrongId);
    expect(await own(), isEmpty);
  });

  test('submission keys are bounded by UTF-8 bytes, not code points', () async {
    final key = '🙂' * 512;
    final receipt = await submit(key: key);
    expect(await submit(key: key), receipt);
    await api.refused(a, 'statementSubmit', {
      'subjectId': b,
      'submissionKey': '${key}x',
      'text': _words,
    }, _wrongId);
    expect(await own(), hasLength(1));
  });

  group('statement text length', () {
    final maximum = '🙂' * 2048;
    final tooLong = '$maximum🙂';

    test('a submission preserves 2048 code points and refuses 2049', () async {
      final receipt = await submit(text: maximum);
      final item = (await own()).single;
      expect(item['revisionId'], receipt['revisionId']);
      expect(item['text'], maximum);

      advanceWeek();
      await api.refused(a, 'statementSubmit', {
        'subjectId': b,
        'submissionKey': 'overlong-submission',
        'text': tooLong,
      }, _wrongId);
    });

    test(
      'a first self-description accepts 2048 code points and refuses 2049',
      () async {
        final receipt = await publish(author: a, text: maximum);
        expect(receipt['receipt'], 'published');
        await onProfile(receipt, subject: a, text: maximum);
        await api.refused(a, 'statementPublish', {
          'submissionKey': 'overlong-first-publication',
          'text': tooLong,
        }, _wrongId);
      },
    );

    test(
      'an overlong self-edit leaves the original wording on the profile',
      () async {
        final original = await publish(author: a);
        await api.refused(
          a,
          'statementPublish',
          revising(original, text: tooLong),
          _wrongId,
        );
        final item = (await own()).single;
        expect(item['revisionId'], original['revisionId']);
        expect(item['text'], _self);
        expect(await profile(c, a), [shown(original, subject: a, text: _self)]);
        await onProfile(original, subject: a, text: _self);
      },
    );
  });

  test(
    'the thirty-first self-publication reports a rate limit over GraphQL',
    () async {
      var latest = await publish(author: a);
      for (var i = 1; i < 30; i++) {
        latest = await publish(author: a, base: latest, text: 'Wording $i');
        expect(latest['receipt'], 'published');
      }
      await api.refused(a, 'statementPublish', revising(latest), _rateLimited);
    },
  );

  group('submitting and publishing', () {
    test('a submission returns a thirty-day receipt and reaches only the '
        'subject, for review', () async {
      final before = DateTime.timestamp();
      final receipt = await submit();
      final submittedAt = _time(receipt['submittedAt']);
      expect(receipt['receipt'], 'submitted');
      expect(receipt['subjectId'], b);
      expect(receipt['statementId'], isNotEmpty);
      expect(receipt['revisionId'], isNotEmpty);
      expect(
        submittedAt.difference(before).abs(),
        lessThan(const Duration(minutes: 1)),
      );
      expect(
        _time(receipt['expiresAt']).difference(submittedAt),
        const Duration(days: 30),
      );
      await underReview(receipt);
      await offProfile(receipt);
    });

    test('repeating a submission key returns the same receipt; another key '
        'for the same person creates another card immediately', () async {
      final receipt = await submit(key: 'first');
      final saved = await snapshot();
      expect(await submit(key: 'first'), receipt);
      expect(await snapshot(), saved);
      final again = {
        'subjectId': b,
        'text': _edited,
        'submissionKey': 'second',
      };
      final next = await api.one(a, 'statementSubmit', again);
      expect(next['revisionId'], isNot(receipt['revisionId']));
    });

    test('a self-description is published once, without an expiry, and is '
        'readable at once on the profile of its author only', () async {
      final receipt = await publish(author: a, key: 'self');
      expect(receipt['receipt'], 'published');
      expect(receipt['subjectId'], a);
      expect(receipt['expiresAt'], isNull);
      _time(receipt['submittedAt']);
      await onProfile(receipt, subject: a, text: _self);
      expect(await profile(), isEmpty);
      final saved = await snapshot();
      expect(await publish(author: a, key: 'self'), receipt);
      expect(await snapshot(), saved);
    });
  });

  group('editing and withdrawing', () {
    for (final outcome in ['declined', 'approved']) {
      test('only approval publishes edited wording: $outcome', () async {
        final first = await approved();
        final next = await edit(first);
        Future<void> checkOwn(String? decision, Object? earlier) async {
          final reply = await api.query(
            '{ statementOwnList { revisionId text decision earlierPublishedRevisionId } }',
            bearer: (await api.signIn(a)).jwt,
          );
          expect((reply.body!['data']! as _Json)['statementOwnList'], [
            {
              ...only(next),
              'text': _edited,
              'decision': decision,
              'earlierPublishedRevisionId': earlier,
            },
          ]);
        }

        await checkOwn(null, first['revisionId']);
        expect(
          await reviews(),
          unorderedEquals([
            reviewed(first, decision: 'approved'),
            reviewed(next, text: _edited),
          ]),
        );
        expect(await profile(b), [shown(first)]);
        expect(await profile(), [shown(first)]);
        await onProfile(first);
        await offProfile(next);
        await hidden(c, 'statementReviewDetail', next);
        await api.refused(a, 'statementEdit', revising(first), _stale);
        await decide(next, outcome);
        if (outcome == 'approved') {
          await checkOwn(outcome, null);
          await offProfile(first);
          await onProfile(next, text: _edited);
          await hidden(b, 'statementRemove', first);
          await api.done(b, 'statementRemove', only(next));
          expect(await profile(), isEmpty);
        } else {
          await checkOwn(outcome, first['revisionId']);
          await underReview(first, decision: 'approved');
          await onProfile(first);
          await offProfile(next);
          await withdraw(next);
          expect(await own(), isEmpty);
          expect(await reviews(), isEmpty);
          await offProfile(first);
          await offProfile(next);
        }
      });
    }

    test(
      'removing the published version leaves the new review intact',
      () async {
        final first = await approved();
        final next = await edit(first);
        await api.done(b, 'statementRemove', only(first));
        expect(await profile(), isEmpty);
        await underReview(next, text: _edited);
        await decide(next, 'approved');
        await onProfile(next, text: _edited);
      },
    );

    test('an edit of a self-description replaces its text at once', () async {
      final first = await publish();
      final second = await publish(text: _selfEdited, base: first);
      expect(second['statementId'], first['statementId']);
      expect(second['revisionId'], isNot(first['revisionId']));
      expect(second['receipt'], 'published');
      expect(await profile(), [shown(second, author: b, text: _selfEdited)]);
      await offProfile(first);
    });

    test('a withdrawn statement leaves every list, even when its subject has '
        'blocked the author', () async {
      for (final (blocked, state) in [
        (false, 'pending'),
        (false, 'approved'),
        (true, 'approved'),
      ]) {
        await reset();
        final receipt = state == 'approved' ? await approved() : await submit();
        expect(await own(), hasLength(1));
        await underReview(
          receipt,
          decision: state == 'approved' ? state : null,
        );
        if (blocked) await f.block(b, a);
        await withdraw(receipt);
        expect(await own(), isEmpty, reason: '$state, blocked: $blocked');
        // The words must be gone, not just hidden by the block.
        if (blocked) await f.unblock(b, a);
        await offReview(receipt);
        await offProfile(receipt);
      }
    });

    test('a withdrawn self-description leaves the profile', () async {
      final receipt = await publish();
      await onProfile(receipt, author: b, text: _self);
      await withdraw(receipt, b);
      expect(await own(b), isEmpty);
      await offProfile(receipt);
    });
  });

  group('what an author learns', () {
    test(
      'new clients see both decisions; legacy silent declines stay private',
      () async {
        Future<Map<String, Object?>> answers() async {
          final result = await api.query(
            '{ statementOwnList { revisionId decision } }',
            bearer: (await api.signIn(a)).jwt,
          );
          final data = result.body!['data']! as _Json;
          return {
            for (final row in (data['statementOwnList']! as List).cast<_Json>())
              row['revisionId']! as String: row['decision'],
          };
        }

        final silent = await submit();
        final noted = await submit();
        final accepted = await approved();
        await decide(silent, 'declined');
        await decide(noted, 'declined', 'Please correct the date.');
        expect(await answers(), {
          silent['revisionId']: 'declined',
          noted['revisionId']: 'declined',
          accepted['revisionId']: 'approved',
        });
        // Reconstruct the old schema and receipts, then run the real upgrade.
        await f.pg.execute(
          'DELETE FROM public.statement_response WHERE body IS NULL',
        );
        await f.pg.execute(
          'ALTER TABLE public.statement_response ALTER COLUMN body SET NOT NULL',
        );
        await f.pg.execute(
          'ALTER TABLE public.statement_decision DROP COLUMN shared_with_author',
        );
        for (final sql in m0444.statements) {
          await f.pg.execute(sql);
        }
        expect(await answers(), {
          silent['revisionId']: null,
          noted['revisionId']: 'declined',
          accepted['revisionId']: 'approved',
        });
      },
    );

    test('the own list has the current statements, newest first, with status, '
        'times and the shared Request', () async {
      await sharedRequest();
      // The order follows the server's clock, so no two rows share a time.
      void nextMinute() => api.elapsed += const Duration(minutes: 1);
      await submit(author: c, text: _edited);
      final withdrawn = await submit(subject: d);
      nextMinute();
      final linked = await submit(request: _shared.id);
      nextMinute();
      final other = await submit(subject: c, text: _edited);
      nextMinute();
      final self = await publish(author: a);
      await withdraw(withdrawn);
      _Json row(_Json receipt, String text, {bool link = false}) => {
        for (final MapEntry(:key, :value) in receipt.entries)
          if (key != 'receipt') key: value,
        'status': receipt['receipt'],
        'text': text,
        'requestId': link ? _shared.id : null,
        'requestTitle': link ? _shared.title : null,
      };
      expect(await own(), [
        row(self, _self),
        row(other, _edited),
        row(linked, _words, link: true),
      ]);
      final edited = await edit(other);
      expect(await own(), [
        row(edited, _edited),
        row(self, _self),
        row(linked, _words, link: true),
      ]);
    });

    test('receipts, retries, refusals and own rows are the same whatever the '
        'subject sees or decides', () async {
      final observed = <String, Object>{};
      // The five subject states of the frozen submission contract. All but the
      // invisible subject start mutually visible with the author.
      for (final (state, prepare, react)
          in <
            (
              String,
              Future<void> Function()?,
              Future<void> Function(_Json receipt)?,
            )
          >[
            (
              'visible',
              null,
              // Opening the review is the most a subject does undecided.
              (receipt) => api.one(b, 'statementReviewDetail', only(receipt)),
            ),
            ('invisible', () => f.disconnect(a, b), null),
            ('blocked', () => f.block(b, a), null),
            (
              'declinedWithoutNote',
              null,
              (receipt) => decide(receipt, 'declined'),
            ),
            ('undecided', null, null),
          ]) {
        await reset();
        await prepare?.call();
        final receipt = await submit(key: 'same');
        // The states really differ for the subject, before and after reacting.
        expect(
          await reviews(),
          hasLength(prepare == null ? 1 : 0),
          reason: state,
        );
        await react?.call(receipt);
        if (state == 'declinedWithoutNote') {
          expect(await reviews(), isEmpty, reason: state);
        }
        final retry = await submit(key: 'same');
        expect(retry, receipt, reason: state);
        final row = (await own()).single;
        expect(
          row.keys,
          unorderedEquals(_operations['statementOwnList']!.fields),
        );
        final revised = await edit(receipt);
        observed[state] = [
          _anonymous(receipt),
          _anonymous(retry),
          _anonymous(row),
          _anonymous(revised),
          _anonymous((await own()).single),
        ];
      }
      for (final MapEntry(key: state, value: seen) in observed.entries) {
        expect(seen, observed['undecided'], reason: state);
      }
    });
  });

  group('shared Requests', () {
    const post = (id: 'Bexcluded0001', title: '');
    const forwarded = (id: 'Bexcluded0002', title: 'Only forwarded');
    const pending = (id: 'Bexcluded0003', title: 'Pending offer');
    const declined = (id: 'Bexcluded0004', title: 'Declined offer');

    setUp(() async {
      await beacon(_shared, daysAgo: 3);
      await beacon(_closed, daysAgo: 2);
      for (final request in [_shared, _closed]) {
        await participant(request.id, a);
        await participant(request.id, b);
      }
      await f.pg.execute('''
UPDATE public.beacon SET status = ${BeaconStatus.closed.smallintValue}
WHERE id = '${_closed.id}'
''');
      await beacon(post, kind: BeaconKind.post);
      await participant(post.id, a);
      await participant(post.id, b);
      for (final request in [forwarded, pending, declined]) {
        await beacon(request);
        await participant(request.id, a);
      }
      await forward(forwarded.id, b);
      for (final request in [pending, declined]) {
        final refused = request == declined;
        await participant(
          request.id,
          b,
          role: BeaconParticipantRoleBits.candidate,
          access: refused ? RoomAccessBits.none : RoomAccessBits.requested,
        );
        await f.pg.execute('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status)
VALUES ('${request.id}', '$b', ${refused ? 1 : 0})
''');
      }
      await f.pg.execute('''
INSERT INTO public.beacon_help_offer_admission_event
  (id, beacon_id, offer_user_id, actor_user_id, action, reason)
VALUES ('HAdeclined001', '${declined.id}', '$b', '$d',
        ${HelpOfferAdmissionAction.decline.smallintValue}, 'Not a fit')
''');
    });

    test('the author can choose open and closed Requests that both took part '
        'in, newest first', () async {
      Future<List<_Json>> choices(String subject) =>
          api.list(a, 'statementSharedRequests', {'subjectId': subject});
      final expected = [
        {'id': _closed.id, 'title': _closed.title},
        {'id': _shared.id, 'title': _shared.title},
      ];
      expect(await choices(b), expected);
      expect(await choices(_unknownPerson), isEmpty);
      expect(await choices(c), isEmpty);
      await participation(b, RoomAccessBits.left);
      expect(await choices(b), [expected.first]);
    });

    test('a link outside that list is refused and saves nothing', () async {
      final before = await snapshot();
      for (final id in [
        post.id,
        forwarded.id,
        pending.id,
        declined.id,
        'Bmissing00001',
        'https://example.invalid/request',
      ]) {
        await api.refused(a, 'statementSubmit', {
          'subjectId': b,
          'text': _words,
          'submissionKey': 'linked',
          'requestId': id,
        }, _wrongId);
        expect(await snapshot(), before, reason: id);
      }
      // The refused attempts consumed neither the key nor the allowance.
      final saved = await submit(key: 'linked', request: _closed.id);
      await underReview(saved, request: _closed);
    });
  });

  group('review by the subject', () {
    test('pending and approved revisions disappear while the author is hidden '
        'and return unchanged', () async {
      for (final state in ['pending', 'approved']) {
        await reset();
        final receipt = await submit();
        if (state == 'approved') await decide(receipt, state);
        final decision = state == 'approved' ? state : null;
        await underReview(receipt, decision: decision);
        for (final (hide, restore) in [
          (() => f.disconnect(a, b), () => f.trust(a, b)),
          (() => f.block(a, b), () => f.unblock(a, b)),
          (() => f.block(b, a), () => f.unblock(b, a)),
        ]) {
          await hide();
          await offReview(receipt);
          await restore();
          await underReview(receipt, decision: decision);
        }
      }
    });

    for (final outcome in ['approved', 'declined']) {
      for (final note in [null, _note]) {
        final label = note == null ? 'without a note' : 'with a note';
        test('$outcome $label takes effect once and cannot be changed by a '
            'retry', () async {
          final receipt = await submit();
          await decide(receipt, outcome, note);
          Future<void> check() async {
            // Old clients request status without decision, new ones ask for both.
            expect((await own()).single['status'], 'submitted');
            final reply = await api.query(
              'query { statementOwnList { status decision } }',
              bearer: (await api.signIn(a)).jwt,
            );
            expect(reply.body?['data'], {
              'statementOwnList': [
                {'status': 'submitted', 'decision': outcome},
              ],
            });
            expect(await decisions(), [
              [receipt['revisionId'], outcome],
            ]);
            expect(await returnNotes(), [
              [receipt['revisionId'], note],
            ]);
            if (outcome == 'approved') {
              await underReview(receipt, decision: outcome);
              await onProfile(receipt);
            } else {
              await offReview(receipt);
              await offProfile(receipt);
            }
          }

          await check();
          final saved = await snapshot();
          await decide(receipt, outcome, note);
          expect(await snapshot(), saved);
          for (final changed in [
            decision(
              receipt,
              outcome == 'approved' ? 'declined' : 'approved',
              note,
            ),
            decision(receipt, outcome, 'Another message'),
            if (note != null) decision(receipt, outcome),
          ]) {
            await api.refused(b, 'statementDecide', changed, _conflict);
            expect(await snapshot(), saved);
          }
          await check();
        });
      }
    }

    test('an unsupported decision is refused and stores nothing', () async {
      final receipt = await submit();
      final before = await snapshot();
      // The code every V2 operation gives for an unknown wire value.
      await api.refused(
        b,
        'statementDecide',
        decision(receipt, 'maybe', _note),
        _wrongId,
      );
      expect(await snapshot(), before);
      await underReview(receipt);
    });

    test('the subject can remove an approved statement, not a pending '
        'one', () async {
      final receipt = await submit();
      final before = await snapshot();
      await hidden(b, 'statementRemove', receipt);
      expect(await snapshot(), before);
      await underReview(receipt);
      await decide(receipt, 'approved');
      await onProfile(receipt);
      await api.done(b, 'statementRemove', only(receipt));
      await offReview(receipt);
      await offProfile(receipt);
    });
  });

  group('the profile', () {
    for (final viewer in [a, b]) {
      test(
        'Activity approval publishes only the current revision for $viewer',
        () async {
          final first = await submit();
          expect(await profile(viewer), isEmpty);
          await decide(first, 'approved');
          await underReview(first, decision: 'approved');
          expect(await own(b), isEmpty, reason: 'B did not write this');
          expect(await profile(viewer), [shown(first)]);
          expect(
            await api.one(viewer, 'statementProfileDetail', only(first)),
            shown(first),
          );
          await withdraw(first);
          final next = await submit(text: _edited);
          expect(await profile(viewer), isEmpty);
          await hidden(viewer, 'statementProfileDetail', first);
          await decide(next, 'approved');
          expect(await profile(viewer), [shown(next, text: _edited)]);
          await f.block(b, a);
          expect(await profile(viewer), isEmpty);
          await f.unblock(b, a);
          expect(await profile(viewer), [shown(next, text: _edited)]);
          await withdraw(next);
          expect(await profile(viewer), isEmpty);
          advanceWeek();
          final declined = await submit();
          await decide(declined, 'declined');
          expect(await profile(viewer), isEmpty);
          await hidden(viewer, 'statementProfileDetail', declined);
        },
      );
    }

    test('shows attributed statements and the self-description only while '
        'every pair involved sees each other', () async {
      final written = await approved();
      final self = await publish();
      final both = [shown(written), shown(self, author: b, text: _self)];
      expect(await profile(), unorderedEquals(both));
      await onProfile(written);
      await onProfile(self, author: b, text: _self);

      for (final (left, right) in requiredPairs) {
        for (final (hide, restore) in [
          (() => f.disconnect(left, right), () => f.trust(left, right)),
          (() => f.block(left, right), () => f.unblock(left, right)),
          (() => f.block(right, left), () => f.unblock(right, left)),
        ]) {
          await hide();
          final reason = '$left and $right';
          final subjectVisible = (left, right) != (c, b);
          expect(
            await profile(),
            subjectVisible ? [both.last] : isEmpty,
            reason: reason,
          );
          await offProfile(written);
          if (!subjectVisible) await offProfile(self);
          await restore();
          expect(await profile(), unorderedEquals(both), reason: reason);
        }
      }
      for (final party in [a, b]) {
        expect(await profile(party), unorderedEquals(both));
      }
      // An outsider sees nobody involved.
      expect(await profile(d), isEmpty);
    });

    test('pending, declined, superseded, removed and withdrawn revisions are '
        'indistinguishable from unknown ones', () async {
      final live = await approved();
      await onProfile(live);
      for (final (state, leave) in <(String, Future<void> Function(_Json))>[
        ('pending', (_) async {}),
        ('declined', (row) => decide(row, 'declined')),
        (
          'superseded',
          (row) async {
            await edit(row);
          },
        ),
        (
          'removed',
          (row) async {
            await decide(row, 'approved');
            await api.done(b, 'statementRemove', only(row));
          },
        ),
        (
          'withdrawn',
          (row) async {
            await decide(row, 'approved');
            await withdraw(row);
          },
        ),
      ]) {
        await reset();
        final receipt = await submit();
        await leave(receipt);
        expect(await profile(), isEmpty, reason: state);
        await offProfile(receipt);
      }
    });
  });

  group('reports', () {
    // Repeats the report. No answer may tell about the stored evidence.
    Future<void> report(String actor, String name, _Json receipt) async {
      await api.done(actor, name, only(receipt));
      for (var attempt = 0; attempt < 2; attempt++) {
        final reply = await api.as(actor, name, only(receipt));
        expect(reply.errors, isEmpty, reason: '$name: ${reply.raw}');
        final saved = await stored('id', 'statement_report_copy');
        expect(saved, isNotEmpty);
        _expectAbsent(reply, [
          ..._private,
          for (final row in saved) row.single! as String,
        ]);
      }
    }

    test('a viewer’s repeated report keeps one restricted copy and one '
        'complaint', () async {
      final receipt = await approved();
      await report(c, 'statementReport', receipt);
      expect(await copies(), [
        [receipt['revisionId'], 'statement', _words],
      ]);
      expect(await complaints(), [
        [c],
      ]);
    });

    test('the author’s repeated report of a return note keeps one restricted '
        'copy and one complaint', () async {
      final receipt = await submit();
      await decide(receipt, 'declined', _note);
      await report(a, 'statementResponseReport', receipt);
      expect(await copies(), [
        [receipt['revisionId'], 'response', _note],
      ]);
      expect(await complaints(), [
        [a],
      ]);
    });

    test('an unknown revision cannot be reported, as a statement or as a '
        'return note', () async {
      // Reportable content exists, so only the ID is at fault.
      final receipt = await submit();
      await decide(receipt, 'approved', _note);
      final before = await snapshot();
      for (final name in ['statementReport', 'statementResponseReport']) {
        for (final actor in [a, b, c]) {
          await hidden(actor, name, {'revisionId': _unknownRevision});
        }
      }
      expect(await snapshot(), before);
      expect(await copies(), isEmpty);
      expect(await complaints(), isEmpty);
      await api.done(c, 'statementReport', only(receipt));
      await api.done(a, 'statementResponseReport', only(receipt));
    });

    test('what the reporter cannot read cannot be reported', () async {
      final receipt = await submit();
      Future<void> refused(String actor, String name) async {
        final before = await snapshot();
        await hidden(actor, name, receipt);
        expect(await snapshot(), before);
      }

      await refused(c, 'statementReport');
      await refused(a, 'statementResponseReport');
      await decide(receipt, 'approved', _note);
      await f.disconnect(c, a);
      await refused(c, 'statementReport');
      await f.trust(c, a);
      for (final actor in [b, c]) {
        await refused(actor, 'statementResponseReport');
      }
      await f.block(b, a);
      await refused(a, 'statementResponseReport');

      await reset();
      final rejected = await submit();
      await decide(rejected, 'declined', _note);
      final before = await snapshot();
      for (final actor in [b, c]) {
        await hidden(actor, 'statementReport', rejected);
      }
      expect(await snapshot(), before);
    });
  });

  group('the signed-in person is the only actor', () {
    // Valid input for every operation, sent by whoever may use it.
    Future<Map<String, (String, _Json)>> calls() async {
      final pending = await submit();
      final live = await submit(author: c);
      await decide(live, 'approved', _note);
      return {
        'statementSubmit': (
          a,
          {'subjectId': c, 'text': _words, 'submissionKey': 'new'},
        ),
        'statementPublish': (b, {'text': _self, 'submissionKey': 'new'}),
        'statementEdit': (
          a,
          {
            'statementId': pending['statementId'],
            'baseRevisionId': pending['revisionId'],
            'text': _edited,
            'submissionKey': 'edit',
          },
        ),
        'statementDecide': (b, decision(pending, 'declined')),
        'statementRemove': (b, only(live)),
        'statementReport': (a, only(live)),
        'statementResponseReport': (c, only(live)),
        'statementWithdraw': (a, {'statementId': pending['statementId']}),
        'statementOwnList': (a, {}),
        'statementSharedRequests': (a, {'subjectId': b}),
        'statementReviewList': (b, {}),
        'statementReviewDetail': (b, only(live)),
        _responseDetail: (c, {'responseId': live['revisionId']}),
        'statementProfileList': (a, {'subjectId': b}),
        'statementProfileDetail': (a, only(live)),
      };
    }

    test('every operation needs a live token of its caller', () async {
      final requests = await calls();
      expect(requests.keys, unorderedEquals(_operations.keys));
      final key = getIt<Env>().privateKey;
      final before = await snapshot();
      for (final MapEntry(key: name, value: (actor, variables))
          in requests.entries) {
        final anonymous = await api.send(name, variables);
        expect(anonymous.status, 200, reason: name);
        expect(anonymous.code, _unauthorized, reason: name);
        _expectAbsent(anonymous, _private);

        final session = await api.signIn(actor);
        final claims = JWT.decode(session.jwt).payload as _Json;
        String signed(_Json changes) => JWT({
          ...claims,
          ...changes,
        }).sign(key, algorithm: JWTAlgorithm.EdDSA, noIssueAt: true);
        final past = DateTime.timestamp().millisecondsSinceEpoch ~/ 1000 - 3600;
        final parts = session.jwt.split('.');
        final forged = base64Url
            .encode(
              utf8.encode(jsonEncode({...claims, 'sub': actor == a ? b : a})),
            )
            .replaceAll('=', '');
        // The same signing path is accepted, so only the change is at fault.
        final control = await api.query(
          '{ __typename }',
          bearer: signed(const {}),
        );
        expect(control.status, 200);
        final revoked = await api.signIn(actor);
        await api.signOut(revoked.cookie);
        for (final (reason, bearer) in [
          ('invalid', 'not-a-token'),
          ('forged subject', '${parts[0]}.$forged.${parts[2]}'),
          ('expired', signed({'iat': past - 60, 'exp': past})),
          ('revoked', revoked.jwt),
        ]) {
          final reply = await api.send(name, variables, bearer: bearer);
          expect(reply.status, 401, reason: '$name: $reason');
          _expectAbsent(reply, _private);
        }
      }
      expect(await snapshot(), before);

      // Each request was valid: with its own token the same input is served.
      advanceWeek();
      final reads = requests.entries.where(
        (entry) => !_operations[entry.key]!.mutation,
      );
      for (final MapEntry(key: name, value: (actor, variables)) in reads) {
        await api.call<Object>(actor, name, variables);
      }
      for (final name in [
        'statementSubmit',
        'statementPublish',
        'statementDecide',
        'statementReport',
        'statementResponseReport',
        'statementRemove',
        'statementEdit',
        'statementWithdraw',
      ]) {
        final (actor, variables) = requests[name]!;
        await api.call<Object>(actor, name, variables);
      }
    });

    test('no operation lets a caller name the author, reviewer, viewer or '
        'reporter', () async {
      final reply = await api.query('''
{ __schema {
  queryType { fields { name args { name } } }
  mutationType { fields { name args { name } } }
} }''');
      expect(reply.errors, isEmpty, reason: reply.raw);
      final schema = (reply.body!['data']! as _Json)['__schema']! as _Json;
      final declared = {
        for (final root in ['queryType', 'mutationType'])
          for (final field
              in ((schema[root]! as _Json)['fields']! as List<Object?>)
                  .cast<_Json>())
            if ((field['name']! as String).startsWith('statement'))
              field['name']! as String: {
                for (final arg
                    in (field['args']! as List<Object?>).cast<_Json>())
                  arg['name']! as String,
              },
      };
      expect(declared, {
        for (final MapEntry(:key, :value) in _operations.entries)
          key: value.args.keys.toSet(),
      });
    });

    test('knowing the IDs of someone else’s statement changes and reveals '
        'nothing', () async {
      for (final state in ['pending', 'approved']) {
        await reset();
        final receipt = await submit();
        if (state == 'approved') await decide(receipt, state);
        final before = await snapshot();
        advanceWeek();
        for (final actor in [b, c, d]) {
          await api.denied(actor, 'statementEdit', revising(receipt));
          await api.denied(actor, 'statementPublish', revising(receipt));
          // Withdrawing nothing of one's own may fail or do nothing.
          final reply = await api.as(actor, 'statementWithdraw', {
            'statementId': receipt['statementId'],
          });
          _expectAbsent(reply, _private);
          expect(await own(actor), isEmpty);
        }
        for (final actor in [a, c, d]) {
          for (final outcome in ['approved', 'declined']) {
            await api.denied(
              actor,
              'statementDecide',
              decision(receipt, outcome, _note),
            );
          }
          await api.denied(actor, 'statementRemove', only(receipt));
          await api.denied(actor, 'statementReviewDetail', only(receipt));
          expect(await reviews(actor), isEmpty);
        }
        expect(await snapshot(), before, reason: state);
        await api.one(a, 'statementEdit', revising(receipt));
      }
    });

    test('a superseded revision can be neither edited nor decided', () async {
      final first = await submit();
      final second = await edit(first);
      advanceWeek();
      final before = await snapshot();
      await api.refused(a, 'statementEdit', revising(first), _stale);
      for (final outcome in ['approved', 'declined']) {
        await api.refused(
          b,
          'statementDecide',
          decision(first, outcome, _note),
          _stale,
        );
      }
      expect(await snapshot(), before);
      await underReview(second, text: _edited);

      final self = await publish();
      await publish(text: _selfEdited, base: self);
      final published = await snapshot();
      await api.refused(b, 'statementPublish', revising(self), _stale);
      expect(await snapshot(), published);
    });
  });

  group('omitted data', () {
    // The ID and title appear together or not at all, in list and detail.
    Future<void> links({
      required bool author,
      required bool subject,
      required bool viewer,
    }) async {
      final receipt = {'revisionId': (await own()).single['revisionId']};
      for (final (actor, name, variables, visible) in [
        (a, 'statementOwnList', <String, Object?>{}, author),
        (b, 'statementReviewList', <String, Object?>{}, subject),
        (b, 'statementReviewDetail', receipt, subject),
        (c, 'statementProfileList', {'subjectId': b}, viewer),
        (c, 'statementProfileDetail', receipt, viewer),
      ]) {
        final reply = await api.as(actor, name, variables);
        final data = (reply.body!['data']! as _Json)[name];
        final row = switch (data) {
          final List<Object?> rows => rows.single! as _Json,
          _ => data! as _Json,
        };
        expect(row['text'], _words, reason: name);
        expect(
          (row['requestId'], row['requestTitle']),
          visible ? (_shared.id, _shared.title) : (null, null),
          reason: name,
        );
        if (!visible) _expectAbsent(reply, [_shared.id, _shared.title]);
      }
    }

    test('a linked Request is named only to those who can read it, and to '
        'nobody once it is no longer shared', () async {
      await sharedRequest();
      await approved(request: _shared.id);
      await links(author: true, subject: true, viewer: false);
      await forward(_shared.id, c);
      await links(author: true, subject: true, viewer: true);
      await f.block(d, c);
      await links(author: true, subject: true, viewer: false);
      await f.unblock(d, c);
      await links(author: true, subject: true, viewer: true);
      for (final person in [a, b]) {
        await participation(person, RoomAccessBits.none);
        // Being able to read the Request does not restore the association.
        await forward(_shared.id, person);
        await links(author: false, subject: false, viewer: false);
        await participation(person, RoomAccessBits.admitted);
        await links(author: true, subject: true, viewer: true);
      }
      await f.block(d, b);
      await links(author: false, subject: false, viewer: false);
    });

    test('results declare no review, delivery, report or withdrawal data '
        'beyond what their reader needs', () async {
      const nested =
          'name fields { name } ofType { name fields { name } '
          'ofType { name fields { name } ofType { name fields { name } } } }';
      final reply = await api.query('''
{ __schema {
  queryType { fields { name type { $nested } } }
  mutationType { fields { name type { $nested } } }
} }''');
      expect(reply.errors, isEmpty, reason: reply.raw);
      final schema = (reply.body!['data']! as _Json)['__schema']! as _Json;
      final declared = <String, Set<String>>{};
      for (final root in ['queryType', 'mutationType']) {
        for (final field
            in ((schema[root]! as _Json)['fields']! as List<Object?>)
                .cast<_Json>()) {
          final name = field['name']! as String;
          if (!name.startsWith('statement')) continue;
          var type = field['type']! as _Json;
          while (type['ofType'] != null) {
            type = type['ofType']! as _Json;
          }
          declared[name] = {
            for (final entry
                in ((type['fields'] as List<Object?>?) ?? const [])
                    .cast<_Json>())
              entry['name']! as String,
          };
        }
      }
      expect(declared, {
        for (final MapEntry(:key, :value) in _operations.entries)
          key: {
            ...value.fields,
            if (key == 'statementOwnList') ...[
              'decision',
              'earlierPublishedRevisionId',
            ],
          },
      });
    });
  });

  // Runs after every test above, so a new root field cannot land unexercised.
  tearDownAll(() async {
    final reply = await api.query(
      '{ __schema { queryType { fields { name } } '
      'mutationType { fields { name } } } }',
    );
    final schema = (reply.body!['data']! as _Json)['__schema']! as _Json;
    expect(
      api.served,
      unorderedEquals([
        for (final root in ['queryType', 'mutationType'])
          for (final field
              in ((schema[root]! as _Json)['fields']! as List<Object?>)
                  .cast<_Json>())
            if ((field['name']! as String).startsWith('statement'))
              field['name'],
      ]),
      reason: 'Statement operations without a successful round trip',
    );
    expect(api.served, unorderedEquals(_operations.keys));
  });
}
