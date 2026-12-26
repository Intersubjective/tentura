// The workspace resolves the HTML parser through Flutter.
// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:logging/logging.dart';
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/fake_telegram_oidc.dart';
import '../../support/log_capture.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import '../client/agent_client_pg_fixture.dart';
import 'oauth_email_test_support.dart' show EmailBrowser, sessionCookie;
import 'oauth_google_test_support.dart' show googleTestClientId;

// Values no server output contains by chance.
const telegramName = 'Zephyrine Quillfeather';
const telegramUsername = 'zq_private_handle';
const telegramNumericId = 987654321012;

const _callbackPath = '/api/auth/telegram/callback';

/// A server without app warm-up pages unless [preload] is set. A provider that
/// is off gets empty settings, so the settings of the host are never picked up.
Future<Connection> setUpTelegramDatabase(
  DisposablePgTarget target, {
  bool needInvite = false,
  bool google = false,
  bool telegram = true,
  bool preload = false,
}) => setUpAgentClientDatabase(
  target,
  isNeedInvite: needInvite,
  maxConnectionCount: 1,
  googleClientId: google ? googleTestClientId : '',
  googleClientSecret: google ? 'fake-google-client-secret' : '',
  telegramLoginClientId: telegram ? FakeTelegramOidc.clientId : '',
  telegramLoginClientSecret: telegram ? FakeTelegramOidc.clientSecret : '',
  oauthPreloadEnabled: preload,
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
    Map<String, String> answer, {
    String? acceptLanguage,
  }) {
    final authorize = expectTelegramAuthorize(start).queryParameters;
    telegram.claimOverrides.putIfAbsent('nonce', () => authorize['nonce']);
    final callback = Uri.parse(authorize['redirect_uri']!);
    expect(callback, browser.uri(_callbackPath));
    return telegram.serve(
      () => browser.send(
        callback.replace(
          queryParameters: {...answer, 'state': authorize['state']},
        ),
        acceptLanguage: acceptLanguage,
      ),
    );
  }

  /// The person agrees at Telegram.
  Future<Response> complete(
    FakeTelegramOidc telegram, {
    String? acceptLanguage,
  }) => returnWith(
    telegram,
    const {'code': FakeTelegramOidc.code},
    acceptLanguage: acceptLanguage,
  );
}

const createProfileLabel = (
  en: 'Create a new profile',
  ru: 'Создать новый профиль',
);
const haveProfileLabel = (
  en: 'I already have a profile',
  ru: 'У меня уже есть профиль',
);

/// Cookies [response] sets besides the OAuth state and the session.
List<Cookie> confirmationCookies(Response response) => [
  for (final header in response.headersAll['set-cookie'] ?? <String>[])
    if (Cookie.fromSetCookieValue(header) case final cookie
        when cookie.value.isNotEmpty &&
            cookie.name != kCookieOAuthStateName &&
            cookie.name != getIt<SessionCase>().sessionCookieName())
      cookie,
];

/// The page asking whether to create a profile for an unknown Telegram person.
final class TelegramConfirmation {
  TelegramConfirmation._(
    this.browser,
    this.response,
    this.markup,
    this.cookie,
  ) : document = html.parse(markup);

  /// Reads the page from [callback], the answer to the Telegram callback.
  static Future<TelegramConfirmation> read(
    EmailBrowser browser,
    Response callback,
  ) async {
    final markup = await callback.readAsString();
    expect(
      callback.statusCode,
      200,
      reason:
          'the callback asks before creating a profile, but answered '
          '${callback.headers['location']} $markup',
    );
    expect(callback.mimeType, 'text/html');
    final cookies = confirmationCookies(callback);
    expect(cookies, hasLength(1), reason: 'one confirmation cookie');
    return TelegramConfirmation._(browser, callback, markup, cookies.single);
  }

  /// A new Telegram person signs in and is shown the page.
  static Future<TelegramConfirmation> open(
    OAuthAuthorizeFixture fixture,
    FakeTelegramOidc telegram, {
    String? returnTo,
    String? invite,
    String? acceptLanguage,
  }) async {
    final login = await TelegramSignIn.begin(
      fixture,
      returnTo: returnTo,
      invite: invite,
    );
    return read(
      login.browser,
      await login.complete(telegram, acceptLanguage: acceptLanguage),
    );
  }

