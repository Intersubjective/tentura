// Shared setup for the statement browser journeys: deterministic seeding,
// actor switching, cleanup and viewport resizing over the existing QA routes.
//
// Loadable by the Dart VM test runner: no browser-only imports here. The HTTP
// client, the origins and the QA token are passed in.
//
// No failure message repeats a response body: it may hold tokens or
// statement text.

import 'dart:convert';

import 'package:ferry/ferry.dart' show OperationRequest, RequestSerializer;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_decide.req.gql.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_publish.req.gql.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_submit.req.gql.dart';
import 'package:tentura/features/statement/data/gql/_g/statement_withdraw.req.gql.dart';

const _localHosts = {'localhost', '127.0.0.1', 'dev.lvh.me'};
const _qaEmailSuffix = '@test.tentura.local';
const _accountTimeout = Duration(seconds: 20);

/// A disposable QA account.
class StatementActor {
  const StatementActor({required this.email, required this.userId});

  final String email;
  final String userId;
}

/// The two accounts a seed creates.
enum StatementSeedRole { author, helper }

/// A statement written by [by] about [about].
class SeedStatement {
  const SeedStatement({
    required this.by,
    required this.about,
    required this.text,
    this.pending = false,
  });

  final StatementSeedRole by;
  final StatementSeedRole about;
  final String text;

  /// Left for the other actor to review, instead of approved by them.
  final bool pending;
}

class StatementSeed {
  const StatementSeed({required this.author, required this.helper});

  final StatementActor author;
  final StatementActor helper;
}

class StatementBrowserSupport {
  /// Refuses, before anything can be sent, a [pageOrigin] or a [serverName]
  /// that is not a local server.
  StatementBrowserSupport({
    required this.client,
    required this.pageOrigin,
    required this.serverName,
    required this.qaToken,
  }) {
    for (final origin in [pageOrigin.toString(), serverName]) {
      final uri = Uri.tryParse(origin);
      if (uri == null ||
          !(uri.isScheme('http') || uri.isScheme('https')) ||
          !_localHosts.contains(uri.host)) {
        throw ArgumentError('Refused non-local origin "$origin"');
      }
    }
  }

  final http.Client client;
  final Uri pageOrigin;
  final String serverName;
  final String qaToken;

  /// Seeded statements that are not withdrawn yet, with their authors.
  final _seeded = <({String statementId, StatementActor author})>[];

  /// Creates the two actors of [runId] and their [statements]. A statement
  /// about the other actor is approved by them, so it shows on their profile,
  /// unless it is [SeedStatement.pending].
  Future<StatementSeed> seed({
    required String runId,
    List<SeedStatement> statements = const [],
    String? authorEmail,
    String? helperEmail,
  }) async {
    for (final email in [?authorEmail, ?helperEmail]) {
      _requireQaEmail('seed', email);
    }
    final response = await _post(
      'bootstrap',
      '/_qa/integration/bootstrap',
      body: {
        'runId': runId,
        'authorEmail': ?authorEmail,
        'helperEmail': ?helperEmail,
      },
      bearer: qaToken,
    );
    StatementActor actor(String role) {
      final email = _string('bootstrap', response, '${role}Email');
      _requireQaEmail('seed', email);
      return StatementActor(
        email: email,
        userId: _string('bootstrap', response, '${role}UserId'),
      );
    }

    final seed = StatementSeed(
      author: actor('author'),
      helper: actor('helper'),
    );
    StatementActor of(StatementSeedRole role) => switch (role) {
      StatementSeedRole.author => seed.author,
      StatementSeedRole.helper => seed.helper,
    };
    for (final (index, statement) in statements.indexed) {
      final author = of(statement.by);
      final subject = of(statement.about);
      final selfDescription = statement.by == statement.about;
      final field = selfDescription ? 'statementPublish' : 'statementSubmit';
      final submissionKey = '$runId-$index';
      final receipt = await _write(
        author,
        field,
        selfDescription
            ? GStatementPublishReq(
                (b) => b.vars
                  ..text = statement.text
                  ..submissionKey = submissionKey,
              )
            : GStatementSubmitReq(
                (b) => b.vars
                  ..subjectId = subject.userId
                  ..text = statement.text
                  ..submissionKey = submissionKey,
              ),
      );
      if (receipt is! Map<String, dynamic>) {
        throw StateError('$field returned no receipt');
      }
      _seeded.add((
        statementId: _string(field, receipt, 'statementId'),
        author: author,
      ));
      if (!selfDescription && !statement.pending) {
        final revisionId = _string(field, receipt, 'revisionId');
        await _write(
          subject,
          'statementDecide',
          GStatementDecideReq(
            (b) => b.vars
              ..revisionId = revisionId
              ..decision = 'approved',
          ),
        );
      }
    }
    if (statements.isNotEmpty) await _endBorrowedSession();
    return seed;
  }

