import 'package:tentura_server/domain/entity/oidc_provider_id.dart';

import 'auth_page_shell.dart';
import 'oauth_provider_sign_in.dart';

/// Signed-out landing URL on the public host.
String publicLandingUrl(String publicOrigin) {
  return publicOrigin.endsWith('/') ? publicOrigin : '$publicOrigin/';
}

/// Invite page URL when the OAuth/email flow preserved an invite [returnTo].
String? invitePageUrlFromReturnTo({
  required String returnTo,
  required String publicOrigin,
}) {
  if (returnTo.isEmpty) return null;
  final uri = returnTo.startsWith('/')
      ? Uri.parse(publicOrigin).replace(
          path: returnTo.split('?').first,
        )
      : Uri.tryParse(returnTo.split('?').first);
  if (uri == null) return null;
  final segments = uri.pathSegments;
  if (segments.length >= 2 &&
      segments[0] == 'invite' &&
      segments[1].isNotEmpty) {
    return Uri.parse(
      publicOrigin,
    ).replace(path: '/invite/${segments[1]}').toString();
  }
  return null;
}

String _escapeHtmlAttr(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;');

/// Shown when a sign-in method succeeds at the provider but Tentura has no
/// matching account and the server is invite-only (no invite in this flow).
///
/// [signIn] is the OIDC provider the person used (null for email). Its
/// `oauthReturnTo` is set when the sign-in came from an authorization page,
/// and adds a form to retry there with an invite code.
String renderAuthInviteRequiredPage({
  required String landingUrl,
  bool ru = false,
  String? inviteUrl,
  ({OidcProviderId provider, String? oauthReturnTo})? signIn,
}) {
  final safeLanding = _escapeHtmlAttr(landingUrl);
  final safeInvite = inviteUrl == null ? '' : _escapeHtmlAttr(inviteUrl);
  final inviteCta = inviteUrl == null
      ? ''
      : '''
      <a class="btn btn-secondary" href="$safeInvite">${ru ? 'Вернуться к приглашению' : 'Return to your invite'}</a>''';
  final inviteForm = switch (signIn) {
    (:final provider, :final oauthReturnTo?) => renderOAuthInviteForm(
      provider,
      oauthReturnTo,
      ru: ru,
    ),
    _ => '',
  };
  final addTelegramHint = signIn?.provider != OidcProviderId.telegram
      ? ''
      : ru
      ? '<p>Уже есть профиль? Войдите другим способом и добавьте Telegram в настройках.</p>'
      : '<p>Already have a profile? Sign in another way, then add Telegram in Settings.</p>';

  final explanation = ru
      ? 'Tentura — закрытая сеть. Этот способ входа пока не привязан к профилю, '
            'поэтому войти не удалось.'
      : 'Tentura is a private network. This sign-in is not linked to a profile '
            'yet, so we could not log you in.';
  final recovery = ru
      ? 'Впервые здесь? Попросите у кого-нибудь из участников Tentura личную ссылку-приглашение. '
            'Уже есть аккаунт? Попробуйте другой способ входа на главной странице.'
      : 'New here? Ask someone who uses Tentura for a personal invite link. '
            'Already have an account? Try another sign-in method on the landing page.';
  final hint = ru
      ? 'На главной странице можно ввести ссылку или код приглашения, '
            'войти по электронной почте или выбрать другой способ входа.'
      : 'On the landing page you can paste an invite link or code, use email, or '
            'try a different sign-in option.';

  return renderAuthPageShell(
    ru: ru,
    title: ru ? 'Нет аккаунта — Tentura' : 'No account yet — Tentura',
    eyebrow: ru ? 'Только по приглашению' : 'Invite only',
    heading: ru
        ? 'Аккаунт для этого способа входа не найден'
        : 'No account found for this sign-in',
    body:
        '''
      <p>$explanation</p>
      <p>$recovery</p>
      $addTelegramHint
      $inviteForm
      <a class="btn btn-primary" href="$safeLanding">${ru ? 'Вернуться ко входу' : 'Back to sign in'}</a>
      $inviteCta
      <p class="hint">$hint</p>''',
  );
}
