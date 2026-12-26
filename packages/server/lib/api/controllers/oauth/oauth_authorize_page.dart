import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/oidc_provider_id.dart';
import 'package:tentura_server/domain/use_case/oauth_authorize_case.dart';

import '../../http/oauth_provider_sign_in.dart';
import '../../http/oauth_return_uri.dart';

const oauthDecisionPath = '/oauth/authorize/decision';
const oauthEmailStartPath = '/oauth/authorize/email/start';
const oauthEmailCodePath = '/oauth/authorize/email/code';
const oauthProfilePath = '/oauth/authorize/profile';

enum OAuthEmailFeedback { invalidEmail, codeRefused }

enum OAuthProfileFeedback { invalidDisplayName, missingDiscoverability }

final oauthAuthorizeStyleHash = base64Encode(
  sha256.convert(utf8.encode(_stylesheet)).bytes,
);

String renderOAuthAuthorizePage(
  OAuthAuthorizePage page, {
  required bool ru,
  required bool needInvite,
  required List<OidcProviderId> providers,
  String? attemptId,
  OAuthEmailFeedback? feedback,
  OAuthProfileFeedback? profileFeedback,
}) {
  final tx = _hidden('tx', page.tx);
  final (title, content) = switch (page.step) {
    OAuthSignIn() => (
      ru ? 'Вход в Tentura' : 'Sign in to Tentura',
      _renderLogin(
        tx,
        ru: ru,
        needInvite: needInvite,
        providers: providers,
        returnTo: oauthAuthorizeReturnTo(page.tx),
        attemptId: attemptId,
        feedback: feedback,
      ),
    ),
    final OAuthProfileSetup setup => (
      ru ? 'Настройте профиль' : 'Set up your profile',
      _renderProfileSetup(setup, tx, ru: ru, feedback: profileFeedback),
    ),
    final OAuthConsentDetails consent => (
      ru ? 'Доступ помощника' : 'Assistant access',
      _renderConsent(consent, tx, ru: ru),
    ),
  };
  return '''
<!doctype html>
<html lang="${ru ? 'ru' : 'en'}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$title</title>
  <style>$_stylesheet</style>
</head>
<body>
  <main>
    <h1>$title</h1>
    $content
  </main>
</body>
</html>
''';
}

String _renderLogin(
  String tx, {
  required bool ru,
  required bool needInvite,
  required List<OidcProviderId> providers,
  required String returnTo,
  required String? attemptId,
  required OAuthEmailFeedback? feedback,
}) {
  final message = switch (feedback) {
    OAuthEmailFeedback.invalidEmail =>
      ru
          ? 'Проверьте адрес электронной почты.'
          : 'Enter a valid email address.',
    OAuthEmailFeedback.codeRefused =>
      ru
          ? 'Код не принят. Проверьте код или запросите новый.'
          : 'Code not accepted. Check the code or request a new one.',
    null => null,
  };
  final codeForm = attemptId == null
      ? ''
      : '''
<p>${ru ? 'Если вход по этому адресу доступен, мы отправили код.' : 'If you can sign in with that address, check your email for a code.'}</p>
<form method="post" action="$oauthEmailCodePath">
  $tx
  ${_hidden('attemptId', attemptId)}
  <label class="policy">${ru ? 'Код из письма' : 'Email code'}
    <input name="code" autocomplete="one-time-code" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" required>
  </label>
  <button class="primary" type="submit">${ru ? 'Войти' : 'Sign in'}</button>
</form>''';
  final invite = needInvite
      ? '''
  <label class="policy">${ru ? 'Код приглашения для новых участников' : 'Invite code for new members'}
    <input name="inviteCode">
  </label>'''
      : '';
  final providerSignIns = providers
      .map(
        (provider) =>
            '''
<p><a href="${_escape.convert(oauthStartUrl(provider, returnTo))}">${ru ? 'Войти через ${provider.label}' : 'Sign in with ${provider.label}'}</a></p>
${needInvite ? renderOAuthInviteForm(provider, returnTo, ru: ru) : ''}''',
      )
      .join('\n');
  return '''
${message == null ? '' : '<p role="alert">$message</p>'}
$codeForm
<form method="post" action="$oauthEmailStartPath">
  $tx
  <label class="policy">${ru ? 'Электронная почта' : 'Email address'}
    <input type="email" name="email" autocomplete="email" required>
  </label>
  $invite
  <button type="submit">${ru ? 'Отправить код' : 'Send email code'}</button>
</form>
$providerSignIns''';
}

