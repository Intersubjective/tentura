import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'dev_mcp_pg_fixture.dart';

const devUserCreateTool = 'dev_user_create';
const devUsersListTool = 'dev_users_list';

Future<http.Response> requestDevUser(
  DevMcpRouterFixture router,
  String run,
  String key, {
  String displayName = 'Dev test user',
  String? invitedBy,
}) => router.call(devUserCreateTool, {
  'run_id': run,
  'key': key,
  'display_name': displayName,
  'invited_by': ?invitedBy,
});

Future<String> createDevUser(
  DevMcpRouterFixture router,
  String run,
  String key, {
  String displayName = 'Dev test user',
  String? invitedBy,
}) async => devUserId(
  devToolOutput(
    await requestDevUser(
      router,
      run,
      key,
      displayName: displayName,
      invitedBy: invitedBy,
    ),
  ),
);

Map<String, Object?> devToolOutput(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isNot(true), reason: response.body);
  return requireJsonMap(result['structuredContent']);
}

String devUserId(Map<String, Object?> output) {
  final id = output['user_id'];
  expect(id, isA<String>().having((id) => id, 'user id', isNotEmpty));
  return id! as String;
}
