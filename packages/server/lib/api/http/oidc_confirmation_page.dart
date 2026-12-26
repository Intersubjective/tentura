import 'auth_page_shell.dart';

/// What the person answered on the page, sent as [field].
enum OidcConfirmationChoice {
  create,
  existing;

  static const field = 'choice';
}

const kOidcConfirmationTokenField = 'token';

/// Asks before a new profile is made for a [providerLabel] identity no profile
/// uses yet. [formToken] is URL-safe and posted back to [action].
String renderOidcConfirmationPage({
  required String providerLabel,
  required String action,
  required String formToken,
  required bool ru,
}) {
  final heading = ru
      ? 'К этому $providerLabel пока не привязан профиль Tentura'
      : 'No Tentura profile uses this $providerLabel yet';
  final hint = ru
      ? 'Уже есть профиль? Войдите другим способом и добавьте $providerLabel '
            'в настройках: „Входы и доступы“.'
      : 'Already have a profile? Sign in another way, then add $providerLabel '
            'in Settings → Sign-ins and access.';
  return renderAuthPageShell(
    ru: ru,
    title: '$heading — Tentura',
    heading: heading,
    body:
        '''
      <form method="post" action="$action">
        <input type="hidden" name="$kOidcConfirmationTokenField" value="$formToken">
        <button class="btn btn-primary" type="submit" name="${OidcConfirmationChoice.field}" value="${OidcConfirmationChoice.create.name}">${ru ? 'Создать новый профиль' : 'Create a new profile'}</button>
        <button class="btn btn-secondary" type="submit" name="${OidcConfirmationChoice.field}" value="${OidcConfirmationChoice.existing.name}">${ru ? 'У меня уже есть профиль' : 'I already have a profile'}</button>
      </form>
      <p class="hint">$hint</p>''',
  );
}
