import 'dart:convert';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/entity/semantic_health.dart';
import 'package:tentura_server/domain/port/semantic_search_status_port.dart';

import '../http/cookies.dart';
import '../http/qa_request_gate.dart';
import '_base_controller.dart';

/// For the operator only. Registered when a token is configured.
final class SemanticHealthController extends BaseController {
  const SemanticHealthController(super.env, this._readHealth, this._status);

  static const path = '/health/semantic';

  final Future<SemanticHealth> Function() _readHealth;
  final SemanticSearchStatusPort _status;

  @override
  Future<Response> handler(Request request) async {
    if (!hasBearerToken(request, env.semanticHealthToken)) {
      return Response.unauthorized(null);
    }
    final state = await _status.status();
    final health = await _readHealth();
    return Response.ok(
      jsonEncode({
        'state': state.name,
        'safeMode': health.safeMode,
        'queuedJobs': health.queuedJobs,
        'quarantinedRevisions': health.quarantinedRevisions,
        'recentCrashes': health.recentCrashes,
      }),
      headers: {
        kHeaderContentType: kContentApplicationJson,
        kHeaderCacheControl: kCacheControlNoStore,
      },
    );
  }
}
