@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart' show expectApplied;
import 'mcp_trust_pg_fixture.dart';

Future<void> main() => TrustPgFixture.register('trust_tools', (fixture) {
  for (final tool in trustTools) {
    test('$tool advertises exactly one required person ID', () async {
      final data = fixture();
      final tools = listedMcpTools(
        await listMcpTools(data.people.mcp.probe, data.grant.token),
      );
      final matches = tools.where((entry) => entry['name'] == tool);
      expect(matches, hasLength(1), reason: 'Missing $tool for trust.write');
      final schema = requireJsonMap(matches.single['inputSchema']);
      expect(schema['type'], 'object');
      expect(
        schema['required'],
        unorderedEquals(['person_id', 'operation_id']),
      );
      expect(schema['additionalProperties'], isFalse);
      final properties = requireJsonMap(schema['properties']);
      expect(
        properties.keys,
        unorderedEquals([
          'person_id',
          'operation_id',
          'confirm',
          if (tool == blockTool) 'cascade',
          if (tool == disconnectTool || tool == blockTool) 'confirm_trust_loss',
        ]),
      );
      expect(properties['person_id'], containsPair('type', 'string'));
      expect(properties['operation_id'], containsPair('type', 'string'));
      expect(properties['confirm'], containsPair('type', 'boolean'));
      if (tool == blockTool) {
        expect(properties['cascade'], containsPair('type', 'boolean'));
      }
    });
  }

  test('connecting to a user outside the caller’s view is refused', () async {
    final data = fixture();
    final visible = await data.people.createPerson();
    final unseen = await data.people.createPerson();
    await data.people.makeVisible([visible]);
    final field = await getIt<ConstellationFieldCase>().load(
      viewerId: data.people.owner,
      context: '',
    );
    expect(field.peers.map((peer) => peer.id), contains(visible));
    expect(field.peers.map((peer) => peer.id), isNot(contains(unseen)));
    expect(await data.people.vote(unseen), isNull);

    expectTrustRefused(
      await data.call(connectTool, 'connect-unseen', {'person_id': unseen}),
    );
    expect(await data.people.vote(unseen), isNull);
  });

  test(
    'connecting to a visible user records a positive vote immediately',
    () async {
      final data = fixture();
      final target = await data.people.createPerson();
      await data.people.makeVisible([target]);
      expect(await data.people.vote(target), isNull);

      expectApplied(
        await data.call(connectTool, 'connect-visible', {
          'person_id': target,
        }),
      );
      expect(await data.people.vote(target), 1);
    },
  );

  test(
    'disconnecting leaves trust in place until the same operation is confirmed',
    () async {
      final data = fixture();
      final target = await data.people.createPerson();
      await data.people.prepareTargets(disconnectTool, [target]);
      final args = {'person_id': target, 'confirm_trust_loss': true};
      const operation = 'disconnect-neighbour';
      expect(await data.people.vote(target), 1);

      expect(
        expectConfirmationRequired(
          await data.call(disconnectTool, operation, args),
        ),
        operation,
      );
      expect(await data.people.vote(target), 1);

      expectApplied(
        await data.call(disconnectTool, operation, args, confirm: true),
      );
      expect(await data.people.vote(target), 0);
    },
  );

  test(
    'blocking creates a block only after the same operation is confirmed',
    () async {
      final data = fixture();
      final target = await data.people.createPerson();
      await data.people.makeVisible([target]);
      final args = {'person_id': target};
      const operation = 'block-neighbour';
      expect(await data.people.isBlocked(target), isFalse);

      expect(
        expectConfirmationRequired(await data.call(blockTool, operation, args)),
        operation,
      );
      expect(await data.people.isBlocked(target), isFalse);

      expectApplied(await data.call(blockTool, operation, args, confirm: true));
      expect(await data.people.isBlocked(target), isTrue);
    },
  );

  test('unblocking removes an existing block immediately', () async {
    final data = fixture();
    final target = await data.people.createPerson();
    await data.people.seedBlock(target);
    expect(await data.people.isBlocked(target), isTrue);

    expectApplied(
      await data.call(unblockTool, 'unblock-neighbour', {
        'person_id': target,
      }),
    );
    expect(await data.people.isBlocked(target), isFalse);
  });

  for (final tool in trustTools) {
    for (final listArgument in [true, false]) {
      final shape = listArgument
          ? 'a list of person IDs'
          : 'a second person ID';
      test('$tool rejects $shape without changing trust or budget', () async {
        final data = fixture();
        final first = await data.people.createPerson();
        final second = await data.people.createPerson();
        await data.people.prepareTargets(tool, [first, second]);
        final before = await data.people.snapshot();
        final budget = await data.budgetRow();
        final arguments = listArgument
            ? <String, Object?>{
                'person_id': [first, second],
              }
            : <String, Object?>{'person_id': first, 'other_person_id': second};

        final response = await data.call(tool, 'invalid-targets', arguments);
        expect(response.statusCode, 200, reason: response.body);
        final body = requireJsonMap(jsonDecode(response.body));
        if (body.containsKey('error')) {
          requireRpcError(response, -32602);
          expect(
            body['error'],
            isNot(containsPair('message', 'Unknown tool')),
            reason: '$tool must reject the arguments, not be missing',
          );
        } else {
          expectTrustRefused(response);
        }
        expect(await data.people.snapshot(), before);
        expect(await data.budgetRow(), budget);
      });
    }
  }
});
