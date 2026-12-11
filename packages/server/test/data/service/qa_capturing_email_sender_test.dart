import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;
import 'package:test/test.dart';

import 'package:tentura_server/data/service/email/email_sink_writer.dart';
import 'package:tentura_server/data/service/email/qa_capturing_email_sender.dart';
import 'package:tentura_server/data/service/email/templates/email_template_renderer.dart';
import 'package:tentura_server/domain/entity/account_deletion_request_email_payload.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/env.dart';

void main() {
  late Directory captureDir;
  late _RecordingEmailSender inner;

  setUp(() {
    captureDir = Directory.systemTemp.createTempSync('qa-capturing-sender-');
    inner = _RecordingEmailSender();
  });

  tearDown(() {
    captureDir.deleteSync(recursive: true);
    final defaultCapture = Directory(Env.kDefaultQaCaptureDir);
    if (defaultCapture.existsSync()) {
      for (final entity in defaultCapture.listSync()) {
        if (entity is File && entity.path.contains('qa-capturing-sender')) {
          entity.deleteSync();
        }
      }
    }
  });

  Env qaEnv({String capturePath = '', bool enabled = true}) => Env(
    environment: Environment.test,
    emailDebugSinkDir: capturePath,
    qaAuthEnabled: enabled,
    qaAuthToken: 'secret',
    qaEmailDomains: const ['test.tentura.local'],
  );

  test('captures QA-domain magic links without calling inner sender', () async {
    const email = 'agent@test.tentura.local';
    final env = qaEnv();
    final sender = QaCapturingEmailSender(env, inner);

    await sender.sendMagicLink(
      to: email,
      verifyUrl: 'https://dev.tentura.io/auth/email/verify?t=qa',
      inviterName: 'Tester',
    );

    expect(inner.magicLinkCalls, isEmpty);
    final fileName = EmailSinkWriter.sanitizeEmailForFileName(email);
    final file = File('${Env.kDefaultQaCaptureDir}/$fileName.json');
    addTearDown(() {
      if (file.existsSync()) {
        file.deleteSync();
      }
    });
    expect(file.existsSync(), isTrue);
    final json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(json['to'], email);
    expect(json['verifyUrl'], contains('t=qa'));
    expect(json['inviterName'], 'Tester');
  });

  test('delegates non-QA magic links to inner sender', () async {
    final sender = QaCapturingEmailSender(qaEnv(), inner);

    await sender.sendMagicLink(
      to: 'real@gmail.com',
      verifyUrl: 'https://dev.tentura.io/auth/email/verify?t=real',
    );

    expect(inner.magicLinkCalls, hasLength(1));
    expect(inner.magicLinkCalls.single.to, 'real@gmail.com');
  });

  test(
    'delegates notification and digest emails when QA auth is disabled',
    () async {
      final sender = QaCapturingEmailSender(
        qaEnv(capturePath: captureDir.path, enabled: false),
        inner,
      );

      await sender.sendNotificationEmail(
        to: 'agent@test.tentura.local',
        locale: 'en',
        content: const EmailNotificationContent(
          item: EmailNotificationItem(
            title: 'Title',
            body: 'Body',
            url: 'https://example.test/beacon/1',
          ),
          unsubscribeUrl: 'https://example.test/unsub',
          managePrefsUrl: 'https://example.test/prefs',
        ),
      );
      await sender.sendDigestEmail(
        to: 'agent@test.tentura.local',
        locale: 'en',
        content: const EmailDigestContent(
          sections: [],
          unsubscribeUrl: 'https://example.test/unsub',
          managePrefsUrl: 'https://example.test/prefs',
        ),
      );

      expect(inner.notificationCalls, 1);
      expect(inner.digestCalls, 1);
      expect(captureDir.listSync(), isEmpty);
    },
  );

  for (final kind in ['notification', 'digest']) {
    test(
      'captures rendered $kind mail only for allowlisted recipients outside production',
      () async {
        final qa = QaCapturingEmailSender(
          qaEnv(capturePath: captureDir.path),
          inner,
        );
        final prod = QaCapturingEmailSender(
          Env(
            environment: Environment.prod,
            serverUri: Uri.parse('https://tentura.test'),
            publicKey: Env.kJwtPublicKey,
            privateKey: Env.kJwtPrivateKey,
            emailDebugSinkDir: captureDir.path,
            qaAuthEnabled: true,
            qaAuthToken: 'secret',
            qaEmailDomains: const ['test.tentura.local'],
          ),
          inner,
        );
        const outside = 'someone@gmail.com';
        const prodRecipient = 'production-recipient@test.tentura.local';
        const qaRecipient = 'dev-recipient@test.tentura.local';
        const locale = 'ru';
        const url = 'https://example.test/requests/garden';
        const unsubscribe = 'https://example.test/unsubscribe';
        const prefs = 'https://example.test/preferences';
        const notice = EmailNotificationContent(
          item: EmailNotificationItem(
            title: 'Garden cleanup',
            subject: 'Изменился срок',
            body: 'Проверьте срок запроса.',
            url: url,
          ),
          unsubscribeUrl: unsubscribe,
          managePrefsUrl: prefs,
        );
        const digest = EmailDigestContent(
          sections: [
            EmailDigestSection(
              heading: 'Требуют внимания',
              entries: [
                EmailDigestGroup(
                  label: 'Garden cleanup',
                  lines: ['Проверьте срок запроса.'],
                  url: url,
                ),
              ],
            ),
          ],
          unsubscribeUrl: unsubscribe,
          managePrefsUrl: prefs,
        );
        final isDigest = kind == 'digest';
        Future<void> send(QaCapturingEmailSender sender, String to) => isDigest
            ? sender.sendDigestEmail(to: to, locale: locale, content: digest)
            : sender.sendNotificationEmail(
                to: to,
                locale: locale,
                content: notice,
              );
        final recipients = isDigest
            ? inner.digestRecipients
            : inner.notificationRecipients;
        await send(qa, outside);
        await send(prod, prodRecipient);
        expect(recipients, [outside, prodRecipient]);
        expect(captureDir.listSync(), isEmpty);

        await send(qa, qaRecipient);
        expect(recipients, [
          outside,
          prodRecipient,
        ], reason: 'QA mail must not reach the inner sender');
        final file = File(
          '${captureDir.path}/${EmailSinkWriter.sanitizeEmailForFileName(qaRecipient)}.json',
        );
        expect(file.existsSync(), isTrue);
        final payload =
            jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
        const renderer = EmailTemplateRenderer();
        final rendered = isDigest
            ? renderer.renderDigest(content: digest, locale: locale)
            : renderer.renderNotification(content: notice, locale: locale);
        expect(payload, containsPair('to', qaRecipient));
        expect(payload, containsPair('kind', kind));
        expect(payload, containsPair('subject', rendered.subject));
        expect(payload, containsPair('text', rendered.text));
      },
    );
  }
}

final class _RecordingEmailSender implements EmailSenderPort {
  final magicLinkCalls =
      <({String to, String verifyUrl, String? inviterName})>[];
  final notificationRecipients = <String>[];
  final digestRecipients = <String>[];
  int get notificationCalls => notificationRecipients.length;
  int get digestCalls => digestRecipients.length;

  @override
  Future<void> sendMagicLink({
    required String to,
    required String verifyUrl,
    String? inviterName,
  }) async {
    magicLinkCalls.add((
      to: to,
      verifyUrl: verifyUrl,
      inviterName: inviterName,
    ));
  }

  @override
  Future<void> sendNotificationEmail({
    required String to,
    required String locale,
    required EmailNotificationContent content,
    String? listUnsubscribeUrl,
  }) async {
    notificationRecipients.add(to);
  }

  @override
  Future<void> sendDigestEmail({
    required String to,
    required String locale,
    required EmailDigestContent content,
    String? listUnsubscribeUrl,
  }) async {
    digestRecipients.add(to);
  }

  @override
  Future<void> sendAccountDeletionRequestAdminEmail({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) async {}

  @override
  Future<void> sendAccountDeletionRequestUserConfirmation({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) async {}
}
