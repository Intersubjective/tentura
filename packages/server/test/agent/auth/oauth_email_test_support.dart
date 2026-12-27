// The workspace resolves the HTML parser through Flutter.
// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io' show Cookie;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../../support/disposable_pg_target.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../authorize/oauth_page_test_support.dart';
import '../client/agent_client_pg_fixture.dart';

const emailAccount = 'Uoauthbrowser';
const registeredEmail = 'returning-member@example.test';
const secondRegisteredEmail = 'second-address@example.test';
const emailInput = 'input[type="email"], input[autocomplete="email"]';
const codeInput =
    'input[autocomplete="one-time-code"], input[name="code"], '
    'input[name="email_code"], input[name="emailCode"]';
const inviteInput =
    'input[name="inviteCode"], input[name="invite_code"], input[name="invite"]';

final class OAuthEmailFixture {
  OAuthEmailFixture._(this.oauth, this.mail);

  final OAuthAuthorizeFixture oauth;
  final List<DeliveredEmail> mail;

  static Future<OAuthEmailFixture> start(
    DisposablePgTarget target, {
    bool needInvite = false,
    int? maxConnectionCount,
    void Function()? registerOverrides,
  }) async {
    final mail = <DeliveredEmail>[];
    // Keep the real EmailSenderPort adapter and intercept its delivery so the
    // assertions inspect the rendered message a recipient would receive.
    final oauth = await http.runWithClient(
      () => OAuthAuthorizeFixture.start(
        target,
        setUpDatabase: (target) {
          registerOverrides?.call();
          return setUpAgentClientDatabase(
            target,
            isNeedInvite: needInvite,
            maxConnectionCount: maxConnectionCount,
            captureOutgoingEmail: true,
          );
        },
      ),
      () => MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url, Uri.https('api.resend.com', '/emails'));
        mail.add(
          DeliveredEmail(jsonDecode(request.body) as Map<String, Object?>),
        );
        return http.Response('{"id":"test-mail"}', 200);
      }),
    );
    await oauth.query(
      'INSERT INTO public.account_credential (id, account_id, type, identifier) '
      "VALUES ('Creturning', @account, 'email_otp', @email), "
      "('Csecond', @account, 'email_otp', @secondEmail)",
      {
        'account': emailAccount,
        'email': registeredEmail,
        'secondEmail': secondRegisteredEmail,
      },
    );
    return OAuthEmailFixture._(oauth, mail);
  }

  Future<void> reset() async {
    await oauth.query('DELETE FROM public.email_auth_transaction');
    await oauth.reset();
    await oauth.query('DELETE FROM public.account_session');
    mail.clear();
  }

  Future<OAuthEmailPage> openLogin(String state) async {
    final browser = EmailBrowser(oauth);
    final initial = await expectOAuthHtml(
      browser.receive(await oauth.authorize(state: state)),
    );
    final rows = await oauth.query(
      'SELECT id::text FROM public.oauth_authorize_tx WHERE state = @state',
      {'state': state},
    );
    expect(rows, hasLength(1));
    final tx = rows.single.single! as String;
    expectLoginPage(initial, tx);
    final document = await expectOAuthHtml(
      await browser.send(browser.uri('/oauth/authorize?tx=$tx')),
    );
    expectLoginPage(document, tx);
    return OAuthEmailPage(browser, tx, document);
  }

  Future<int> sessionCount({String? account}) async {
    final result = await oauth.query(
      'SELECT count(*) FROM public.account_session'
      '${account == null ? '' : ' WHERE account_id = @account'}',
      {'account': ?account},
    );
    return result.single.single! as int;
  }

  Future<List<String>> accountsForEmail(String email) async {
    final result = await oauth.query(
      'SELECT account_id FROM public.account_credential '
      "WHERE type = 'email_otp' AND identifier = @email",
      {'email': email},
    );
    return result.map((row) => row.single! as String).toList();
  }

  Future<Map<String, Object?>> emailTransaction(String email) async {
    final rows = await oauth.query(
      // Read the complete row as JSON so an absent migration is reported as
      // a missing field by the assertion instead of an undefined-column error.
      'SELECT to_jsonb(e)::text FROM public.email_auth_transaction e '
      'WHERE normalized_email = @email',
      {'email': email},
    );
    expect(rows, hasLength(1), reason: 'email transactions for $email');
    return jsonDecode(rows.single.single! as String) as Map<String, Object?>;
  }
}

