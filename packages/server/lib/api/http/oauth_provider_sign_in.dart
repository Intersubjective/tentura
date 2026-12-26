import 'dart:convert';

import 'package:tentura_server/domain/entity/oidc_provider_id.dart';

String _startPath(OidcProviderId provider) =>
    '/api/auth/${provider.slug}/start';

String oauthStartUrl(OidcProviderId provider, String returnTo) => Uri(
  path: _startPath(provider),
  queryParameters: {'returnTo': returnTo},
).toString();

String renderOAuthInviteForm(
  OidcProviderId provider,
  String returnTo, {
  required bool ru,
}) {
  final destination = const HtmlEscape().convert(returnTo);
  final label = provider.label;
  return '''
<form method="get" action="${_startPath(provider)}">
  <input type="hidden" name="returnTo" value="$destination">
  <label class="policy">${ru ? 'Код приглашения' : 'Invite code'}
    <input name="invite" required>
  </label>
  <button type="submit">${ru ? 'Зарегистрироваться через $label' : 'Sign up with $label'}</button>
</form>''';
}
