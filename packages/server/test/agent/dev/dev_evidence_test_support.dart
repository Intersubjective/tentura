import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/data/service/email/email_sink_writer.dart';
import 'package:tentura_server/domain/port/dev_puppet_repository_port.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const devEmailLatestTool = 'dev_email_latest';
const devNotificationsRenderedTool = 'dev_notifications_rendered';
const evidenceQaToken = 'qa-evidence-fixture-token';
const evidenceContactKeys = '1:qa-evidence-contact-match';
const qaMagicToken = 'fixture-login-token-never-in-notifications';
const qaMagicCode = '319248';
const qaVerifyUrl =
    'https://qa.tentura.local/auth/email/verify?t=$qaMagicToken';

Future<({String user, String email, File sink})> createEvidenceActor(
  DevMcpRouterFixture router,
  String key,
) async {
  final run = generateId('evidence').toLowerCase();
  final user = await createDevUser(router, run, key);
  final email = devPuppetEmail(run, key);
  return (user: user, email: email, sink: evidenceSinkFile(email));
}

File evidenceSinkFile(String email) {
  final name = EmailSinkWriter.sanitizeEmailForFileName(email);
  final file = File('${Env.kDefaultQaCaptureDir}/$name.json');
  expect(file.existsSync(), isFalse, reason: 'Unique fixture address: $email');
  addTearDown(() => file.existsSync() ? file.deleteSync() : null);
  return file;
}

void writeEvidenceMagicLink(String email, {String verifyUrl = qaVerifyUrl}) {
  EmailSinkWriter(
    Env.kDefaultQaCaptureDir,
    loggerName: 'DevEvidenceFixture',
  ).write(email, {
    'to': email,
    'kind': 'magicLink',
    'verifyUrl': verifyUrl,
    'code': qaMagicCode,
  });
}

Future<void> startEvidenceEmailAuth(
  DevMcpRouterFixture router,
  String email,
) async {
  final response = await router.client
      .post(
        router.url.resolve('/api/v2/auth/email/start'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'email': email}),
      )
      .timeout(const Duration(seconds: 20));
  expect(response.statusCode, 200, reason: response.body);
  expect(requireJsonMap(jsonDecode(response.body))['ok'], isTrue);
}

Future<http.Response> getEvidenceQaEmail(
  DevMcpRouterFixture router,
  String email,
) => router.client
    .get(
      router.url
          .resolve('/_qa/latest-email')
          .replace(queryParameters: {'email': email}),
      headers: {'authorization': 'Bearer $evidenceQaToken'},
    )
    .timeout(const Duration(seconds: 20));

void expectEvidenceRejectsExtraArguments(http.Response response) {
  expectMcpError(response, -32602);
  final envelope = requireJsonMap(jsonDecode(response.body));
  expect(envelope['error'], containsPair('message', isNot('Unknown tool')));
}

Future<String> advanceEvidenceDeadline(
  DevPuppetPgFixture db,
  DevMcpRouterFixture router,
  String user,
) async {
  final request = generateId('B');
  await db.query(
    '''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, published_at, end_at)
VALUES (@request, @user, 'Garden cleanup', '', 0, 0, now(), now() + interval '7 days')
''',
    {'request': request, 'user': user},
  );
  final output = devToolOutput(
    await router.call('dev_request_deadline_advance', {
      'act_as': user,
      'request_id': request,
      'phase': 'after_due',
    }),
  );
  expect(output['request_id'], request);
  return request;
}

Future<List<List<Object?>>> evidenceOutbox(
  DevPuppetPgFixture db,
  String user,
) async => [
  for (final row in await db.query(
    '''
SELECT id, kind, presentation_key, created_at, presentation_payload::text, actor_user_id,
       read_at, seen_at, emailed_at
FROM public.notification_outbox WHERE account_id = @user ORDER BY created_at DESC, id DESC
''',
    {'user': user},
  ))
    row.toList(),
];
