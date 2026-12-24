import 'package:shelf_plus/shelf_plus.dart';

import 'package:tentura_server/domain/use_case/dev_login_link_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import '../http/cookies.dart';
import '../http/dev_login_path.dart';

final class DevLoginController {
  const DevLoginController(this._publicOrigin, this._links, this._sessions);

  final Uri _publicOrigin;
  final DevLoginLinkCase _links;
  final SessionCase _sessions;

  static final _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');
  static const _headers = {
    kHeaderCacheControl: kCacheControlNoStore,
    'referrer-policy': 'no-referrer',
  };

  Future<Uri> issueUrl(String userId) async =>
      _publicOrigin.resolve('$devLoginPath${await _links.issue(userId)}');

  Future<Response> redeem(Request request, String token) async {
    // Shelf also dispatches HEAD to GET handlers. A probe must not redeem.
    if (request.method != 'GET') {
      return Response(405, headers: {..._headers, 'allow': 'GET'});
    }
    final session = _tokenPattern.hasMatch(token)
        ? await _links.redeem(token)
        : null;
    if (session == null) {
      return Response(
        410,
        body: 'This login link is no longer available.',
        headers: _headers,
      );
    }
    return Response.seeOther(
      _publicOrigin.resolve('/'),
      headers: withSetCookie(
        _headers,
        buildSetCookie(
          name: _sessions.sessionCookieName(),
          value: session,
          maxAgeSeconds: _sessions.sessionCookieMaxAge().inSeconds,
        ),
      ),
    );
  }
}