final class DeliveredEmail {
  DeliveredEmail(this.payload);

  final Map<String, Object?> payload;

  String get text => payload['text']! as String;
  String get markup => payload['html']! as String;

  Uri get magicLink {
    final verifyLinks = html
        .parse(markup)
        .querySelectorAll('a[href]')
        .map((anchor) => Uri.parse(anchor.attributes['href']!))
        .where((link) => link.path == '/auth/email/verify');
    expect(verifyLinks, hasLength(1), reason: 'a magic link in the email body');
    final link = verifyLinks.single;
    expect(link.queryParameters['t'], isNotEmpty);
    return link;
  }

  Iterable<String> get sixDigitNumbers => RegExp(r'\b[0-9]{6}\b')
      .allMatches(
        '$text\n${html.parse(markup).body?.text ?? ''}'.replaceAll(
          RegExp(r'https?://\S+'),
          '',
        ),
      )
      .map((match) => match[0]!)
      .toSet();

  String get code {
    final codes = sixDigitNumbers;
    expect(codes, hasLength(1), reason: 'a six-digit code in the email body');
    return codes.single;
  }
}

final class EmailBrowser {
  EmailBrowser(this.fixture);

  final OAuthAuthorizeFixture fixture;
  final _cookies = <String, String>{};

  Uri uri(String path) => Uri.parse(fixture.origin).resolve(path);

  EmailBrowser fork() => EmailBrowser(fixture).._cookies.addAll(_cookies);

  Response receive(Response response) {
    for (final header in response.headersAll['set-cookie'] ?? <String>[]) {
      final cookie = Cookie.fromSetCookieValue(header);
      if (cookie.maxAge == 0) {
        _cookies.remove(cookie.name);
      } else {
        _cookies[cookie.name] = cookie.value;
      }
    }
    return response;
  }

  Future<Response> send(
    Uri uri, {
    Map<String, List<String>>? fields,
    String? acceptLanguage,
  }) async {
    expect(uri.origin, fixture.origin);
    return receive(
      await fixture.api(
        Request(
          fields == null ? 'GET' : 'POST',
          uri,
          headers: {
            'accept-language': ?acceptLanguage,
            if (_cookies.isNotEmpty)
              'cookie': _cookies.entries
                  .map((c) => '${c.key}=${c.value}')
                  .join('; '),
            if (fields != null) ...{
              // Chromium sends an opaque Origin for form navigation from a
              // page with Referrer-Policy: no-referrer.
              'origin': 'null',
              'sec-fetch-site': 'same-origin',
              'content-type': 'application/x-www-form-urlencoded',
            },
          },
          body: fields == null ? null : Uri(queryParameters: fields).query,
        ),
      ),
    );
  }

  Future<Response> startOrdinaryEmail(String email) async => receive(
    await fixture.api(
      Request(
        'POST',
        uri('/api/v2/auth/email/start'),
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({'email': email}),
      ),
    ),
  );

  Future<RenderedOAuthForm> openMagicLink(Uri link) async {
    final document = await expectOAuthHtml(await send(link));
    return renderedEmailForm(document, link, 'input[name="t"]');
  }

  Future<Response> submit(RenderedOAuthForm form) =>
      send(form.action, fields: form.fields);

  Future<({Document document, Uri uri})> htmlAfter(
    Response response,
    Uri currentUri, {
    bool allowRefusal = false,
  }) async {
    final Response page;
    final Uri pageUri;
    if (response.statusCode >= 300 && response.statusCode < 400) {
      final location = response.headers['location'];
      expect(location, isNotNull);
      pageUri = currentUri.resolve(location!);
      page = await send(pageUri);
    } else {
      page = response;
      pageUri = currentUri;
    }
    final content = await page.readAsString();
    expect(
      page.statusCode,
      allowRefusal ? anyOf(200, inInclusiveRange(400, 499)) : 200,
      reason: content,
    );
    expect(page.mimeType, 'text/html', reason: content);
    return (document: html.parse(content), uri: pageUri);
  }
}

