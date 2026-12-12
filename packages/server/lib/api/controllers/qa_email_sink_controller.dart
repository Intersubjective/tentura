import 'dart:convert';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/data/service/email/qa_email_sink.dart';

import '../http/cookies.dart';
import '../http/qa_request_gate.dart';
import '_base_controller.dart';

/// Development/staging-only access to the latest file-sink email for an
/// allowlisted QA address.
@Injectable(order: 3)
final class QaEmailSinkController extends BaseController {
  const QaEmailSinkController(super.env);

  Future<Response> latestEmail(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final sink = QaEmailSink(env);
    try {
      final (:email, :record) = await sink.latest(
        request.url.queryParameters['email'] ?? '',
      );
      return Response.ok(
        jsonEncode({
          'found': record != null,
          'email': email,
          if (record != null) ...{
            'kind': record.kind,
            'verifyUrl': record.verifyUrl,
            'sentAt': record.sentAt,
          },
        }),
        headers: _jsonNoStore,
      );
    } on QaEmailSinkRefusal catch (refusal) {
      return switch (refusal) {
        QaEmailSinkRefusal.disabled => Response.notFound(null),
        QaEmailSinkRefusal.invalidEmail => Response.badRequest(
          body: refusal.message,
        ),
        _ => Response.internalServerError(body: refusal.message),
      };
    }
  }

  Map<String, String> get _jsonNoStore => {
    kHeaderContentType: kContentApplicationJson,
    kHeaderCacheControl: kCacheControlNoStore,
  };

  @override
  Future<Response> handler(Request request) => latestEmail(request);
}
