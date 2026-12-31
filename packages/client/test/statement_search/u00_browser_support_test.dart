// The shared setup of the statement browser journeys, run on the Dart VM:
// against a fake server, and where the app matters, through the production DI
// graph and the profile screen.

// The session state is reached through `StatementApp`'s run-time contract.
// ignore_for_file: avoid_dynamic_calls

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// Comes with flutter_test; runs a test case that is meant to fail and reports
// how it ended.
// ignore: depend_on_referenced_packages
import 'package:test_api/hooks_testing.dart' show TestCaseMonitor;

import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';

import '../../integration_test/support/statement_browser_support.dart';
import '../support/statement_app_harness.dart';

const _qaToken = 'qa-secret-token';
const _local = 'http://localhost:8888';
const _authorText = 'Boris helped me restore the backups.';
const _helperText = 'Vera explained the migration to me.';
const _seenByA = 'Only the first account is told this.';
const _seenByB = 'Only the second account is told this.';
const _foreign = 'S-written-by-hand';

const _seedStatements = [
  SeedStatement(
    by: StatementSeedRole.author,
    about: StatementSeedRole.helper,
    text: _authorText,
  ),
  SeedStatement(
    by: StatementSeedRole.helper,
    about: StatementSeedRole.author,
    text: _helperText,
  ),
];

typedef _Sent = ({String path, Uri url, String body, String authorization});

/// The QA routes of the local server, in front of [peer]. An unknown route is
/// a 404, so the support cannot depend on one the server does not have.
class _QaServer {
  _QaServer(this.peer) {
    peer.intercept = _answer;
    var written = 0;
    Map<String, Object?> write(StatementCall call, String subject) {
      final id = 'seed-${++written}';
      final self = call.field == 'statementPublish';
      _statements.add((
        id: id,
        author: call.account,
        subject: subject,
        text: call.args['text']! as String,
        approved: self,
      ));
      return receiptRow(id)..['subjectId'] = subject;
    }

    // A submission is about another person and waits for them.
    peer.answers['statementSubmit'] = (call) {
      final subject = call.args['subjectId']! as String;
      if (subject == call.account) throw const PeerRejection(1500);
      return write(call, subject);
    };
    // A publication is the author's own words and needs no approval.
    peer.answers['statementPublish'] = (call) => write(call, call.account);
    peer.answers['statementDecide'] = (call) {
      final index = _statements.indexWhere(
        (it) =>
            'R-${it.id}' == call.args['revisionId'] &&
            it.subject == call.account,
      );
      if (index < 0) throw const PeerRejection(1500);
      final it = _statements[index];
      _statements[index] = (
        id: it.id,
        author: it.author,
        subject: it.subject,
        text: it.text,
        approved: call.args['decision'] == 'approved',
      );
      return true;
    };
    peer.answers['statementReviewList'] = (read) => [
      for (final it in _statements)
        if (!it.approved && it.subject == read.account)
          reviewRow(
            it.id,
            text: it.text,
            author: peer.people[it.author]!,
            subject: peer.people[it.subject]!,
          ),
    ];
    peer.answers['statementWithdraw'] = (call) {
      _statements.removeWhere(
        (it) =>
            'S-${it.id}' == call.args['statementId'] &&
            it.author == call.account,
      );
      return true;
    };
    peer.answers['statementOwnList'] = (read) => [
      for (final it in _statements)
        if (it.author == read.account) ownRow(it.id, text: it.text),
    ];
  }

  final _statements =
      <
        ({
          String id,
          String author,
          String subject,
          String text,
          bool approved,
        })
      >[];

  /// Adds a statement that no seed wrote.
  void writeByHand({required String author, required String subject}) =>
      _statements.add((
        id: 'written-by-hand',
        author: author,
        subject: subject,
        text: 'kept',
        approved: true,
      ));

  List<String> get statementIds => [
    for (final it in _statements) 'S-${it.id}',
  ];

  /// The profile shows what is approved about the requested person.
  void serveApprovedOnProfiles() {
    peer.answers['statementProfileList'] = (read) => [
      for (final it in _statements)
        if (it.approved && it.subject == read.args['subjectId'])
          profileRow(
            it.id,
            author: peer.people[it.author]!,
            subject: peer.people[it.subject]!,
            text: it.text,
          ),
    ];
  }