final class OAuthEmailPage {
  OAuthEmailPage(this.browser, this.tx, this.document);

  final EmailBrowser browser;
  final String tx;
  final Document document;
  Uri get resumeUri => browser.uri('/oauth/authorize?tx=$tx');

  Future<({Response response, Uri action})> requestEmail(
    String email, {
    String? invite,
  }) async {
    final form = renderedEmailForm(document, resumeUri, emailInput);
    final fields = {
      ...form.fields,
      document.querySelector(emailInput)!.attributes['name']!: [email],
    };
    if (invite != null) {
      final input = document.querySelector(inviteInput);
      expect(input, isNotNull, reason: 'invite-code input on OAuth login');
      fields[input!.attributes['name']!] = [invite];
    }
    return (
      response: await browser.send(form.action, fields: fields),
      action: form.action,
    );
  }

  Future<EmailCodePage> startEmail(String email, {String? invite}) async {
    final start = await requestEmail(email, invite: invite);
    expectNoSessionCookie(start.response);
    final page = await browser.htmlAfter(start.response, start.action);
    return EmailCodePage(browser, page.document, page.uri);
  }

  void expectContinuation(Response response) {
    expect(
      sessionCookie(response),
      isNotEmpty,
      reason: 'authenticated session',
    );
    expect(response.statusCode, anyOf(302, 303));
    final location = response.headers['location'];
    expect(location, isNotNull);
    expect(
      resumeUri.resolve(location!),
      resumeUri,
      reason: 'same OAuth transaction',
    );
  }

  Future<void> expectConsent(Response response) async {
    expectContinuation(response);
    final consent = await expectOAuthHtml(await browser.send(resumeUri));
    expect(consent.querySelector('input[name="tx"]')?.attributes['value'], tx);
    expect(
      consent.querySelector('input[name="csrf"]')?.attributes['value'],
      isNotEmpty,
    );
    expect(
      consentScopes(consent).map((scope) => scope.attributes['value']),
      unorderedEquals(authorizeScopes),
    );
  }
}

final class EmailCodePage {
  EmailCodePage(this.browser, Document document, Uri pageUri)
    : form = renderedEmailForm(document, pageUri, codeInput),
      field = document.querySelector(codeInput)!.attributes['name']!;

  final EmailBrowser browser;
  final RenderedOAuthForm form;
  final String field;

  Future<Response> enter(String code) => browser.send(
    form.action,
    fields: {
      ...form.fields,
      field: [code],
    },
  );

  Future<EmailCodePage> expectRetry(Response response) async {
    expectNoSessionCookie(response);
    final page = await browser.htmlAfter(
      response,
      form.action,
      allowRefusal: true,
    );
    return EmailCodePage(browser, page.document, page.uri);
  }
}

RenderedOAuthForm renderedEmailForm(Document page, Uri uri, String selector) {
  final input = page.querySelector(selector);
  expect(
    input,
    isNotNull,
    reason: 'the page renders a form input matching $selector',
  );
  expect(input!.attributes['name'], isNotEmpty);
  final inputForm = page
      .querySelectorAll('form')
      .where((form) => form.querySelectorAll(selector).contains(input))
      .firstOrNull;
  expect(inputForm, isNotNull, reason: 'the sign-in input belongs to a form');
  final submit = inputForm!.querySelector(
    'button:not([type]), button[type="submit"], input[type="submit"]',
  );
  expect(submit, isNotNull, reason: 'the sign-in form can be submitted');
  return RenderedOAuthForm.fromSubmit(page, submit!, uri);
}

String? sessionCookie(Response response) =>
    (response.headersAll['set-cookie'] ?? <String>[])
        .map(Cookie.fromSetCookieValue)
        .where(
          (cookie) => cookie.name == getIt<SessionCase>().sessionCookieName(),
        )
        .firstOrNull
        ?.value;

void expectNoSessionCookie(Response response) =>
    expect(sessionCookie(response), isNull, reason: 'no session was issued');
