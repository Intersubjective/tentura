import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'dev_mcp_pg_fixture.dart';
import 'dev_puppet_pg_fixture.dart';
import 'dev_user_tools_test_support.dart';

const devLoginTool = 'dev_login_link';
const devLoginPath = '/_qa/login/';
const devLoginAppOrigin = 'https://app.tentura.test';

Future<http.Response> requestDevLogin(
  DevMcpRouterFixture router,
  String user,
) => router.call(devLoginTool, {'user_id': user});

Future<Uri> issueDevLogin(DevMcpRouterFixture router, String user) async =>
    loginUrl(await requestDevLogin(router, user));

Uri loginUrl(http.Response response) {
  final links = devToolOutput(response).values
      .whereType<String>()
      .map(Uri.tryParse)
      .nonNulls
      .where((uri) => uri.path.startsWith(devLoginPath));
  expect(links, hasLength(1), reason: 'The tool must return a redemption URL');
  final url = links.single;
  expect(url.scheme, isIn(['http', 'https']));
  expect(url.host, isNotEmpty);
  expect(url.pathSegments, ['_qa', 'login', isNotEmpty]);
  return url;
}

String devLoginHash(String token) =>
    sha256.convert(utf8.encode(token)).toString();

String newLoginToken() {
  final random = Random.secure();
  return base64UrlEncode(
    List.generate(32, (_) => random.nextInt(256)),
  ).replaceFirst('=', '');
}

// Give route-only tests the persisted state of an issued link so they diagnose
// redemption independently of the MCP tool. The privacy test joins both paths.
Future<Uri> seedDevLogin(
  DevPuppetPgFixture db,
  String user, {
  bool expired = false,
}) async {
  final token = newLoginToken();
  await db.query(
    '''
INSERT INTO public.dev_login_link (user_id, token_hash, expires_at)
VALUES (@user, @hash, now() + CASE WHEN @expired::boolean THEN interval '-1 minute' ELSE interval '10 minutes' END)
''',
    {'user': user, 'hash': devLoginHash(token), 'expired': expired},
  );
  return Uri.parse('$devLoginAppOrigin$devLoginPath$token');
}

Future<http.Response> redeemDevLogin(
  DevMcpRouterFixture router,
  Uri link,
) async {
  // Use the URL's actual path and query, on the loopback test listener.
  final target = router.url.resolve(
    link.path + (link.hasQuery ? '?${link.query}' : ''),
  );
  final request = http.Request('GET', target)..followRedirects = false;
  return router.client
      .send(request)
      .then(http.Response.fromStream)
      .timeout(const Duration(seconds: 20));
}

Future<Result> devLoginRows(DevPuppetPgFixture db, String user) => db.query(
  'SELECT token_hash, used_at, expires_at FROM public.dev_login_link '
  'WHERE user_id = @user',
  {'user': user},
);

Future<Map<String, String>> sessionAccounts(DevPuppetPgFixture db) async => {
  for (final row in await db.query(
    'SELECT id, account_id FROM public.account_session',
  ))
    row[0]! as String: row[1]! as String,
};

void expectLoginRedirect(http.Response response) {
  expect(
    response.statusCode,
    isIn([302, 303]),
    reason: 'A fresh link must open the app',
  );
  expect(response.headers['location'], isNotEmpty);
}
