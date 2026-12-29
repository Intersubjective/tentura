@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../requests/mcp_forward_controls_fixture.dart';
import 'mcp_transport_fixture.dart' show expectUnknownTool;

Future<void> main() => registerGrantTests('routing_preferences', (fixture) {
  test(
    'routing mutes stay app-only, idempotent and per account',
    () async {
      final api = fixture();
      final actor = await controlGrant(api, scopes: authorizeScopes);
      final other = await api.createUser();
      final jwt = await api.humanJwt();
      final theirJwt = await api.humanJwt(user: other);
      Future<void> mute(String token, String slug, {bool muted = true}) =>
          api.expectMutationSuccess(
            token,
            'mutation { setRoutingMute(slug: "$slug", muted: $muted) }',
            'setRoutingMute',
          );
      Future<Object?> app(String token) =>
          api.graphqlSuccess(token, '{ myRoutingTags }', 'myRoutingTags');
      Future<void> check(List<String> expected) async {
        expectUnknownTool(
          await callPeopleReadTool(api, actor.grant.token, routingRead, {}),
        );
        expect(await app(jwt), unorderedEquals(expected));
        expect(await app(theirJwt), ['tools']);
      }

      await mute(theirJwt, 'tools');
      await mute(jwt, 'storage');
      await check(['storage']);
      for (final value in [true, true, false, false]) {
        final before = await controlState(api);
        expectUnknownTool(
          await invokeControl(actor, setMute, {
            'slug': 'transport',
            'muted': value,
          }),
        );
        expect(await controlState(api), before);
        await mute(jwt, 'transport', muted: value);
        await check(['storage', if (value) 'transport']);
      }
      final before = await controlState(api);
      expectUnknownTool(
        await invokeControl(actor, setMute, {
          'slug': 'not_a_capability',
          'muted': true,
        }),
      );
      expect(await controlState(api), before);
      await check(['storage']);
      await mute(jwt, 'storage', muted: false);
      await check([]);
    },
  );
});
