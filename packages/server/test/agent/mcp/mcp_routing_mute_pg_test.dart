@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_forward_controls_fixture.dart';
import 'mcp_transport_fixture.dart' show expectUnknownTool;

Future<void> main() => registerGrantTests('routing_preferences', (fixture) {
  test(
    'routing tools are absent and cannot change preferences',
    () async {
      final api = fixture();
      final actor = await controlGrant(api, scopes: authorizeScopes);
      for (final value in [true, true, false, false]) {
        expectUnknownTool(
          await callPeopleReadTool(api, actor.grant.token, routingRead, {}),
        );
        final before = await controlState(api);
        expectUnknownTool(
          await invokeControl(actor, setMute, {
            'slug': 'transport',
            'muted': value,
          }),
        );
        expect(await controlState(api), before);
      }
      final before = await controlState(api);
      expectUnknownTool(
        await invokeControl(actor, setMute, {
          'slug': 'not_a_capability',
          'muted': true,
        }),
      );
      expect(await controlState(api), before);
    },
  );
});
