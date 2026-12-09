import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/api/http/db_admission_response.dart';
import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';

import '_base_controller.dart';

final _log = Logger('InviteAcceptExistingController');

/// `POST /api/v2/invite/<code>/accept-as-existing` consumes a single-use
/// invitation for an authenticated account. A Request invite grants admission
/// while the Request can still be forwarded.
@Injectable(order: 3)
final class InviteAcceptExistingController extends BaseController {
  const InviteAcceptExistingController(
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
    if (jwt == null || jwt.sub.isEmpty) {
      return Response.unauthorized(null);
    }

    try {
      final result = await _invitationCase.acceptAsExisting(
        code: code,
        userId: jwt.sub,
      );
      return Response.ok(
        jsonEncode({
          'ok': result.isConsumed,
          'requestLapsed': result == InviteAcceptance.requestLapsed,
        }),
        headers: {kHeaderContentType: 'application/json'},
      );
    } on IdNotFoundException catch (e) {
      return Response.notFound(
        jsonEncode(e.toMap),
        headers: {kHeaderContentType: 'application/json'},
      );
    } on ExceptionBase catch (e) {
      return dbAdmissionResponse(e) ??
          Response.badRequest(
            body: jsonEncode(e.toMap),
            headers: {kHeaderContentType: 'application/json'},
          );
    } catch (e, st) {
      _log.severe('invite.acceptExisting failed', e, st);
      return Response.internalServerError();
    }
  }
}
