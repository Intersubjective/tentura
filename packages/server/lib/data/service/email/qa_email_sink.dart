import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/env.dart';

import 'email_sink_writer.dart';

typedef QaEmailRecord = ({
  String? kind,
  String? sentAt,
  String? verifyUrl,
  String? subject,
  String? text,
});

enum QaEmailSinkRefusal implements Exception {
  disabled('QA auth is disabled'),
  invalidEmail('invalid QA email'),
  invalidPayload('invalid debug sink payload'),
  wrongRecipient('debug sink email mismatch');

  const QaEmailSinkRefusal(this.message);
  final String message;
}

/// The same by-recipient sink written by both QA capture and local delivery.
final class QaEmailSink {
  const QaEmailSink(this._env);

  final Env _env;

  String _authorizedEmail(String rawEmail) {
    if (!_env.isQaAuthEnabled) throw QaEmailSinkRefusal.disabled;
    final email = rawEmail.trim().toLowerCase();
    if (email.startsWith('@') || !_env.isQaEmailDomain(email)) {
      throw QaEmailSinkRefusal.invalidEmail;
    }
    return email;
  }

  Future<({String email, QaEmailRecord? record})> latest(
    String rawEmail,
  ) async {
    final email = _authorizedEmail(rawEmail);
    final name = EmailSinkWriter.sanitizeEmailForFileName(email);
    final file = File('${_env.qaEmailCaptureDir}/$name.json');
    if (!await file.exists()) return (email: email, record: null);

    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } on FormatException {
      throw QaEmailSinkRefusal.invalidPayload;
    } on FileSystemException {
      throw QaEmailSinkRefusal.invalidPayload;
    }
    if (decoded is! Map<String, Object?>) {
      throw QaEmailSinkRefusal.invalidPayload;
    }
    if (decoded['to'] case final String to when to.toLowerCase() == email) {
      return (
        email: email,
        record: (
          kind: _text(decoded['kind']),
          sentAt: _text(decoded['sentAt']),
          verifyUrl: _text(decoded['verifyUrl']),
          subject: _text(decoded['subject']),
          text: _text(decoded['text']),
        ),
      );
    }
    throw QaEmailSinkRefusal.wrongRecipient;
  }

  static String? _text(Object? value) => value is String ? value : null;
}