  final StatementPeer peer;

  /// Every request the support or the app sent to the QA and login routes.
  final sent = <_Sent>[];

  /// Accounts by email, filled by the bootstrap.
  final accounts = <String, String>{};

  /// Replaces the answer to the requests for which it returns one.
  http.Response? Function(http.Request request)? broken;

  /// Runs when a test-login arrives, before it takes effect.
  void Function(String email)? onLogin;

  /// The account a test-login leaves behind the cookie, when not its own.
  String? loginResult;

  List<_Sent> get logins => [
    for (final request in sent)
      if (request.path.endsWith('/test-login')) request,
  ];

  http.Response? _answer(http.Request request) {
    final path = request.url.path;
    if (path.startsWith('/_qa/') || path.endsWith('/test-login')) {
      sent.add((
        path: path,
        url: request.url,
        body: request.body,
        authorization: request.headers['authorization'] ?? '',
      ));
    }
    if (broken?.call(request) case final response?) return response;
    if (path == '/_qa/integration/bootstrap') {
      if (request.headers['authorization'] != 'Bearer $_qaToken') {
        return http.Response('', 404);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final runId = body['runId'] as String;
      final author =
          body['authorEmail'] as String? ??
          'it-author-$runId@test.tentura.local';
      final helper =
          body['helperEmail'] as String? ??
          'it-helper-$runId@test.tentura.local';
      accounts[author] = accountA.id;
      accounts[helper] = accountB.id;
      return _json({
        'authorEmail': author,
        'authorUserId': accountA.id,
        'helperEmail': helper,
        'helperUserId': accountB.id,
      });
    }
    if (path == '/api/v2/auth/email/test-login') {
      final email =
          (jsonDecode(request.body) as Map<String, dynamic>)['email'] as String;
      onLogin?.call(email);
      final account = loginResult ?? accounts[email];
      if (account == null) return http.Response('invalid QA email', 400);
      peer.session = account;
      return _json({'ok': true});
    }
    if (path.endsWith('/session/access-token')) return null;
    if (path.endsWith('/graphql')) {
      // A hand-written query may leave out the operation name.
      if (request.body.isNotEmpty) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['operationName'] == null) {
          final name = parseString(
            body['query'] as String,
          ).definitions.whereType<OperationDefinitionNode>().first.name?.value;
          if (name != null) {
            request.body = jsonEncode({...body, 'operationName': name});
          }
        }
      }
      return null;
    }
    // The app's own housekeeping; the support has no business elsewhere.
    return path.startsWith('/api/') ? null : http.Response('', 404);
  }

  static http.Response _json(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  /// Every request of a seed, in order and comparable between runs.
  List<String> get transcript => [
    for (final request in sent) '${request.path} ${request.body}',
    for (final call in peer.calls)
      '${call.field} ${jsonEncode(call.args)} as ${call.account}',
  ];
}

({StatementPeer peer, _QaServer server, http.Client client}) _fake() {
  final peer = StatementPeer();
  final server = _QaServer(peer);
  return (peer: peer, server: server, client: MockClient(peer.respond));
}

StatementBrowserSupport _support(
  http.Client client, {
  String page = _local,
  String? serverName,
}) => StatementBrowserSupport(
  client: client,
  pageOrigin: Uri.parse(page),
  serverName: serverName ?? page,
  qaToken: _qaToken,
);

/// The failure of [action], which must be a refusal or a report and not a
/// missing implementation.
Future<String> _failure(Future<Object?> Function() action) async {
  try {
    await action().timeout(const Duration(seconds: 20));
  } on Object catch (error) {
    expect(error, isNot(isA<UnimplementedError>()));
    return '$error';
  }
  fail('Reported as done');
}

/// The app of [accountA] with the QA routes and seeded actors.
Future<
  ({StatementBrowserSupport support, _QaServer server, StatementSeed seed})
>
_seeded(StatementApp app, {List<SeedStatement> statements = const []}) async {
  final server = _QaServer(app.peer);
  final support = _support(MockClient(app.peer.respond));
  final seed =
      (await app.valueOf(
            () => support.seed(runId: 'u00-a', statements: statements),
          ))!
          as StatementSeed;
  return (support: support, server: server, seed: seed);
}

