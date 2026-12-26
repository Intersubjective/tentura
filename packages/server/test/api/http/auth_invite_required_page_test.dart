// The workspace resolves the HTML parser through Flutter.
// ignore_for_file: depend_on_referenced_packages

import 'package:html/parser.dart' as html_parser;
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/auth_oidc_controller.dart';
import 'package:tentura_server/api/http/auth_invite_required_page.dart';
import 'package:tentura_server/api/http/oauth_state_codec.dart';
import 'package:tentura_server/domain/entity/oidc_identity.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/oidc_provider_port.dart';
import 'package:tentura_server/domain/port/session_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/oidc_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/env.dart';

import '../../domain/use_case/invitation_case_mocks.mocks.dart';
import '../../support/build_test_invitation_case.dart';

const _tx = '6f1c2b3a-4d5e-4f60-8a9b-0c1d2e3f4a5b';

/// A provider that vouches for a person Tentura does not know.
final class _UnknownPersonProvider implements OidcProviderPort {
  _UnknownPersonProvider(this.id);

  @override
  final OidcProviderId id;

  @override
  bool get isConfigured => true;

  @override
  Future<OidcIdentity> exchangeCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
    required String expectedNonce,
  }) async => const OidcIdentity(sub: 'unknown-person', name: 'Ada');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A refused sign-in must never reach the session store.
final class _NoSessions implements SessionRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The page a person sees when the sign-in with [provider], started from an
/// assistant authorization page, is refused for lack of an invite.
Future<String> _refusalAfter(
  OidcProviderId provider, {
  required bool ru,
}) async {
  // An invite-only server, and a person with no account and no invite.
  final env = Env(environment: Environment.test, isNeedInvite: true);
  final logger = Logger('InviteRequiredPageTest');
  final users = MockUserRepositoryPort();
  when(
    users.getByCredential(
      type: anyNamed('type'),
      identifier: anyNamed('identifier'),
    ),
  ).thenThrow(const IdNotFoundException());
  final invitations = MockInvitationRepositoryPort();
  final contacts = MockVerifiedContactRepositoryPort();
  when(contacts.findAccountIdsByContacts(any)).thenAnswer((_) async => {});
  final credentials = CredentialAuthCase(
    users,
    contacts,
    invitations,
    buildTestInvitationCase(
      invitationRepo: invitations,
      userRepo: users,
      beaconRepo: MockBeaconRepositoryPort(),
      friendshipLookup: MockVoteUserFriendshipLookupPort(),
      contactRepo: MockUserContactRepositoryPort(),
      env: env,
      logger: logger,
    ),
    env: env,
    logger: logger,
  );
  final codec = OAuthStateCodec(env);
  final cookie = codec.encode(
    OAuthStatePayload(
      provider: provider,
      state: 'state123',
      codeVerifier: 'verifier',
      nonce: 'nonce456',
      returnTo: '${env.publicOrigin}/oauth/authorize?tx=$_tx',
    ),
  );
  final response =
      await AuthOidcController(
        env,
        _UnknownPersonProvider(provider),
        OidcCase(credentials, users, env: env, logger: logger),
        SessionCase(
          _NoSessions(),
          AuthCase(users, invitations, env: env, logger: logger),
          env: env,
          logger: logger,
        ),
        codec,
      ).callback(
        Request(
          'GET',
          Uri.parse(
            'http://localhost/api/auth/${provider.slug}/callback'
            '?code=abc&state=state123',
          ),
          headers: {
            'cookie': '$kCookieOAuthStateName=$cookie',
            'accept-language': ru ? 'ru-RU,ru;q=0.9' : 'en-US,en;q=0.9',
          },
        ),
      );
  expect(response.statusCode, 403);
  return response.readAsString();
}