String _renderProfileSetup(
  OAuthProfileSetup setup,
  String tx, {
  required bool ru,
  required OAuthProfileFeedback? feedback,
}) {
  final error = switch (feedback) {
    OAuthProfileFeedback.invalidDisplayName =>
      ru
          ? 'Укажите имя длиной от $kTitleMinLength до $kTitleMaxLength символов вместо имени по умолчанию.'
          : 'Choose a display name between $kTitleMinLength and $kTitleMaxLength characters other than the default name.',
    OAuthProfileFeedback.missingDiscoverability =>
      ru
          ? 'Выберите, могут ли вас найти по электронной почте.'
          : 'Choose whether people can find you by email.',
    null => null,
  };
  return '''
${error == null ? '' : '<p role="alert">$error</p>'}
<form method="post" action="$oauthProfilePath">
  $tx
  ${_hidden('csrf', setup.csrf)}
  <label class="policy">${ru ? 'Имя' : 'Display name'}
    <input name="displayName" autocomplete="name" maxlength="$kTitleMaxLength" value="${_escape.convert(setup.displayName)}" required>
  </label>
  <fieldset>
    <legend>${ru ? 'Те, у кого есть мой адрес электронной почты, могут узнать, что я в Tentura' : "People who have my email can see I'm on Tentura"}</legend>
    <label><input type="radio" name="discoverability" value="true" required> ${ru ? 'Да' : 'Yes'}</label>
    <label><input type="radio" name="discoverability" value="false"> ${ru ? 'Нет' : 'No'}</label>
  </fieldset>
  <button class="primary" type="submit">${ru ? 'Продолжить' : 'Continue'}</button>
</form>''';
}

