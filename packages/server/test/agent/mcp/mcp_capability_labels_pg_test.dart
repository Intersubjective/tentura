@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart' show expectUnknownTool;

Future<void> main() => McpPgFixture.register('private_labels', (fixture) {
  for (final phantom in [false, true]) {
    test(
      'neither transport exposes private ${phantom ? 'phantom' : 'user'} labels; MCP cannot read or set them',
      () async {
        final mcp = fixture();
        final people = PeopleReadPgFixture(mcp);
        Future<KnowledgeViewer> viewer(String name) async =>
            KnowledgeViewer.create(mcp, await people.createUser(name));
        final owner = await viewer('Owner');
        final subject = await viewer('Neighbour');
        final third = await viewer('Visitor');
        final id = phantom
            ? await people.createPhantom(owner.id, 'Helper')
            : subject.id;
        if (!phantom) {
          await people.voteFor(owner.id, id);
          await people.voteFor(third.id, id);
        }
        final args = {'person_id': id};
        final key = phantom ? 'phantomId' : 'subjectUserId';
        final field = phantom
            ? 'phantomCapabilityLabels'
            : 'myPrivateLabelsForUser';
        final query = '$field($key: "$id")';
        const slugs = ['translation', 'pickup_delivery'];
        final mutation = phantom
            ? 'phantomCapabilityLabelsSet'
            : 'capabilityPrivateLabelSet';
        final table = phantom
            ? 'phantom_capability_label'
            : 'person_capability_event';
        final before = await owner.rows(table);
        final reply = await mcp.graphqlBody(
          owner.jwt,
          'mutation { $mutation($key: "$id", slugs: ${jsonEncode(slugs)}) }',
        );
        expect(
          reply['errors'],
          contains(
            containsPair(
              'message',
              'Cannot query field "$mutation" on type "Mutation".',
            ),
          ),
        );
        expectUnknownTool(
          await owner.call(setPrivateLabels, {
            ...args,
            'operation_id': 'tag-neighbour',
            'slugs': ['pets'],
          }),
        );
        for (final caller in [owner, subject, third]) {
          final response = await caller.call(privateLabels, args);
          expectUnknownTool(response);
          final denied = await mcp.graphqlBody(caller.jwt, '{ $query }');
          expect(
            denied['errors'],
            contains(
              containsPair(
                'message',
                'Cannot query field "$field" on type "Query".',
              ),
            ),
          );
          for (final slug in slugs) {
            expect(jsonEncode(denied), isNot(contains(slug)));
            expect(response.body, isNot(contains(slug)));
          }
        }
        expect(await owner.rows(table), before);
      },
    );
  }
}, lastInclusiveVersion: '0436');