void main() {
  const origin = 'https://dev.tentura.io';

  group('publicLandingUrl', () {
    test('ensures trailing slash', () {
      expect(publicLandingUrl(origin), '$origin/');
      expect(publicLandingUrl('$origin/'), '$origin/');
    });
  });

  group('invitePageUrlFromReturnTo', () {
    test('parses relative invite path', () {
      expect(
        invitePageUrlFromReturnTo(
          returnTo: '/invite/Iabc123',
          publicOrigin: origin,
        ),
        '$origin/invite/Iabc123',
      );
    });

    test('parses absolute invite URL', () {
      expect(
        invitePageUrlFromReturnTo(
          returnTo: '$origin/invite/Iabc123',
          publicOrigin: origin,
        ),
        '$origin/invite/Iabc123',
      );
    });

    test('returns null for non-invite return', () {
      expect(
        invitePageUrlFromReturnTo(returnTo: '/', publicOrigin: origin),
        isNull,
      );
    });
  });

  group('renderAuthInviteRequiredPage', () {
    test('includes landing CTA and recovery copy', () {
      final html = renderAuthInviteRequiredPage(
        landingUrl: '$origin/',
      );
      expect(html, contains('No account found for this sign-in'));
      expect(html, contains('href="$origin/"'));
      expect(html, contains('Back to sign in'));
      expect(html, contains('invite link or code'));
    });

    test('includes optional invite return CTA', () {
      final html = renderAuthInviteRequiredPage(
        landingUrl: '$origin/',
        inviteUrl: '$origin/invite/Iabc123',
      );
      expect(html, contains('Return to your invite'));
      expect(html, contains('href="$origin/invite/Iabc123"'));
    });

    test('localizes the optional invite return CTA in Russian', () {
      final html = renderAuthInviteRequiredPage(
        landingUrl: '$origin/',
        ru: true,
        inviteUrl: '$origin/invite/Iabc123',
      );
      expect(
        html,
        contains('href="$origin/invite/Iabc123">Вернуться к приглашению'),
      );
      expect(html, isNot(contains('Return to your invite')));
    });

    for (final ru in [false, true]) {
      test(
        'a ${ru ? 'Russian' : 'English'} refusal that names no provider, as '
        'after email sign-in, does not suggest adding Telegram',
        () {
          final html = renderAuthInviteRequiredPage(
            landingUrl: '$origin/',
            ru: ru,
          );
          expect(html, isNot(contains('Telegram')));
          expect(html, isNot(contains('<form')));
        },
      );
    }
  });

  group('The invite-required page after a provider sign-in', () {
    for (final (:provider, :ru, :button) in [
      (
        provider: OidcProviderId.telegram,
        ru: false,
        button: 'Sign up with Telegram',
      ),
      (
        provider: OidcProviderId.telegram,
        ru: true,
        button: 'Зарегистрироваться через Telegram',
      ),
      (
        provider: OidcProviderId.google,
        ru: false,
        button: 'Sign up with Google',
      ),
      (
        provider: OidcProviderId.google,
        ru: true,
        button: 'Зарегистрироваться через Google',
      ),
    ]) {
      final language = ru ? 'Russian' : 'English';
      final line = ru
          ? 'Уже есть профиль? Войдите другим способом и добавьте Telegram в '
                'настройках.'
          : 'Already have a profile? Sign in another way, then add Telegram '
                'in Settings.';

      test(
        'sends the $language invite form back to ${provider.label}',
        () async {
          final page = html_parser.parse(
            await _refusalAfter(provider, ru: ru),
          );
          final form = page.querySelectorAll('form').single;
          expect(
            form.attributes['action'],
            '/api/auth/${provider.slug}/start',
          );
          expect(form.querySelector('button')?.text.trim(), button);
        },
      );

      test(
        '${provider == OidcProviderId.telegram ? 'tells how to add Telegram' : 'says nothing about adding Telegram'} '
        'after ${provider.label}, in $language',
        () async {
          final page = html_parser.parse(
            await _refusalAfter(provider, ru: ru),
          );
          final text = page.body!.text.replaceAll(RegExp(r'\s+'), ' ');
          if (provider == OidcProviderId.telegram) {
            expect(text, contains(line));
          } else {
            expect(text, isNot(contains(line)));
            expect(text, isNot(contains('Telegram')));
          }
        },
      );
    }
  });
}
