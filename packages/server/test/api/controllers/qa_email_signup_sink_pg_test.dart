@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../agent/dev/dev_evidence_test_support.dart';
import '../../agent/dev/dev_mcp_pg_fixture.dart';
import '../../agent/dev/dev_mcp_router_process.dart' show devMcpResendCallsPath;
import '../../agent/dev/dev_puppet_pg_fixture.dart';
import '../../agent/dev/dev_user_tools_test_support.dart' show devToolOutput;
import '../../agent/mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;

Future<void> main() => DevPuppetPgFixture.register('qa_signup_sink', (fixture) {
  test(
    'QA captures public signup and the selected puppet’s latest sign-in only on dev',
    () async {
      final router = await DevMcpRouterFixture.start(
        registry: 'observe-resend',
        qaAuthToken: evidenceQaToken,
        contactMatchHmacKeys: evidenceContactKeys,
      );
      final email = '${generateId('new-user-')}@qa.tentura.local';
      evidenceSinkFile(email);

      Future<List<String>> accountIds() async => [
        for (final row in await fixture().query(
          '''
SELECT u.id FROM public.account_credential c JOIN public."user" u ON u.id = c.account_id
WHERE c.identifier = @email AND c.type = 'email_otp'
''',
          {'email': email},
        ))
          row.single! as String,
      ];

      expect(await accountIds(), isEmpty);
      await startEvidenceEmailAuth(router, email);
      final latest = await getEvidenceQaEmail(router, email);
      expect(latest.statusCode, 200, reason: latest.body);
      final signup = requireJsonMap(jsonDecode(latest.body));
      expect(signup, containsPair('found', true));
      expect(signup, containsPair('email', email));
      expect(signup, containsPair('kind', 'magicLink'));
      final verifyUrl = Uri.parse(signup['verifyUrl']! as String);
      expect(verifyUrl.path, '/auth/email/verify');
      final localVerify = router.url
          .resolve(verifyUrl.path)
          .replace(query: verifyUrl.query);
      final confirmation = await router.client
          .get(localVerify)
          .timeout(const Duration(seconds: 20));
      expect(confirmation.statusCode, 200, reason: confirmation.body);
      expect(
        await accountIds(),
        isEmpty,
        reason: 'Opening the link only shows the confirmation form',
      );
      final confirm =
          http.Request('POST', localVerify.removeFragment().replace(query: ''))
            ..followRedirects = false
            ..bodyFields = {'t': verifyUrl.queryParameters['t']!};
      final signedUp = await http.Response.fromStream(
        await router.client.send(confirm),
      ).timeout(const Duration(seconds: 20));
      expect(signedUp.statusCode, 302, reason: signedUp.body);
      expect(signedUp.headers['set-cookie'], isNotEmpty);
      expect(await accountIds(), hasLength(1));

      final actor = await createEvidenceActor(router, 'sign-in');
      Future<Map<String, Object?>> deliverSignInLink() async {
        await startEvidenceEmailAuth(router, actor.email);
        final record = requireJsonMap(
          jsonDecode(actor.sink.readAsStringSync()),
        );
        expect(record, containsPair('to', actor.email));
        expect(record, containsPair('kind', 'magicLink'));
        expect(record['verifyUrl'], isA<String>());
        return record;
      }

      // The sink overwrites by recipient. Observe both real deliveries to
      // distinguish the newer message from an earlier one for the same actor.
      final earlier = await deliverSignInLink();
      final newer = await deliverSignInLink();
      final earlierSentAt = DateTime.parse(earlier['sentAt']! as String);
      final newerSentAt = DateTime.parse(newer['sentAt']! as String);
      expect(newerSentAt.isAfter(earlierSentAt), isTrue);
      expect(newer['verifyUrl'], isNot(earlier['verifyUrl']));
      final resend = await router.client.get(
        router.url.resolve(devMcpResendCallsPath),
      );
      expect(resend.statusCode, 200, reason: resend.body);
      expect(
        jsonDecode(resend.body),
        isEmpty,
        reason: 'No QA signup or sign-in link should reach Resend',
      );

      final production = await DevMcpRouterFixture.start(
        environment: 'prod',
        qaAuthToken: evidenceQaToken,
      );
      expect((await production.initialize()).statusCode, 404);
      expect((await getEvidenceQaEmail(production, email)).statusCode, 404);

      final bytes = actor.sink.readAsBytesSync();
      final output = devToolOutput(
        await router.call(devEmailLatestTool, {'act_as': actor.user}),
      );
      expect(output, containsPair('found', true));
      expect(output, containsPair('email', actor.email));
      expect(output, containsPair('kind', 'magicLink'));
      expect(output, containsPair('sentAt', newer['sentAt']));
      expect(output['sentAt'], isNot(earlier['sentAt']));
      if (output.containsKey('verifyUrl')) {
        expect(output['verifyUrl'], newer['verifyUrl']);
      }
      expect(actor.sink.readAsBytesSync(), bytes);
    },
  );
});