  final EmailBrowser browser;
  final Response response;
  final String markup;
  final Cookie cookie;
  final Document document;

  Uri get uri => browser.uri(_callbackPath);

  /// The only link or button labelled [label].
  Element control(({String en, String ru}) label) {
    final found = document
        .querySelectorAll('a, button, input[type="submit"]')
        .where(
          (control) => [label.en, label.ru].contains(
            pageText(
              control.localName == 'input'
                  ? control.attributes['value']
                  : control.text,
            ),
          ),
        );
    expect(found, hasLength(1), reason: 'the control "${label.en}"');
    return found.single;
  }

  /// The form behind "Create a new profile".
  RenderedOAuthForm get form =>
      RenderedOAuthForm.fromSubmit(document, control(createProfileLabel), uri);

  Future<Response> createProfile() => browser.submit(form);

  /// Activates "I already have a profile", be it a link or a form button.
  Future<Response> chooseExistingProfile() {
    final control = this.control(haveProfileLabel);
    if (control.localName == 'a') {
      return browser.send(uri.resolve(control.attributes['href']!));
    }
    return browser.submit(RenderedOAuthForm.fromSubmit(document, control, uri));
  }
}

/// Every row a sign-up could add or change: accounts, credentials, sessions
/// and the owners of used invites.
Future<List<List<Object?>>> signUpRows(OAuthAuthorizeFixture fixture) async {
  final rows = await fixture.query('''
SELECT 'account', id, NULL FROM public."user"
UNION ALL SELECT 'credential', id, account_id FROM public.account_credential
UNION ALL SELECT 'session', id::text, account_id FROM public.account_session
UNION ALL SELECT 'invite', id, invited_id FROM public.invitation
ORDER BY 1, 2''');
  return [for (final row in rows) row.toList()];
}

/// The account the session cookie of [response] signs in to.
Future<String?> signedInAccount(Response response) =>
    getIt<SessionCase>().resolveAccountId(sessionCookie(response));

EmailBrowser signedInBrowser(
  OAuthAuthorizeFixture fixture,
  BrowserSession session,
) =>
    EmailBrowser(fixture)
      ..receive(Response.ok('', headers: {'set-cookie': session.cookie}));

/// The bearer token the app gets for [session].
Future<String> bearerFor(
  OAuthAuthorizeFixture fixture,
  BrowserSession session,
) async {
  final response = await fixture.api(
    Request(
      'POST',
      Uri.parse('${fixture.origin}/api/v2/session/access-token'),
      headers: {'cookie': session.cookie},
    ),
  );
  expect(response.statusCode, 200);
  final body =
      jsonDecode(await response.readAsString()) as Map<String, Object?>;
  return body['access_token']! as String;
}

Future<Response> telegramLinkIntent(
  OAuthAuthorizeFixture fixture, {
  String? bearer,
}) async => fixture.api(
  Request(
    'POST',
    Uri.parse('${fixture.origin}/api/auth/telegram/link/intent'),
    headers: {if (bearer != null) 'authorization': 'Bearer $bearer'},
  ),
);

/// The link address the app opens for the account of [session].
Future<Uri> telegramLinkUrl(
  OAuthAuthorizeFixture fixture,
  BrowserSession session,
) async {
  final response = await telegramLinkIntent(
    fixture,
    bearer: await bearerFor(fixture, session),
  );
  final body = await response.readAsString();
  expect(response.statusCode, 200, reason: body);
  return Uri.parse(
    (jsonDecode(body) as Map<String, Object?>)['url']! as String,
  );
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

/// [output] covers a Telegram callback and holds no secret or personal data,
/// nor the value of [confirmation].
void expectNoTelegramSecrets(
  List<String> output,
  FakeTelegramOidc telegram, {
  Cookie? confirmation,
}) {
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
    if (confirmation != null) ('confirmation cookie', confirmation.value),
  ]) {
    expect(
      output.where((line) => line.contains(secret)),
      isEmpty,
      reason: 'the Telegram $what must not be logged',
    );
  }
}
