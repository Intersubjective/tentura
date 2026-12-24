import 'package:tentura_server/domain/entity/account_deletion_request_email_payload.dart';
import 'package:tentura_server/domain/entity/email_notification_content.dart';
import 'package:tentura_server/domain/port/email_sender_port.dart';
import 'package:tentura_server/env.dart';

import 'file_sink_email_sender.dart';

/// Captures QA sign-in and notification mail for allowlisted recipients.
/// All other delivery goes through the configured inner sender.
class QaCapturingEmailSender implements EmailCodeSenderPort {
  QaCapturingEmailSender(this._env, this._inner);

  final Env _env;
  final EmailSenderPort _inner;
  late final _sink = FileSinkEmailSender.qa(_env);

  bool _captures(String to) => _env.isQaAuthEnabled && _env.isQaEmailDomain(to);

  @override
  Future<void> sendMagicLink({
    required String to,
    required String verifyUrl,
    String? inviterName,
    String? code,
  }) => (_captures(to) ? _sink : _inner).sendEmailSignIn(
    to: to,
    verifyUrl: verifyUrl,
    inviterName: inviterName,
    code: code,
  );

  @override
  Future<void> sendNotificationEmail({
    required String to,
    required String locale,
    required EmailNotificationContent content,
    String? listUnsubscribeUrl,
  }) => (_captures(to) ? _sink : _inner).sendNotificationEmail(
    to: to,
    locale: locale,
    content: content,
    listUnsubscribeUrl: listUnsubscribeUrl,
  );

  @override
  Future<void> sendDigestEmail({
    required String to,
    required String locale,
    required EmailDigestContent content,
    String? listUnsubscribeUrl,
  }) => (_captures(to) ? _sink : _inner).sendDigestEmail(
    to: to,
    locale: locale,
    content: content,
    listUnsubscribeUrl: listUnsubscribeUrl,
  );

  @override
  Future<void> sendAccountDeletionRequestAdminEmail({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) => _inner.sendAccountDeletionRequestAdminEmail(to: to, payload: payload);

  @override
  Future<void> sendAccountDeletionRequestUserConfirmation({
    required String to,
    required AccountDeletionRequestEmailPayload payload,
  }) => _inner.sendAccountDeletionRequestUserConfirmation(
    to: to,
    payload: payload,
  );
}
