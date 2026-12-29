import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/api/http/cookies.dart';
import 'package:tentura_server/api/http/db_admission_response.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/enum.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '_base_controller.dart';

final _log = Logger('InvitePreviewController');

/// `GET /api/v2/invite/<code>/preview` — JSON preview of an invite for the
/// caller, allowing both anonymous and signed-in previews.
/// An authenticated POST records an attempted opening of a blocked Request
/// invite and returns the same privacy-preserving preview. The same-origin
/// landing can opt in to recording only blocked openings on a signed-in GET.
@Injectable(order: 3)
final class InvitePreviewController extends BaseController {
  const InvitePreviewController(
    super.env,
    this._invitationCase,
  );

  final InvitationCase _invitationCase;

  @override
  Future<Response> handler(Request request) async {
    final code = request.params['code'] ?? '';
    if (code.isEmpty) {
      return Response.badRequest(body: 'missing invite code');
    }
    final jwt = request.context[kContextJwtKey] as JwtEntity?;
    final callerUserId =
        (jwt == null || jwt.sub.isEmpty || jwt.roles.contains(UserRoles.anon))
        ? null
        : jwt.sub;
    try {
      final requestId = request.url.queryParameters['r'] ?? '';
      final result = await _invitationCase.preview(
        code: code,
        opened: request.method == 'POST',
        recordBlockedOpening:
            request.method == 'GET' &&
            callerUserId != null &&
            !request.headers.containsKey(kHeaderAuthorization) &&
            request.headers['sec-fetch-site'] == 'same-origin' &&
            request.headers['x-tentura-invite-opening'] == '1',
        callerUserId: callerUserId,
        requestId: requestId.isEmpty || requestId.contains('\u0000')
            ? null
            : requestId,
      );
      return Response.ok(
        jsonEncode(
          result.toJson(
            // Landing renders an ordinary <img> without an Authorization header.
            bearerClient: request.headers.containsKey(kHeaderAuthorization),
          ),
        ),
        headers: _previewHeaders(request),
      );
    } catch (e, st) {
      final busy = dbAdmissionResponse(e);
      if (busy != null) return busy.change(headers: _previewHeaders(request));
      _log.severe('invite.preview failed', e, st);
      return Response.internalServerError();
    }
  }

  Map<String, Object> _previewHeaders(Request request) {
    final headers = <String, Object>{
      kHeaderContentType: kContentApplicationJson,
      kHeaderCacheControl: kCacheControlNoStore,
    };
    final origin = request.headers['origin'];
    if (origin != null &&
        env.publicOrigin.isNotEmpty &&
        origin == Uri.parse(env.publicOrigin).origin) {
      headers['Access-Control-Allow-Origin'] = origin;
      headers['Access-Control-Allow-Credentials'] = 'true';
      headers[kHeaderVary] = 'Origin';
    }
    return headers;
  }
}
