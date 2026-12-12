import 'dart:convert';

const oauthGoogleStartPath = '/api/auth/google/start';

String oauthGoogleStartUrl(String returnTo) => Uri(
  path: oauthGoogleStartPath,
  queryParameters: {'returnTo': returnTo},
).toString();

String renderOAuthGoogleInviteForm(String returnTo, {required bool ru}) {
  final destination = const HtmlEscape().convert(returnTo);
  return '''
<form method="get" action="$oauthGoogleStartPath">
  <input type="hidden" name="returnTo" value="$destination">
  <label class="policy">${ru ? 'Код приглашения' : 'Invite code'}
    <input name="invite" required>
  </label>
  <button type="submit">${ru ? 'Зарегистрироваться через Google' : 'Sign up with Google'}</button>
</form>''';
}