String _renderConsent(
  OAuthConsentDetails consent,
  String tx, {
  required bool ru,
}) {
  final name = _escape.convert(consent.clientName);
  final verification = consent.verified
      ? (ru ? 'Проверенный клиент' : 'Verified client')
      : (ru ? 'Непроверенный клиент' : 'Unverified client');
  final proof = '$tx${_hidden('csrf', consent.csrf)}';
  // A restricted resource may request all its own scopes without full access.
  final fullAccess = _scopeDescriptions.keys.every(consent.scopes.contains);
  final (heading, authority) = switch ((fullAccess, ru)) {
    (true, false) => (
      'Full access requested',
      'The assistant can act on your behalf across Tentura if you approve all requested permissions.',
    ),
    (true, true) => (
      'Запрошен полный доступ',
      'Помощник сможет действовать от вашего имени в Tentura, если вы одобрите все запрошенные разрешения.',
    ),
    (false, false) => (
      'Limited access requested',
      'The assistant can act on your behalf only within the permissions you approve.',
    ),
    (false, true) => (
      'Запрошен ограниченный доступ',
      'Помощник сможет действовать от вашего имени только в пределах разрешений, которые вы одобрите.',
    ),
  };
  final checkboxes = consent.scopes
      .map((scope) {
        final checked = scope == _discussionReadScope ? '' : ' checked';
        final label = _escape.convert(_scopeDescription(scope, ru: ru));
        return '<label class="scope"><input type="checkbox" name="scope" '
            'value="${_escape.convert(scope)}"$checked> $label</label>';
      })
      .join('\n');
  final receipts = consent.scopes.contains('tentura.read')
      ? (ru
            ? '<p><code>tentura.read</code> включает подтверждение получения '
                  'уведомлений о внимании, а также отметки о просмотре, '
                  'очистку и восстановление ваших уведомлений и карточек. Эти '
                  'действия изменяют данные.</p>'
            : '<p><code>tentura.read</code> includes acknowledging attention '
                  'receipts, and marking your notifications and cards seen, '
                  'clearing them or restoring them. This writes data.</p>')
      : '';
  final confirm = AgentConfirmMode.values.map(
    (mode) => (
      mode.value,
      switch (mode) {
        AgentConfirmMode.negativeOnly =>
          ru ? 'Только негативные' : 'Negative actions only',
        AgentConfirmMode.allOutward =>
          ru ? 'Все внешние' : 'All outward actions',
        AgentConfirmMode.none => ru ? 'Без подтверждения' : 'No confirmation',
      },
    ),
  );
  final admission = AgentAdmissionMode.values.map(
    (mode) => (
      mode.value,
      switch (mode) {
        AgentAdmissionMode.any => ru ? 'Любые' : 'Anyone',
        AgentAdmissionMode.knownOnly =>
          ru ? 'Только знакомые' : 'Known people only',
        AgentAdmissionMode.off => ru ? 'Отключён' : 'Off',
      },
    ),
  );
  final terms = ru
      ? 'Всё, что он читает, передаётся вашему провайдеру ИИ. Текст от других '
            'людей может попытаться манипулировать помощником. Вы отвечаете '
            'за его действия. Вы можете ограничить или отозвать доступ в любое '
            'время в разделе «Входы и доступы» в настройках.'
      : 'What it reads goes to your AI provider. Text from others can try to manipulate it. '
            'You are responsible for what it does. You can narrow or revoke '
            'access at any time in Settings → Sign-ins and access.';
  final legal = ru
      ? 'Разрешая доступ, вы принимаете <a href="$kPathAiAssistantTerms">условия для ИИ-помощников</a>. '
            '<a href="$kPathPrivacyPolicy">Политика конфиденциальности</a>.'
      : 'By allowing this connection, you accept the <a href="$kPathAiAssistantTerms">AI assistant terms</a>. '
            '<a href="$kPathPrivacyPolicy">Privacy policy</a>.';
  final outwardBudget = kDefaultAgentDailyOutwardBudget.toString();
  return '''
<p><strong>$name</strong> · $verification</p>
<h2>$heading</h2>
<form method="post" action="$oauthDecisionPath">
  $proof
  <details open>
    <summary>${ru ? 'Разрешения' : 'Permissions'}</summary>
    $checkboxes
    $receipts
  </details>
  ${_select('confirm_mode', ru ? 'Подтверждение действий' : 'Confirm actions', confirm, AgentConfirmMode.negativeOnly.value)}
  ${_select('admission_mode', ru ? 'Приём участников' : 'Request admission', admission, AgentAdmissionMode.any.value)}
  ${_select('daily_outward_budget', ru ? 'Лимит внешних действий в день' : 'Daily outward action budget', [(outwardBudget, outwardBudget), ('unlimited', ru ? 'Без ограничения' : 'Unlimited')], outwardBudget)}
  <p>$authority $terms</p>
  <p>$legal</p>
  <button class="primary" name="decision" value="approve">${ru ? 'Разрешить' : 'Allow'}</button>
  <button name="decision" value="deny">${ru ? 'Отказать' : 'Deny'}</button>
</form>
<form method="post" action="$oauthDecisionPath">
  $proof
  <button name="decision" value="switch_account">${ru ? 'Это не вы? Сменить аккаунт' : 'Not you? Switch account'}</button>
</form>
''';
}

const _discussionReadScope = 'discussions.read';

String _scopeDescription(String scope, {required bool ru}) {
  final descriptions = _scopeDescriptions[scope];
  if (descriptions == null) return scope;
  final (russian, english) = descriptions;
  return ru ? russian : english;
}