  /// Signs the current account out and [actor] in.
  Future<void> switchTo(StatementActor actor) async {
    _requireQaEmail('switch', actor.email);
    await signOut();
    await _testLogin(actor);
    final accountId = await GetIt.I<AuthCase>().tryBootstrapSession();
    if (accountId != actor.userId) {
      throw StateError(
        'switch: expected account ${actor.userId}, '
        'got ${accountId ?? 'none'}',
      );
    }
    await _awaitAccount('switch', actor.userId);
  }

  Future<void> signOut() async {
    final auth = GetIt.I<AuthCubit>();
    if (auth.state.currentAccountId.isEmpty) return;
    await auth.signOut();
    await _awaitAccount('sign out', '');
  }

  /// Withdraws what was seeded while [reader] stays signed in to the app, as
  /// its authors would do on another device.
  Future<void> withdrawBehind(StatementActor reader) async {
    _requireQaEmail('withdraw', reader.email);
    for (final statement in [..._seeded]) {
      await _write(
        statement.author,
        'statementWithdraw',
        GStatementWithdrawReq(
          (b) => b.vars.statementId = statement.statementId,
        ),
      );
      _seeded.remove(statement);
    }
    await _testLogin(reader); // The session cookie is the reader's again.
  }

  /// Signs out and withdraws what was seeded. A statement whose withdrawal
  /// fails is kept for the next call; the first failure is reported.
  Future<void> cleanup() async {
    // The app first: the withdrawals below change the session cookie.
    await signOut();
    if (_seeded.isEmpty) return;
    (Object, StackTrace)? failure;
    for (final statement in [..._seeded]) {
      try {
        await _write(
          statement.author,
          'statementWithdraw',
          GStatementWithdrawReq(
            (b) => b.vars.statementId = statement.statementId,
          ),
        );
        _seeded.remove(statement);
      } on Object catch (error, stackTrace) {
        failure ??= (error, stackTrace);
      }
    }
    await _endBorrowedSession();
    if (failure case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  /// Runs [body] and then [cleanup], reporting the failure of [body] first.
  Future<T> withCleanup<T>(Future<T> Function() body) async {
    final T result;
    try {
      result = await body();
    } on Object {
      try {
        await cleanup();
      } on Object catch (error) {
        debugPrint('Statement cleanup failed too: $error');
      }
      rethrow;
    }
    await cleanup();
    return result;
  }

  Future<void> _awaitAccount(String step, String accountId) async {
    final auth = GetIt.I<AuthCubit>();
    if (auth.state.currentAccountId == accountId) return;
    await auth.stream
        .firstWhere((state) => state.currentAccountId == accountId)
        .timeout(
          _accountTimeout,
          onTimeout: () => throw StateError(
            '$step: the app did not reach account "$accountId"',
          ),
        );
  }

  /// Runs one statement mutation as [actor] and returns its [field].
  Future<Object?> _write(
    StatementActor actor,
    String field,
    OperationRequest<Object?, Object?> request,
  ) async {
    await _testLogin(actor);
    final session = await _post(
      'access token',
      '/api/v2/session/access-token',
    );
    final response = await _post(
      field,
      '/api/v2/graphql',
      body: const RequestSerializer().serializeRequest(request.execRequest),
      bearer: _string('access token', session, 'access_token'),
    );
    final data = response['data'];
    if (response['errors'] != null || data is! Map<String, dynamic>) {
      throw StateError('$field failed with a GraphQL error');
    }
    return data[field];
  }

  Future<void> _testLogin(StatementActor actor) => _post(
    'test-login',
    '/api/v2/auth/email/test-login',
    body: {'email': actor.email},
  );

  /// Leaves no session cookie of a seeded actor behind.
  Future<void> _endBorrowedSession() =>
      _post('session logout', '/api/v2/session/logout');

  Future<Map<String, dynamic>> _post(
    String step,
    String path, {
    Map<String, dynamic> body = const {},
    String? bearer,
  }) async {
    final response = await client.post(
      pageOrigin.resolve(path),
      headers: {
        'Content-Type': 'application/json',
        if (bearer != null) 'Authorization': 'Bearer $bearer',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('$step failed (HTTP ${response.statusCode})');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      // Its message would quote the body.
      decoded = null;
    }
    if (decoded is! Map<String, dynamic>) {
      throw StateError('$step returned no JSON object');
    }
    return decoded;
  }

  static String _string(String step, Map<String, dynamic> from, String key) {
    final value = from[key];
    if (value is! String || value.isEmpty) {
      throw StateError('$step: the response has no $key');
    }
    return value;
  }

  static void _requireQaEmail(String step, String email) {
    if (!email.endsWith(_qaEmailSuffix)) {
      throw ArgumentError('$step: only $_qaEmailSuffix accounts are allowed');
    }
  }
}

/// Gives the test a viewport of [size] logical pixels until it ends.
Future<void> resizeViewport(WidgetTester tester, Size size) async {
  if (size.width <= 0 || size.height <= 0) {
    throw ArgumentError.value(
      size,
      'size',
      'needs a positive width and height',
    );
  }
  final view = tester.view;
  final ratio = view.devicePixelRatio;
  final physicalSize = view.physicalSize;
  addTearDown(() {
    view
      ..devicePixelRatio = ratio
      ..physicalSize = physicalSize;
  });
  view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  await tester.pump();
}

/// Independent read-back and second-device actions, without signing the
/// running application out. Never borrow a non-fixture account.
extension StatementBrowserPeer on StatementBrowserSupport {
  Future<T> actAs<T extends Object>(
    StatementActor actor,
    OperationRequest<T, Object?> request, {
    StatementActor? restore,
    bool hasura = false,
  }) async {
    StatementBrowserSupport._requireQaEmail('peer', actor.email);
    if (restore != null) {
      StatementBrowserSupport._requireQaEmail('restore', restore.email);
    }
    if (restore != null) await _testLogin(actor);
    try {
      final session = await _post(
        'read session',
        '/api/v2/session/access-token',
      );
      // Check the server session, not only the app's account: second-device
      // actions temporarily replace the shared browser cookie.
      if (session['subject'] != actor.userId) {
        throw StateError('Fixture session does not match the requested actor');
      }
      final result = await _post(
        'observe',
        hasura ? '/api/v1/graphql' : '/api/v2/graphql',
        bearer: StatementBrowserSupport._string(
          'token',
          session,
          'access_token',
        ),
        body: const RequestSerializer().serializeRequest(request.execRequest),
      );
      if (result['errors'] != null) {
        throw StateError('Fixture observation failed');
      }
      final data = result['data'];
      if (data is! Map<String, dynamic>) {
        throw StateError('Fixture observation missing data');
      }
      return request.parseData(data) ??
          (throw StateError('Invalid fixture observation'));
    } finally {
      if (restore != null) await _testLogin(restore);
    }
  }

  Future<void> nameActor(StatementActor actor, String displayName) async {
    StatementBrowserSupport._requireQaEmail('name', actor.email);
    await _testLogin(actor);
    try {
      final response = await client.patch(
        pageOrigin.resolve('/api/v2/accounts/me/profile'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'displayName': displayName}),
      );
      if (response.statusCode != 200) {
        throw StateError('QA profile setup failed');
      }
    } finally {
      await _endBorrowedSession();
    }
  }
}
