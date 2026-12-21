@Tags(['pg', 'mr', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' show Response;
import 'package:test/test.dart';

import 'mcp_network_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => networkTests('invite_lineage', actor, (viewer) {
  for (final between in [false, true]) {
    final field = between ? 'inviteGenealogyBetween' : 'inviteGenealogy';
    test(
      'recorded links and people match $field including the nearest shared inviter',
      () async {
        final me = viewer();
        final root = await me.mutual('Root');
        final sibling = await me.mutual('Sibling');
        await me.born(root, DateTime.utc(2019));
        await me.joined(root, me.id, DateTime.utc(2020));
        await me.joined(root, sibling, DateTime.utc(2021));
        final args = between ? '(target_id: "$sibling")' : '';
        final graph =
            (await me.graph(field, '''
        $field$args {
        common_ancestor_node_key nodes { node_key user { id } }
        edges { ancestor_node_key descendant_node_key created_at }
      }'''))!
                as JsonObject;
        final people = {
          for (final node in jsonRows(graph['nodes']))
            node['node_key']: (node['user']! as JsonObject)['id'],
        };
        final expected = [
          for (final e in jsonRows(graph['edges']))
            (
              people[e['ancestor_node_key']],
              people[e['descendant_node_key']],
              utc(e['created_at']),
            ),
        ];
        expect(
          expected,
          unorderedEquals([
            (root, me.id, DateTime.utc(2020)),
            if (between) (root, sibling, DateTime.utc(2021)),
          ]),
        );
        if (between) expect(people[graph['common_ancestor_node_key']], root);
        final result = await me.network(genealogy, {
          if (between) 'person_id': sibling,
        });
        final links = jsonRows(result['links']);
        expect([
          for (final link in links)
            (link['inviterId'], link['personId'], utc(link['createdAt'])),
        ], unorderedEquals(expected));
        expect({
          for (final link in links) ...[link['inviterId'], link['personId']],
        }, unorderedEquals(people.values));
        if (between) {
          expect(
            result['commonInviterId'],
            people[graph['common_ancestor_node_key']],
          );
        }
      },
    );
  }
  test(
    'a root ends with no recorded inviter, not an unavailable person',
    () async {
      final result = await viewer().network(genealogy);
      expect(jsonRows(result['links']), isEmpty);
      expect(result['reason'], 'no_recorded_inviter');
    },
  );
  test(
    'deleted and blocked parents produce the same anonymous, undated step',
    () async {
      final me = viewer();
      final parent = await me.people.createUser('Secret ancestor');
      await me.born(parent, DateTime.utc(2017));
      await me.joined(parent, me.id, DateTime.utc(2018, 4, 12));
      await me.blockedBy(parent);
      final blocked = await me.networkCall(genealogy);
      await me.mcp.oauth.query('DELETE FROM public."user" WHERE id=@id', {
        'id': parent,
      });
      JsonObject anonymous(Response response) {
        final result = networkOutput(genealogy, response, [
          parent,
          'Secret ancestor',
          '2017-01-01',
          '2018-04-12',
        ]);
        expect(result['links'], [
          {'reason': 'person_unavailable'},
        ]);
        expect(result['reason'], 'person_unavailable');
        return {...result}..remove('asOf');
      }

      final deleted = await me.networkCall(genealogy);
      expect(anonymous(deleted), anonymous(blocked));
    },
  );
  for (final between in [false, true]) {
    test(
      '${between ? 'compared chains retain' : 'my chain retains'} a visible root above an anonymous middle inviter',
      () async {
        final me = viewer();
        final root = await me.mutual('Visible root');
        final parent = await me.people.createUser('Private middle');
        await me.born(root, DateTime.utc(2016));
        await me.joined(root, parent, DateTime.utc(2017, 5, 6));
        await me.joined(parent, me.id, DateTime.utc(2018, 4, 12));
        final sibling = between ? await me.mutual('Other branch') : null;
        if (sibling != null) {
          await me.joined(root, sibling, DateTime.utc(2021));
        }
        Future<JsonObject> read() => me.network(
          genealogy,
          {
            'person_id': ?sibling,
          },
          [parent, 'Private middle', '2017-05-06', '2018-04-12'],
        );
        await me.blockedBy(parent);
        final blocked = await read();
        await me.mcp.oauth.query('DELETE FROM public."user" WHERE id=@id', {
          'id': parent,
        });
        expect(await read(), blocked);
        final links = jsonRows(blocked['links']);
        expect(links.first, {'reason': 'person_unavailable'});
        expect(links[1], {'inviterId': root});
        expect(blocked['reason'], 'no_recorded_inviter');
        expect(links, hasLength(between ? 3 : 2));
        if (sibling != null) {
          expect(blocked['commonInviterId'], root);
          expect(blocked['targetReason'], 'no_recorded_inviter');
          expect(links.last['personId'], sibling);
          expect(links.last['inviterId'], root);
          expect(utc(links.last['createdAt']), DateTime.utc(2021));
        }
      },
    );
  }
  for (final own in [true, false]) {
    test(
      'children of ${own ? 'the viewer by default' : 'another visible inviter'} exclude a blocker from totals, rows and times',
      () async {
        final me = viewer();
        final parent = own ? me.id : await me.mutual('Visible inviter');
        await me.born(parent, DateTime.utc(2020));
        final last = await me.mutual('Alpha');
        final hidden = await me.mutual('Secret child');
        final first = await me.mutual('Zulu');
        await me.joined(parent, last, DateTime.utc(2023));
        await me.joined(parent, hidden, DateTime.utc(2022, 7, 9));
        await me.joined(parent, first, DateTime.utc(2021));
        await me.blockedBy(hidden);
        final result = await me.network(
          children,
          {if (!own) 'person_id': parent},
          [hidden, 'Secret child', '2022-07-09'],
        );
        expect(result['total'], 2);
        final rows = jsonRows(result['children']);
        expect(personIds(rows), [first, last]);
        expect(rows.map((r) => utc(r['createdAt'])), [
          DateTime.utc(2021),
          DateTime.utc(2023),
        ]);
        expect(jsonEncode(result), isNot(contains('person_unavailable')));
      },
    );
  }
});