String get _currentAccount => GetIt.I<AuthCubit>().state.currentAccountId;

Future<void> _switch(
  StatementApp app,
  StatementBrowserSupport support,
  StatementActor actor,
) async {
  await app.valueOf(() => support.switchTo(actor));
  expect(_currentAccount, actor.userId);
  await app.settle();
}

Future<void> _signOut(
  StatementApp app,
  StatementBrowserSupport support,
) async {
  await app.valueOf(support.signOut);
  expect(_currentAccount, isEmpty);
  await app.settle();
}

/// Scrolls the profile until [text] is on screen.
Future<void> _reveal(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  expect(find.text(text), findsOneWidget);
}

/// Scripted server lists: each account has its own words about Alex, its own
/// statement and a review waiting for it.
void _scriptPerAccount(StatementPeer peer) {
  String mark(StatementCall call) => call.account == accountA.id ? 'A' : 'B';
  peer.answers['statementProfileList'] = (call) => [
    profileRow(
      mark(call),
      author: maria,
      text: call.account == accountA.id ? _seenByA : _seenByB,
    ),
  ];
  peer.answers['statementOwnList'] = (call) => [
    ownRow('own-${mark(call)}', text: 'own of ${mark(call)}'),
  ];
  peer.answers['statementReviewList'] = (call) => [
    reviewRow('review-${mark(call)}', text: 'review for ${mark(call)}'),
  ];
}

Future<void> _readState(StatementApp app) async {
  await app.valueOf(() async {
    await app.session.refreshOwnStatements();
    await app.session.refreshReviews();
    return null;
  });
}

