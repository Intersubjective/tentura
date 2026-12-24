@Tags(['pg'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'dev_evidence_test_support.dart';
import 'dev_mcp_pg_fixture.dart';
import 'dev_mcp_router_process.dart'
    show devMcpDeliverEmailPath, devMcpResendCallsPath;
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

Future<void> main() => DevPuppetPgFixture.register('email_evidence', (fixture) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start(
      registry: 'observe-resend',
      qaAuthToken: evidenceQaToken,
      contactMatchHmacKeys: evidenceContactKeys,
    );
  });

  test('a missing message returns only a negative found flag', () async {
    final actor = await createEvidenceActor(router, 'empty-mailbox');
    expect(
      devToolOutput(
        await router.call(devEmailLatestTool, {'act_as': actor.user}),
      ),
      {'found': false},
    );
    expect(actor.sink.existsSync(), isFalse);
  });

  for (final (kind, subject, body) in [
    (
      'notification',
      'Your request has gone quiet',
      'Close it, extend it or post an update.',
    ),
    ('digest', 'Tentura: «Garden cleanup»', 'The deadline passed on'),
  ]) {
    test(
      'each puppet reads only its own rendered $kind mail without altering delivery state',
      () async {
        final a = await createEvidenceActor(router, 'mail-recipient');
        final b = await createEvidenceActor(router, 'other-recipient');
        final db = fixture();
        await db.query(
          '''
INSERT INTO public.account_verified_contact (id, account_id, kind, value, last_source)
VALUES (@id, @user, 'email', @email, 'email_otp')
''',
          {'id': generateId('VC'), 'user': a.user, 'email': a.email},
        );
        if (kind == 'digest') {
          await db.query(
            '''
INSERT INTO public.notification_preference (account_id, email_digest, locale, tz_offset_minutes)
VALUES (@user, 'daily', 'en', 0)
ON CONFLICT (account_id) DO UPDATE SET email_digest = EXCLUDED.email_digest,
  locale = EXCLUDED.locale, tz_offset_minutes = EXCLUDED.tz_offset_minutes
''',
            {'user': a.user},
          );
        }
        await advanceEvidenceDeadline(db, router, a.user);
        await advanceEvidenceDeadline(db, router, b.user);
        final pending =
            (await db.query(
                  '''
SELECT dedup_key FROM public.notification_outbox WHERE account_id = @user AND emailed_at IS NULL
''',
                  {'user': a.user},
                )).single.single!
                as String;
        const otherUrl =
            'https://qa.tentura.local/auth/email/verify?t=other-puppet-fixture';
        writeEvidenceMagicLink(b.email, verifyUrl: otherUrl);
        final bBytes = b.sink.readAsBytesSync();
        final delivered = await router.client
            .post(
              router.url
                  .resolve(devMcpDeliverEmailPath)
                  .replace(
                    queryParameters: {
                      'kind': kind,
                      'user': a.user,
                      'collapse_key': pending,
                    },
                  ),
            )
            .timeout(const Duration(seconds: 20));
        expect(delivered.statusCode, 204, reason: delivered.body);
        final aOutbox = await evidenceOutbox(db, a.user);
        final bOutbox = await evidenceOutbox(db, b.user);
        expect(
          aOutbox.single.last,
          isNotNull,
          reason: 'The live server sent the $kind email',
        );
        expect(bOutbox.single.last, isNull);
        final resend = await router.client
            .get(router.url.resolve(devMcpResendCallsPath))
            .timeout(const Duration(seconds: 20));
        expect(resend.statusCode, 200, reason: resend.body);
        expect(
          (jsonDecode(resend.body) as List<Object?>).cast<String>().where(
            (call) => call.contains(a.email),
          ),
          isEmpty,
          reason: 'Allowlisted $kind email must use the QA sink, not Resend',
        );
        expect(
          a.sink.existsSync(),
          isTrue,
          reason: 'The running server captured the $kind email',
        );
        final aBytes = a.sink.readAsBytesSync();
        final aRecord = requireJsonMap(jsonDecode(utf8.decode(aBytes)));
        expect(aRecord, containsPair('to', a.email));
        expect(aRecord, containsPair('kind', kind));
        expect(aRecord, containsPair('subject', subject));
        expect(aRecord, containsPair('text', contains(body)));

        final aOutput = devToolOutput(
          await router.call(devEmailLatestTool, {'act_as': a.user}),
        );
        expect(aOutput, containsPair('found', true));
        expect(aOutput, containsPair('email', a.email));
        expect(aOutput, containsPair('kind', kind));
        expect(aOutput, containsPair('subject', subject));
        expect(aOutput, containsPair('text', aRecord['text']));
        expect(jsonEncode(aOutput), isNot(contains(b.email)));
        expect(jsonEncode(aOutput), isNot(contains(otherUrl)));

        final bOutput = devToolOutput(
          await router.call(devEmailLatestTool, {'act_as': b.user}),
        );
        expect(bOutput, containsPair('found', true));
        expect(bOutput, containsPair('email', b.email));
        expect(bOutput, containsPair('kind', 'magicLink'));
        final bRecord = requireJsonMap(jsonDecode(utf8.decode(bBytes)));
        expect(bOutput, containsPair('sentAt', bRecord['sentAt']));
        if (bOutput.containsKey('verifyUrl')) {
          expect(bOutput['verifyUrl'], otherUrl);
        }
        expect(jsonEncode(bOutput), isNot(contains(a.email)));
        expect(jsonEncode(bOutput), isNot(contains(subject)));
        expect(a.sink.readAsBytesSync(), aBytes);
        expect(b.sink.readAsBytesSync(), bBytes);
        expect(await evidenceOutbox(db, a.user), aOutbox);
        expect(await evidenceOutbox(db, b.user), bOutbox);
      },
    );
  }

  for (final argument in ['user_id', 'email']) {
    test('mailbox inspection rejects an extra $argument selector', () async {
      final a = await createEvidenceActor(router, 'mail-actor');
      final b = await createEvidenceActor(router, 'mail-target');
      writeEvidenceMagicLink(a.email);
      writeEvidenceMagicLink(b.email);
      expectEvidenceRejectsExtraArguments(
        await router.call(devEmailLatestTool, {
          'act_as': a.user,
          argument: argument == 'email' ? b.email : b.user,
        }),
      );
    });
  }

  for (final (label, qaAuthEnabled, token) in [
    ('QA_AUTH_ENABLED unset', false, evidenceQaToken),
    ('an empty QA token', true, ''),
  ]) {
    test(
      'mailbox inspection refuses access with $label even if the file exists',
      () async {
        final disabled = await DevMcpRouterFixture.start(
          qaAuthEnabled: qaAuthEnabled,
          qaAuthToken: token,
        );
        final a = await createEvidenceActor(router, 'disabled-mail');
        writeEvidenceMagicLink(a.email);
        final before = a.sink.readAsBytesSync();
        final response = await disabled.call(devEmailLatestTool, {
          'act_as': a.user,
        });
        final result = requireResult(response);
        expect(result['isError'], isTrue, reason: response.body);
        final serialized = jsonEncode(result);
        expect(
          serialized,
          contains(RegExp(r'qa', caseSensitive: false)),
          reason: 'The refusal explains that QA auth is unavailable',
        );
        for (final forbidden in [
          a.email,
          qaVerifyUrl,
          qaMagicCode,
          'verifyUrl',
          '"found"',
          'sentAt',
          'magicLink',
        ]) {
          expect(serialized, isNot(contains(forbidden)));
        }
        expect(a.sink.readAsBytesSync(), before);
      },
    );
  }
});
