// The workspace already resolves package:html through Flutter. Use its HTML5
// parser here to inspect the rendered page and submit actual form values.
// ignore_for_file: depend_on_referenced_packages

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'oauth_authorize_pg_fixture.dart';

Future<Document> expectOAuthHtml(Response response) async {
  final body = await response.readAsString();
  expect(response.statusCode, 200, reason: body);
  expect(response.mimeType, 'text/html', reason: body);
  return html.parse(body);
}

String pageText(String? value) =>
    (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

void expectOAuthHeaders(Response response, {required String page}) {
  final directives = response.headers['content-security-policy']
      ?.split(';')
      .map(pageText);
  expect(
    directives,
    containsAll(["default-src 'self'", "frame-ancestors 'none'"]),
    reason: page,
  );
  expect(response.headers['x-frame-options'], 'DENY', reason: page);
  expect(response.headers['cache-control'], 'no-store', reason: page);
  expect(response.headers['referrer-policy'], 'no-referrer', reason: page);
}

void expectLoginPage(Document document, String tx, {bool russian = false}) {
  expect(document.outerHtml, contains(tx), reason: 'login continuation');
  expect(document.querySelector('input[name="csrf"]'), isNull);
  expect(
    pageText(document.body?.text),
    matches(
      russian
          ? RegExp('войти|вход', caseSensitive: false)
          : RegExp('sign[ -]?in|log[ -]?in', caseSensitive: false),
    ),
  );
}

void expectConsentDecision(Document document, Uri pageUri, String tx) {
  for (final decision in ['approve', 'deny']) {
    final control = document.querySelector(
      'button[name="decision"][value="$decision"], '
      'input[type="submit"][name="decision"][value="$decision"]',
    );
    expect(control, isNotNull, reason: 'consent offers $decision');
    final form = RenderedOAuthForm.fromSubmit(document, control!, pageUri);
    expect(form.action.path, '/oauth/authorize/decision');
    expect(form.fields['tx'], [tx]);
    expect(form.fields['csrf'], [isNotEmpty]);
    expect(form.fields['decision'], [decision]);
  }
}

const _nameInput =
    'input[name="displayName"], input[name="display_name"], '
    'input[autocomplete="name"]';
const _discoverability =
    '[name="discoverability"], [name="emailDiscoverability"], '
    '[name="email_discoverability"]';
const _decisions =
    '[name="decision"][value="approve"], '
    '[name="decision"][value="deny"]';

({RenderedOAuthForm form, String nameField, List<Element> choices})
expectProfileSetupForm(
  Document page,
  Uri uri,
) {
  expect(
    page.querySelector(_decisions),
    isNull,
    reason: 'profile setup precedes consent',
  );
  final name = page.querySelector(_nameInput);
  expect(name, isNotNull, reason: 'a display-name field on profile setup');
  final nameField = name!.attributes['name'];
  expect(nameField, isNotEmpty);
  final profileForm = page
      .querySelectorAll('form')
      .singleWhere(
        (form) => form.querySelector(_nameInput) == name,
      );
  final choices = profileForm
      .querySelectorAll(_discoverability)
      .where((control) => !control.attributes.containsKey('disabled'))
      .where(
        (control) =>
            control.localName == 'select' ||
            ['checkbox', 'radio'].contains(control.attributes['type']),
      )
      .toList();
  expect(choices, isNotEmpty, reason: 'an email discoverability choice');
  final submit = profileForm.querySelector(
    'button:not([type]), button[type="submit"], input[type="submit"]',
  );
  expect(submit, isNotNull, reason: 'profile setup can be submitted');
  return (
    form: RenderedOAuthForm.fromSubmit(page, submit!, uri),
    nameField: nameField!,
    choices: choices,
  );
}

List<Element> consentScopes(Document document) {
  final checkboxes = document.querySelectorAll('input[type="checkbox"]');
  final field = checkboxes
      .firstWhere(
        (box) => box.attributes['value'] == 'tentura.read',
        orElse: () => throw TestFailure('No tentura.read checkbox on consent'),
      )
      .attributes['name'];
  expect(
    field,
    isA<String>().having((name) => name, 'scope field', isNotEmpty),
  );
  return checkboxes.where((box) => box.attributes['name'] == field).toList();
}

class RenderedOAuthForm {
  RenderedOAuthForm._(this.action, this.fields);

  factory RenderedOAuthForm.fromSubmit(
    Document page,
    Element submit,
    Uri pageUri,
  ) {
    final type = submit.attributes['type']?.toLowerCase();
    expect(type ?? 'submit', 'submit', reason: 'the rendered submit control');
    final formId = submit.attributes['form'];
    final form = page
        .querySelectorAll('form')
        .singleWhere(
          (form) => formId == null
              ? form.querySelectorAll('button, input').contains(submit)
              : form.id == formId,
        );
    final method = submit.attributes['formmethod'] ?? form.attributes['method'];
    expect(method?.toLowerCase(), 'post', reason: 'the rendered form method');
    final action = pageUri.resolve(
      submit.attributes['formaction'] ?? form.attributes['action'] ?? '',
    );
    expect(action.origin, pageUri.origin, reason: 'the rendered form action');
    return RenderedOAuthForm._(action, formFields(form, submit: submit));
  }

  final Uri action;
  final Map<String, List<String>> fields;

  Future<Response> send(
    OAuthAuthorizeFixture fixture,
    BrowserSession session, {
    String? origin,
    Map<String, List<String>>? submittedFields,
  }) async => fixture.api(
    Request(
      'POST',
      action,
      headers: {
        'content-type': 'application/x-www-form-urlencoded',
        'cookie': session.cookie,
        'origin': origin ?? fixture.origin,
      },
      body: Uri(queryParameters: submittedFields ?? fields).query,
    ),
  );
}

Map<String, List<String>> formFields(Element root, {Element? submit}) {
  final fields = <String, List<String>>{};
  final controls = root.querySelectorAll('input, select, button');
  if (submit != null && !controls.contains(submit)) controls.add(submit);
  for (final control in controls) {
    final name = control.attributes['name'];
    if (name == null ||
        name.isEmpty ||
        control.attributes.containsKey('disabled')) {
      continue;
    }
    final values = switch (control.localName) {
      'select' => _selectedOptions(control),
      'button' =>
        control == submit ? [control.attributes['value'] ?? ''] : <String>[],
      _ => _inputValues(control, submit),
    };
    if (values.isNotEmpty) (fields[name] ??= []).addAll(values);
  }
  return fields;
}

List<String> _inputValues(Element control, Element? submit) {
  final value = control.attributes['value'];
  return switch (control.attributes['type']?.toLowerCase()) {
    'checkbox' ||
    'radio' => control.attributes.containsKey('checked') ? [value ?? 'on'] : [],
    'submit' => control == submit ? [value ?? ''] : [],
    'button' || 'reset' => [],
    _ => [value ?? ''],
  };
}

List<String> _selectedOptions(Element select) {
  final options = select.querySelectorAll('option:not([disabled])');
  var selected = options.where(
    (option) => option.attributes.containsKey('selected'),
  );
  if (!select.attributes.containsKey('multiple')) {
    selected = selected.isEmpty ? options.take(1) : [selected.last];
  }
  return selected
      .map((option) => option.attributes['value'] ?? option.text)
      .toList();
}

RenderedOAuthForm switchAccountForm(Document document, Uri pageUri) {
  final submit = document
      .querySelectorAll('button, input[type="submit"]')
      .where(
        (control) => RegExp('switch account', caseSensitive: false).hasMatch(
          pageText(
            control.localName == 'button'
                ? control.text
                : control.attributes['value'],
          ),
        ),
      );
  expect(submit, hasLength(1), reason: 'the Switch account submit control');
  final form = RenderedOAuthForm.fromSubmit(document, submit.single, pageUri);
  expect(form.fields['tx'], hasLength(1));
  expect(form.fields['csrf'], [isNotEmpty]);
  return form;
}

Future<List<Object?>> authorizeBinding(
  OAuthAuthorizeFixture fixture,
  String tx,
) async {
  final result = await fixture.query(
    'SELECT session_id, user_id, csrf_hash FROM public.oauth_authorize_tx '
    'WHERE id = @tx',
    {'tx': tx},
  );
  return result.single;
}
