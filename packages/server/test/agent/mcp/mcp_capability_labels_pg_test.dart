@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../grants/agent_grants_pg_fixture.dart';
import 'mcp_knowledge_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('private_labels', (fixture) {
  for (final phantom in [false, true]) {
    test(
      'only the owner sees private ${phantom ? 'phantom' : 'user'} labels set in either client',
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
        if (phantom) {
          await owner.update(id, 'tag-helper', {'capabilities': slugs});
        } else {
          await owner.write(setPrivateLabels, 'tag-neighbour', {
            ...args,
            'slugs': slugs,
          });
        }
        Future<void> check(List<String> expected) async {
          final graph = await owner.graph(field, query);
          expect(graph, unorderedEquals(expected));
          expect(
            (await owner.read(privateLabels, args))['slugs'],
            unorderedEquals(expected),
          );
        }

        await check(slugs);
        for (final viewer in [subject, third]) {
          final response = await viewer.call(privateLabels, args);
          if (phantom) {
            refusal(response);
            final denied = await mcp.graphqlBody(viewer.jwt, '{ $query }');
            expect(
              denied['errors'],
              contains(
                containsPair(
                  'extensions',
                  containsPair('code', allOf(matches(r'^\d+$'), isNot('1000'))),
                ),
              ),
            );
            for (final slug in slugs) {
              expect(jsonEncode(denied), isNot(contains(slug)));
              expect(response.body, isNot(contains(slug)));
            }
          } else {
            expect(await viewer.graph(field, query), isEmpty);
            expect(readToolOutput(response)['slugs'], isEmpty);
          }
        }
        final mutation = phantom
            ? 'phantomCapabilityLabelsSet'
            : 'capabilityPrivateLabelSet';
        await owner.privateMutation(
          'mutation { $mutation($key: "$id", slugs: ["transport"]) }',
          mutation,
        );
        await check(['transport']);
      },
    );
  }
});