void main() {
  group('The statement browser support reaches local servers only', () {
    for (final origin in [
      'http://localhost',
      'http://localhost:8888',
      'https://localhost:9443',
      'http://127.0.0.1:2080',
      'https://dev.lvh.me:9443',
      'http://dev.lvh.me',
    ]) {
      test('seeds against $origin', () async {
        final fake = _fake();
        await _support(
          fake.client,
          page: origin,
        ).seed(runId: 'u00-a', statements: _seedStatements);
        expect(fake.server.sent, isNotEmpty);
        for (final request in fake.server.sent) {
          expect(request.url.origin, Uri.parse(origin).origin);
        }
      });
    }

    for (final origin in [
      'http://localhost',
      'https://localhost:9443',
      'http://127.0.0.1:2080',
      'https://dev.lvh.me:9443',
      'http://dev.lvh.me',
    ]) {
      statementTest('switches and cleans up against $origin', (
        tester,
        app,
      ) async {
        _QaServer(app.peer);
        final support = _support(MockClient(app.peer.respond), page: origin);
        final seed =
            (await app.valueOf(
                  () => support.seed(
                    runId: 'u00-a',
                    statements: _seedStatements,
                  ),
                ))!
                as StatementSeed;
        await _switch(app, support, seed.helper);
        await app.valueOf(support.cleanup);
        expect(app.peer.callsTo('statementWithdraw'), hasLength(2));
        expect(_currentAccount, isEmpty);
      });
    }

    const actor = StatementActor(
      email: 'it-author-u00@test.tentura.local',
      userId: 'Uaccount0000a',
    );
    final operations =
        <String, Future<Object?> Function(StatementBrowserSupport)>{
          'seeding': (support) =>
              support.seed(runId: 'u00-a', statements: _seedStatements),
          'switching': (support) => support.switchTo(actor),
          'cleanup': (support) => support.cleanup(),
        };
    for (final (refused, named) in [
      ('https://tentura.example', 'tentura.example'),
      ('http://localhost.example.com:8888', 'localhost.example.com'),
      ('http://127.0.0.1.example.com', '127.0.0.1.example.com'),
      ('http://user@example.com', 'example.com'),
      ('http://localhost@evil.example', 'evil.example'),
      ('ftp://localhost', 'ftp://localhost'),
      ('', null),
      ('relative/path', 'relative/path'),
    ]) {
      for (final MapEntry(key: what, value: operation) in operations.entries) {
        for (final (side, page, serverName) in [
          ('page origin and server', refused, refused),
          ('page origin alone', refused, _local),
          ('configured server alone', _local, refused),
        ]) {
          test('refuses $what when the $side is "$refused"', () async {
            var requests = 0;
            final client = MockClient((_) async {
              requests++;
              return http.Response('{}', 200);
            });
            final message = await _failure(
              () async => operation(
                _support(client, page: page, serverName: serverName),
              ),
            );
            if (named != null) {
              expect(message, contains(named));
            } else {
              expect(
                message,
                matches(RegExp('origin|server', caseSensitive: false)),
              );
            }
            expect(requests, 0);
          });
        }
      }
    }
  });

  group('Seeding statement fixtures', () {
    test(
      'returns the bootstrapped actors and writes as their author',
      () async {
        final fake = _fake();
        final seed = await _support(
          fake.client,
        ).seed(runId: 'u00-a', statements: _seedStatements);

        final bootstrap = fake.server.sent.first;
        expect(bootstrap.path, '/_qa/integration/bootstrap');
        expect(
          (jsonDecode(bootstrap.body) as Map<String, dynamic>)['runId'],
          'u00-a',
        );
        expect(seed.author.email, 'it-author-u00-a@test.tentura.local');
        expect(seed.author.userId, accountA.id);
        expect(seed.helper.email, 'it-helper-u00-a@test.tentura.local');
        expect(seed.helper.userId, accountB.id);
        expect(seed.helper.userId, isNot(seed.author.userId));

        final writes = [
          for (final call in fake.peer.calls)
            if (call.field == 'statementSubmit' ||
                call.field == 'statementPublish')
              call,
        ];
        expect(
          [
            for (final call in writes)
              (call.args['text'], call.account, call.args['subjectId']),
          ],
          [
            (_authorText, accountA.id, accountB.id),
            (_helperText, accountB.id, accountA.id),
          ],
        );
        for (final call in writes) {
          expect(call.path, '/api/v2/graphql');
        }
        expect(
          [
            for (final call in fake.peer.callsTo('statementDecide'))
              (call.args['revisionId'], call.args['decision'], call.account),
          ],
          unorderedEquals([
            ('R-seed-1', 'approved', accountB.id),
            ('R-seed-2', 'approved', accountA.id),
          ]),
          reason: 'Each subject approves what was written about them',
        );
      },
    );

    test('publishes a statement about oneself as that actor', () async {
      final fake = _fake();
      await _support(fake.client).seed(
        runId: 'u00-a',
        statements: const [
          SeedStatement(
            by: StatementSeedRole.helper,
            about: StatementSeedRole.helper,
            text: _helperText,
          ),
        ],
      );
      expect(
        [
          for (final call in fake.peer.callsTo('statementPublish'))
            (call.args['text'], call.account),
        ],
        [(_helperText, accountB.id)],
      );
      expect(fake.peer.callsTo('statementSubmit'), isEmpty);
    });

    test('is repeatable for a run id and distinct between run ids', () async {
      Future<_QaServer> run(String runId) async {
        final fake = _fake();
        await _support(
          fake.client,
        ).seed(runId: runId, statements: _seedStatements);
        return fake.server;
      }

      Set<Object?> keys(_QaServer server) => {
        for (final call in server.peer.calls) ?call.args['submissionKey'],
      };

      final first = await run('u00-a');
      // A clock-based key would differ by now.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final again = await run('u00-a');
      final other = await run('u00-b');

      expect(again.transcript, first.transcript);
      expect(keys(first), hasLength(2));
      expect(keys(other), hasLength(2));
      expect(keys(other).intersection(keys(first)), isEmpty);
      expect(
        other.accounts.keys.toSet().intersection(first.accounts.keys.toSet()),
        isEmpty,
      );
    });

    for (final email in [
      'someone@example.com',
      'someone@test.tentura.local.example.com',
      'someone@nottest.tentura.local',
    ]) {
      test('refuses $email before sending anything', () async {
        for (final (step, action)
            in <(String, Future<Object?> Function(StatementBrowserSupport))>[
              (
                'seed',
                (support) => support.seed(runId: 'u00-a', authorEmail: email),
              ),
              (
                'seed',
                (support) => support.seed(runId: 'u00-a', helperEmail: email),
              ),
              (
                'switch',
                (support) => support.switchTo(
                  StatementActor(email: email, userId: accountA.id),
                ),
              ),
            ]) {
          var requests = 0;
          final support = _support(
            MockClient((_) async {
              requests++;
              return http.Response('{}', 200);
            }),
          );
          final message = await _failure(() async => action(support));
          expect(message.toLowerCase(), contains(step));
          expect(requests, 0);
        }
      });
    }
  });

  group('A failing setup step is reported without secrets', () {
    // Every broken answer echoes what must not reach the message.
    const echo = '$_qaToken token-Uaccount0000a $_authorText $_helperText';
    http.Response reply(Object body, [int status = 200]) => http.Response(
      body is String ? body : jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

    for (final (failure, route, answer, expected) in [
      (
        'a refused bootstrap',
        '/bootstrap',
        reply(echo, 503),
        ['bootstrap', '503'],
      ),
      (
        'a bootstrap without the second actor id',
        '/bootstrap',
        reply({
          'authorEmail': 'it-author-u00-a@test.tentura.local',
          'authorUserId': 'Uaccount0000a',
          'helperEmail': 'it-helper-u00-a@test.tentura.local',
          'note': echo,
        }),
        ['bootstrap'],
      ),
      (
        'a bootstrap without an actor id',
        '/bootstrap',
        reply({
          'authorEmail': 'it-author-u00-a@test.tentura.local',
          'helperEmail': 'it-helper-u00-a@test.tentura.local',
          'helperUserId': 'Uaccount0000b',
          'note': echo,
        }),
        ['bootstrap'],
      ),
      ('a refused login', '/test-login', reply(echo, 403), ['login', '403']),
      (
        'a refused access token',
        '/access-token',
        reply(echo, 401),
        ['access.?token', '401'],
      ),
      (
        'a missing access token',
        '/access-token',
        reply({'subject': 'Uaccount0000a', 'note': echo}),
        ['access.?token'],
      ),
      (
        'a refused GraphQL request',
        '/graphql',
        reply(echo, 502),
        ['statement|graphql', '502'],
      ),
      (
        'a GraphQL error',
        '/graphql',
        reply({
          'data': null,
          'errors': [
            {'message': echo},
          ],
        }),
        ['statement|graphql'],
      ),
    ]) {
      test('such as $failure', () async {
        final fake = _fake();
        fake.server.broken = (request) =>
            request.url.path.endsWith(route) ? answer : null;
        final message = await _failure(
          () => _support(
            fake.client,
          ).seed(runId: 'u00-a', statements: _seedStatements),
        );
        for (final part in expected) {
          expect(message, matches(RegExp(part, caseSensitive: false)));
        }
        for (final secret in [_qaToken, 'token-U', _authorText, _helperText]) {
          expect(message, isNot(contains(secret)));
        }
      });
    }

    statementTest('such as a withdrawal the server rejects', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app, statements: _seedStatements);
      app.peer.answers['statementWithdraw'] = (_) =>
          throw const PeerRejection(1500);
      final failure = await app.failureOf(setup.support.cleanup);
      expect(failure, isNot(isA<UnimplementedError>()));
      expect('$failure', isNot(contains(_authorText)));
    });
  });

  group('Switching the signed-in actor', () {
    statementTest('signs the first out before the second signs in', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app);
      await _switch(app, setup.support, setup.seed.author);
      final signedInAtLogin = <String>[];
      setup.server.onLogin = (_) => signedInAtLogin.add(_currentAccount);
      final before = setup.server.logins.length;

      await app.valueOf(() => setup.support.switchTo(setup.seed.helper));

      expect(_currentAccount, setup.seed.helper.userId);
      expect(signedInAtLogin, ['']);
      expect(
        [
          for (final login in setup.server.logins.skip(before))
            jsonDecode(login.body),
        ],
        [
          {'email': setup.seed.helper.email},
        ],
      );
    });

    statementTest('fails when the session belongs to another account', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app);
      await _switch(app, setup.support, setup.seed.author);
      setup.server.loginResult = maria.id;

      final failure = await app.failureOf(
        () => setup.support.switchTo(setup.seed.helper),
      );

      expect(failure, isNot(isA<UnimplementedError>()));
      expect(
        '$failure',
        anyOf(
          contains(setup.seed.helper.userId),
          contains(setup.seed.helper.email),
        ),
      );
    });

    statementTest('fails when no account is signed in afterwards', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app);
      await _switch(app, setup.support, setup.seed.author);
      setup.server.broken = (request) =>
          request.url.path.endsWith('/access-token')
          ? http.Response('', 401)
          : null;

      final failure = await app.failureOf(
        () => setup.support.switchTo(setup.seed.helper),
      );

      expect(failure, isNot(isA<UnimplementedError>()));
      expect(
        '$failure',
        anyOf(
          contains(setup.seed.helper.userId),
          contains(setup.seed.helper.email),
        ),
      );
    });

    statementTest('shows each account only its own statement state', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app);
      _scriptPerAccount(app.peer);
      List<StatementCall> reads() => app.peer.callsTo('statementProfileList');

      await _switch(app, setup.support, setup.seed.author);
      await app.openProfile();
      await _readState(app);
      expect(find.text(_seenByA), findsOneWidget);
      expect(reads().last.account, setup.seed.author.userId);
      expect(wireFields(app.session.ownStatements, 'text'), ['own of A']);
      expect(wireFields(app.session.reviews, 'text'), ['review for A']);

      var before = reads().length;
      await _switch(app, setup.support, setup.seed.helper);
      expect(app.session.ownStatements, isEmpty);
      expect(app.session.reviews, isEmpty);
      expect(find.text(_seenByA), findsNothing);
      await app.openProfile();
      await _readState(app);
      expect(wireFields(app.session.ownStatements, 'text'), ['own of B']);
      expect(wireFields(app.session.reviews, 'text'), ['review for B']);
      expect(find.text(_seenByB), findsOneWidget);
      expect(find.text(_seenByA), findsNothing);
      expect(reads().skip(before), isNotEmpty);
      for (final read in reads().skip(before)) {
        expect(read.account, setup.seed.helper.userId);
      }

      before = reads().length;
      await _switch(app, setup.support, setup.seed.author);
      await app.openProfile();
      expect(find.text(_seenByA), findsOneWidget);
      expect(find.text(_seenByB), findsNothing);
      expect(reads().skip(before), isNotEmpty);
      for (final read in reads().skip(before)) {
        expect(read.account, setup.seed.author.userId);
      }
    });
  });

  group('A profile read and logout round trip on a 375x667 phone', () {
    for (final locale in const [Locale('en'), Locale('ru')]) {
      statementTest('works in ${locale.languageCode}', (tester, app) async {
        final setup = await _seeded(app, statements: _seedStatements);
        setup.server.serveApprovedOnProfiles();
        app.peer.answers['statementOwnList'] = (call) => [
          ownRow('mine', text: 'my own words'),
        ];
        app.peer.answers['statementReviewList'] = (call) => [
          reviewRow('waiting', text: 'waiting for me'),
        ];
        List<StatementCall> reads() => app.peer.callsTo('statementProfileList');
        await resizeViewport(tester, smallPhone);

        await _switch(app, setup.support, setup.seed.author);
        await app.openProfile(subject: accountB, locale: locale);
        await _readState(app);
        await _reveal(tester, _authorText);
        expect(tester.takeException(), isNull);
        expect(app.session.ownStatements, isNotEmpty);
        expect(app.session.reviews, isNotEmpty);

        await _signOut(app, setup.support);
        expect(find.text(_authorText), findsNothing);
        expect(app.session.ownStatements, isEmpty);
        expect(app.session.reviews, isEmpty);

        final before = reads().length;
        await _switch(app, setup.support, setup.seed.author);
        await app.openProfile(subject: accountB, locale: locale);
        await _reveal(tester, _authorText);
        expect(reads().length, greaterThan(before));
        expect(reads().last.account, setup.seed.author.userId);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('Cleaning up the seeded statements', () {
    List<(Object?, String)> withdrawals(StatementPeer peer) => [
      for (final call in peer.callsTo('statementWithdraw'))
        (call.args['statementId'], call.account),
    ];

    statementTest('withdraws each as its author, once, and signs out', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app, statements: _seedStatements);
      await _switch(app, setup.support, setup.seed.author);
      setup.server.writeByHand(
        author: setup.seed.author.userId,
        subject: setup.seed.helper.userId,
      );

      await app.valueOf(setup.support.cleanup);

      expect(
        withdrawals(app.peer),
        unorderedEquals([
          ('S-seed-1', setup.seed.author.userId),
          ('S-seed-2', setup.seed.helper.userId),
        ]),
      );
      expect(withdrawals(app.peer).map((w) => w.$1), isNot(contains(_foreign)));
      expect(setup.server.statementIds, [_foreign]);
      expect(_currentAccount, isEmpty);

      await app.valueOf(setup.support.cleanup);
      expect(app.peer.callsTo('statementWithdraw'), hasLength(2));
    });

    statementTest('follows a journey that succeeds, keeping its result', (
      tester,
      app,
    ) async {
      final setup = await _seeded(app, statements: _seedStatements);
      await _switch(app, setup.support, setup.seed.author);

      final result = await app.valueOf(
        () => setup.support.withCleanup(() async => 'journey result'),
      );

      expect(result, 'journey result');
      expect(
        withdrawals(app.peer),
        unorderedEquals([
          ('S-seed-1', setup.seed.author.userId),
          ('S-seed-2', setup.seed.helper.userId),
        ]),
      );
      expect(_currentAccount, isEmpty);
    });

    for (final (suffix, breaks) in [
      ('', false),
      (' even if cleaning up fails too', true),
    ]) {
      statementTest('happens when the journey throws$suffix', (
        tester,
        app,
      ) async {
        final setup = await _seeded(app, statements: _seedStatements);
        await _switch(app, setup.support, setup.seed.author);
        if (breaks) {
          app.peer.answers['statementWithdraw'] = (_) =>
              throw const PeerRejection(1500);
        }
        final original = StateError('the journey failed');

        final failure = await app.failureOf(
          () => setup.support.withCleanup<void>(() async => throw original),
        );

        expect(failure, same(original));
        expect(app.peer.callsTo('statementWithdraw'), isNotEmpty);
        if (!breaks) {
          expect(app.peer.callsTo('statementWithdraw'), hasLength(2));
          expect(_currentAccount, isEmpty);
        }
      });
    }
  });

  group('Resizing the viewport of a journey', () {
    for (final size in const [Size(375, 667), Size(840, 667)]) {
      testWidgets('lays the mounted screen out at $size', (tester) async {
        tester.view
          ..devicePixelRatio = 2
          ..physicalSize = const Size(1600, 2400);
        // Registered first, so it runs after the helper has restored.
        addTearDown(() {
          final ratio = tester.view.devicePixelRatio;
          final physical = tester.view.physicalSize;
          tester.view.reset();
          expect(ratio, 2);
          expect(physical, const Size(1600, 2400));
        });
        await tester.pumpWidget(const MaterialApp(home: _Probe()));
        final state = tester.state<_ProbeState>(find.byType(_Probe))..taps = 7;

        await resizeViewport(tester, const Size(500, 500));
        await resizeViewport(tester, size);

        final context = tester.element(find.byType(_Probe));
        expect(MediaQuery.sizeOf(context), size);
        expect(tester.getSize(find.byType(_Probe)), size);
        expect(tester.state<_ProbeState>(find.byType(_Probe)), same(state));
        expect(state.taps, 7);
      });
    }

    testWidgets('restores the viewport when the journey fails', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 2
        ..physicalSize = const Size(1600, 2400);
      addTearDown(tester.view.reset);
      Size? during;

      // A test case of its own, so that its failure does not fail this one.
      var started = false;
      var finished = false;
      final gate = Completer<void>();
      final left = Completer<void>();
      final journey = TestCaseMonitor.start(() async {
        started = true;
        await gate.future;
        try {
          await resizeViewport(tester, const Size(375, 667));
          during = tester.view.physicalSize / tester.view.devicePixelRatio;
          throw TestFailure('the journey failed');
        } finally {
          left.complete();
        }
      });
      unawaited(journey.onDone.then((_) => finished = true));
      // It starts and ends on zero-length timers of the fake clock. The gate
      // keeps its body from running while the clock is being driven from here.
      Future<void> drive(bool Function() until) async {
        for (var turn = 0; turn < 100 && !until(); turn++) {
          await tester.binding.delayed(Duration.zero);
        }
        expect(until(), isTrue);
      }

      await drive(() => started);
      gate.complete();
      await left.future;
      await drive(() => finished);

      expect(
        [for (final error in journey.errors) '${error.error}'],
        ['the journey failed'],
      );
      expect(during, const Size(375, 667));
      expect(tester.view.devicePixelRatio, 2);
      expect(tester.view.physicalSize, const Size(1600, 2400));
    });

    testWidgets('refuses a size without area', (tester) async {
      final before = tester.view.physicalSize;
      for (final size in const [
        Size(0, 667),
        Size(375, 0),
        Size(-375, 667),
        Size(375, -1),
      ]) {
        await expectLater(
          () async => resizeViewport(tester, size),
          throwsA(
            anyOf(
              isA<ArgumentError>(),
              predicate(
                (error) => RegExp(
                  'size|width|height|viewport',
                  caseSensitive: false,
                ).hasMatch('$error'),
              ),
            ),
          ),
        );
      }
      expect(tester.view.physicalSize, before);
    });
  });

  group('The statement browser journeys', () {
    const support = 'integration_test/support/statement_browser_support.dart';
    const journeys =
        'integration_test/statement_search_browser_support_test.dart';

    test('use the shared support for isolation and the round trip', () {
      final file = File(journeys);
      expect(file.existsSync(), isTrue, reason: '$journeys is missing');
      final source = file.readAsStringSync();
      expect(source, contains("'support/statement_browser_support.dart'"));
      expect(
        RegExp(r'\btestWidgets\(').allMatches(source).length,
        greaterThanOrEqualTo(2),
      );
      for (final use in [
        'StatementBrowserSupport(',
        '.seed(',
        '.switchTo(',
        '.signOut(',
        'resizeViewport(',
      ]) {
        expect(source, contains(use));
      }
      expect(source, matches(RegExp(r'\.withCleanup|\.cleanup\b')));
      expect(source, isNot(contains('/_qa/')), reason: 'No copy of a helper');
      expect(source, isNot(contains('test-login')));
    });

    /// The source of each `testWidgets` call of the browser file, up to the
    /// next one.
    List<String> declared() => File(
      journeys,
    ).readAsStringSync().split(RegExp(r'\btestWidgets\(')).skip(1).toList();

    int count(String source, String pattern) =>
        RegExp(pattern).allMatches(source).length;

    test('include a two-actor isolation journey', () {
      expect(File(journeys).existsSync(), isTrue);
      expect(
        declared().where(
          (journey) =>
              // A, then B, then A again.
              count(journey, r'\.switchTo\(') >= 3 &&
              journey.contains('findsNothing') &&
              count(journey, 'findsOneWidget|findsWidgets') >= 2 &&
              journey.toLowerCase().contains('profile'),
        ),
        isNotEmpty,
        reason: 'A reads, B must not see it, A reads again',
      );
    });

    test('include a profile read and logout round trip', () {
      expect(File(journeys).existsSync(), isTrue);
      expect(
        declared().where((journey) {
          final logout = journey.indexOf('.signOut(');
          if (logout < 0) return false;
          final before = journey.substring(0, logout);
          final after = journey.substring(logout);
          return before.contains('.switchTo(') &&
              before.contains(RegExp('findsOneWidget|findsWidgets')) &&
              after.contains('findsNothing') &&
              after.contains('.switchTo(') &&
              after.contains(RegExp('findsOneWidget|findsWidgets')) &&
              journey.toLowerCase().contains('profile');
        }),
        isNotEmpty,
        reason: 'Sign in, read, log out, sign in again, read again',
      );
    });

    test('reach the QA routes from test code, never from the app', () {
      final helpers = File(support).readAsStringSync();
      expect(helpers, contains('/_qa/integration/bootstrap'));
      expect(helpers, contains('/api/v2/auth/email/test-login'));
      final offenders = [
        for (final file in Directory('lib').listSync(recursive: true))
          if (file is File &&
              file.path.endsWith('.dart') &&
              RegExp(
                'statement_browser_support|/_qa/|test-login',
              ).hasMatch(file.readAsStringSync()))
            file.path,
      ];
      expect(offenders, isEmpty);
    });
  });
}

class _Probe extends StatefulWidget {
  const _Probe();

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
