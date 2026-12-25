import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/log_capture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../client/agent_client_pg_fixture.dart';
import 'oauth_email_test_support.dart' show EmailBrowser;

// Values no server output contains by chance.
const telegramName = 'Zephyrine Quillfeather';
const telegramUsername = 'zq_private_handle';
const telegramNumericId = 987654321012;

const _callbackPath = '/api/auth/telegram/callback';

/// A server without app warm-up pages. A provider that is off gets empty
/// settings, so the settings of the host are never picked up.
Future<Connection> setUpTelegramDatabase(
  DisposablePgTarget target, {
  bool needInvite = false,
  bool google = false,
  bool telegram = true,
}) => setUpAgentClientDatabase(
  target,
  isNeedInvite: needInvite,
  maxConnectionCount: 1,
  googleClientId: google ? 'side-by-side.apps.googleusercontent.com' : '',
  googleClientSecret: google ? 'fake-google-client-secret' : '',
  telegramLoginClientId: telegram ? FakeTelegramOidc.clientId : '',
  telegramLoginClientSecret: telegram ? FakeTelegramOidc.clientSecret : '',
  oauthPreloadEnabled: false,
);

/// Telegram answering for the person known as [subject].
FakeTelegramOidc telegramPerson(String subject) =>
    FakeTelegramOidc()
      ..claimOverrides.addAll({
        'sub': subject,
        'id': telegramNumericId,
        'name': telegramName,
        'preferred_username': telegramUsername,
      });

/// `[id, account_id]` of every Telegram credential of [subject].
Future<List<List<Object?>>> telegramCredentials(
  OAuthAuthorizeFixture fixture,
  String subject,
) async {
  final rows = await fixture.query(
    'SELECT id, account_id FROM public.account_credential '
    'WHERE type = @type AND identifier = @subject',
    {'type': CredentialType.oidcTelegram.wire, 'subject': subject},
  );
  return [for (final row in rows) row.toList()];
}

Future<void> addTelegramCredential(
  OAuthAuthorizeFixture fixture, {
  required String id,
  required String account,
  required String subject,
}) => fixture.query(
  'INSERT INTO public.account_credential (id, account_id, type, identifier) '
  'VALUES (@id, @account, @type, @subject)',
  {
    'id': id,
    'account': account,
    'type': CredentialType.oidcTelegram.wire,
    'subject': subject,
  },
);

/// `[id, account_id, credential_id]` of every session.
Future<List<List<Object?>>> sessionRows(OAuthAuthorizeFixture fixture) async {
  final rows = await fixture.query(
    'SELECT id, account_id, credential_id FROM public.account_session '
    'ORDER BY id',
  );
  return [for (final row in rows) row.toList()];
}

/// The address [start] sends the browser to at Telegram.
Uri expectTelegramAuthorize(Response start) {
  expect(start.statusCode, 302);
  final uri = Uri.parse(start.headers['location']!);
  expect(uri.origin, 'https://oauth.telegram.org');
  expect(uri.path, '/auth');
  return uri;
}

/// Values of the OAuth state cookies [response] sets.
List<Cookie> stateCookies(Response response) => [
  for (final header in response.headersAll['set-cookie'] ?? <String>[])
    if (Cookie.fromSetCookieValue(header) case final cookie
        when cookie.name == kCookieOAuthStateName)
      cookie,
];

void expectStateCookieCleared(Response response) {
  final cookie = stateCookies(response).single;
  expect(cookie.value, isEmpty);
  expect(cookie.maxAge, 0);
}

/// One browser signing in with Telegram.
final class TelegramSignIn {
  TelegramSignIn(this.browser, this.start);

  final EmailBrowser browser;
  final Response start;

  static Future<TelegramSignIn> begin(
    OAuthAuthorizeFixture fixture, {
    String? returnTo,
    String? invite,
  }) async {
    final browser = EmailBrowser(fixture);
    final uri = browser.uri('/api/auth/telegram/start');
    final query = {'returnTo': ?returnTo, 'invite': ?invite};
    return TelegramSignIn(
      browser,
      await browser.send(
        query.isEmpty ? uri : uri.replace(queryParameters: query),
      ),
    );
  }

  /// Telegram sends the browser back with [answer] and the state it was given.
  Future<Response> returnWith(
    FakeTelegramOidc telegram,
    Map<String, String> answer,
  ) {
    final authorize = expectTelegramAuthorize(start).queryParameters;
    telegram.claimOverrides.putIfAbsent('nonce', () => authorize['nonce']);
    final callback = Uri.parse(authorize['redirect_uri']!);
    expect(callback, browser.uri(_callbackPath));
    return telegram.serve(
      () => browser.send(
        callback.replace(
          queryParameters: {...answer, 'state': authorize['state']},
        ),
      ),
    );
  }

  /// The person agrees at Telegram.
  Future<Response> complete(FakeTelegramOidc telegram) =>
      returnWith(telegram, const {'code': FakeTelegramOidc.code});
}

/// Runs [body] and returns, beside its result, every printed line and every
/// log record of any level with its error and stack trace.
Future<({T result, List<String> output})> captureServerOutput<T>(
  Future<T> Function() body,
) async {
  final output = <String>[];
  final previousLevel = Logger.root.level;
  Logger.root.level = Level.ALL;
  final records = Logger.root.onRecord.listen(
    (record) => output.add(logRecordText(record)),
  );
  try {
    final result = await runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => output.add(line),
      ),
    );
    return (result: result, output: output);
  } finally {
    await records.cancel();
    Logger.root.level = previousLevel;
  }
}

/// [output] covers a Telegram callback and holds no secret or personal data.
void expectNoTelegramSecrets(List<String> output, FakeTelegramOidc telegram) {
  expect(
    output.where((line) => line.contains(_callbackPath)),
    isNotEmpty,
    reason: 'the callback was captured',
  );
  expect(telegram.lastIdToken, isNotEmpty);
  for (final (what, secret) in [
    ('client secret', FakeTelegramOidc.clientSecret),
    (
      'encoded client credentials',
      base64Encode(
        utf8.encode(
          '${FakeTelegramOidc.clientId}:${FakeTelegramOidc.clientSecret}',
        ),
      ),
    ),
    ('authorization code', FakeTelegramOidc.code),
    ('ID token', telegram.lastIdToken!),
    ('name', telegramName),
    ('username', telegramUsername),
    ('numeric id', '$telegramNumericId'),
  ]) {
    expect(
      output.where((line) => line.contains(secret)),
      isEmpty,
      reason: 'the Telegram $what must not be logged',
    );
  }
}