const _scopeDescriptions = <String, (String, String)>{
  'tentura.read': (
    'Читать ваш профиль, данные о вашем поле и людях на нём, запросы и '
        'активность, включая тексты предложений помощи, личные заметки и оценки кандидатов. '
        'Проверять, принадлежат ли указанные адреса электронной почты '
        'аккаунтам Tentura, которые можно найти по почте.',
    'Read your profile, your Field and the people on it, Requests and '
        'activity, including help-offer text, private notes and candidate assessments. '
        'Check whether given email addresses belong to Tentura accounts '
        'that can be found by email.',
  ),
  'profile.write': (
    'Менять ваше имя, описание профиля, имя пользователя и настройки поиска по почте.',
    'Change your display name, bio, username and whether people can find you by email.',
  ),
  _discussionReadScope: (
    'Читать сообщения других участников в доступных вам обсуждениях и разделе «Вопросы».',
    'Read other members’ messages in discussions and Questions you can access.',
  ),
  'discussions.write': (
    'Писать, менять и удалять ваши сообщения, задавать вопросы, реагировать, '
        'голосовать, участвовать в координации и отмечать обсуждения прочитанными.',
    'Post, edit and delete your messages, ask questions, react, vote in polls, '
        'take part in coordination and mark discussions as read.',
  ),
  'people.write': (
    'Добавлять, менять и удалять записи о людях, которых ещё нет в Tentura, '
        'и менять ваши контакты, заметки, фото, связи и теги.',
    'Add, update or remove records for people not yet on Tentura and '
        'manage your contacts, private notes, photos, ties and tags.',
  ),
  'field.write': (
    'Менять расположение людей, закрепления и магниты тегов на вашем поле '
        'и восстанавливать сохранённое расположение.',
    'Change pins, tag magnets and the layout of your Field, or restore a saved layout.',
  ),
  'requests.write': (
    'Создавать, менять, публиковать, отменять, закрывать и переоткрывать ваши запросы, '
        'делиться запросами, предлагать или отзывать помощь и отвечать «Не могу помочь».',
    'Create, edit, publish, cancel, close or reopen your Requests, share Requests, '
        'offer or withdraw help, and say you can’t help.',
  ),
  'admission.write': (
    'Предварительно одобрять участников, принимать или отклонять предложения '
        'помощи, оставлять людей в резерве и удалять участников из ваших запросов.',
    'Pre-approve helpers, accept or decline offers, place helpers on standby '
        'and remove participants from your Requests.',
  ),
  'trust.write': (
    'Устанавливать и разрывать связи доверия, блокировать и разблокировать людей.',
    'Connect with or disconnect from people, or block and unblock them.',
  ),
};

const _escape = HtmlEscape();

String _hidden(String name, String value) =>
    '<input type="hidden" name="${_escape.convert(name)}" '
    'value="${_escape.convert(value)}">';

String _select(
  String name,
  String label,
  Iterable<(String, String)> choices,
  String selected,
) {
  final options = choices
      .map(
        (choice) =>
            '<option value="${_escape.convert(choice.$1)}"'
            '${choice.$1 == selected ? ' selected' : ''}>'
            '${_escape.convert(choice.$2)}</option>',
      )
      .join();
  return '<label class="policy">${_escape.convert(label)}'
      '<select name="${_escape.convert(name)}">$options</select></label>';
}

const _stylesheet = '''
* { box-sizing: border-box }
body { margin: 0; padding: 1.5rem; background: #f8fafc; color: #0f172a; font: 1rem/1.5 system-ui, sans-serif }
main { margin: 0 auto; max-width: 34rem; padding: 1.5rem; background: #fff; border-radius: 14px; box-shadow: 0 10px 40px #0f172a14; overflow-wrap: anywhere }
h1 { margin-top: 0 }
.scope, .policy { display: block; margin-top: .5rem }
summary { cursor: pointer }
select, .policy input { display: block; max-width: 100%; margin-top: .25rem }
button { margin: .25rem 0; cursor: pointer }
button, select, .policy input { font: inherit; border: 1px solid #cbd5e1; border-radius: .5rem; padding: .375rem .625rem }
.primary { background: #0369a1; color: white; border-color: #0369a1 }
''';
