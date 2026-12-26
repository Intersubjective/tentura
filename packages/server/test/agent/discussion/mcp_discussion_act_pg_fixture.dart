import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/beacon_room_repository_port.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_discussion_pg_fixture.dart';

extension DiscussionActions on DiscussionPgFixture {
  Future<http.Response> act(
    String action,
    String operationId, [
    Map<String, Object?> arguments = const {},
  ]) => data.call('tentura_discussion_act', operationId, {
    'request_id': request,
    'action': action,
    ...arguments,
  });

  Future<DateTime?> mainRoomLastSeen(String userId) =>
      getIt<BeaconRoomRepositoryPort>().getMainRoomLastSeen(
        beaconId: request,
        userId: userId,
      );
}

void expectActDenied(http.Response response) {
  expectWriteDenied(response);
  expect(
    toolErrorDetails(requireResult(response)),
    containsPair('code', allOf(isA<String>(), isNotEmpty)),
  );
}
