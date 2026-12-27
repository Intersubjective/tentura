@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../../client/test/support/activity_quiet_forwards_contract.dart';
import '../../../../client/test/support/forward_removal_contract.dart';
import '../../support/quiet_forwards_probe.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import '../requests/mcp_activity_fixture.dart' show ageEvents;

typedef _People = ({
  String author,
  String sender,
  String stranger,
  String viewer,
});

/// The people around a Request or Post ask their agents about it. Whether it
/// reached the viewer quietly must not show in any answer they get.
Future<void> main() => registerGrantTests('quiet_forwards_privacy', (fixture) {
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());

  /// Calls every read tool that can be asked with nothing but [item] and the
  /// viewer, as the agent of [user]: with what it requires, and about both
  /// where it takes more. A refusal is an answer too, and a tool added later
  /// is asked as well.
  Future<Map<String, String>> readings(
    String user,
    _People people,
    String item,
  ) async {
    final api = fixture();
    final known = {
      'request_id': item,
      'post_id': item,
      'candidate_id': people.viewer,
      'person_id': people.viewer,
      'user_id': people.viewer,
    };
    // The harness reuses one consent state, and the sweep is no agent's burst.
    await api.oauth.query('DELETE FROM public.oauth_authorize_tx');
    await api.oauth.query('DELETE FROM public.agent_call_window');
    final token = await PeopleReadPgFixture(api).token(
      user,
      scopes: const ['tentura.read', 'discussions.read'],
    );
    final answers = <String, String>{};
    for (final tool in listedMcpTools(await listMcpTools(api.probe, token))) {
      if ((tool['annotations'] as Map?)?['readOnlyHint'] != true) continue;
      final schema = tool['inputSchema']! as Map;
      final required = (schema['required'] as List?) ?? const [];
      if (!required.every(known.containsKey)) continue;
      final accepted = (schema['properties'] as Map?) ?? const {};
      final name = tool['name']! as String;
      final all = known.keys.where(accepted.containsKey).toList();
      for (final (how, arguments) in [
        ('', required),
        if (all.length > required.length) (' about both', all),
      ]) {
        final response = await callPeopleReadTool(api, token, name, {
          for (final argument in arguments) argument as String: known[argument],
        });
        answers['$name$how'] = response.body;
      }
    }
    return answers;
  }

  /// Four people whose ids sort alike each time, so that no list comes in
  /// another order by chance. The sender knows the author and the viewer.
  Future<_People> newPeople() async {
    final api = fixture();
    final ids = <String>[];
    for (final (rank, name) in [
      'Author',
      'Sender',
      'Stranger',
      'Viewer',
    ].indexed) {
      final id = 'U$rank${generateId('').substring(1)}';
      await api.oauth.query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @name, @key)',
        {
          'id': id,
          'name': name,
          'key': base64Encode(utf8.encode(id.padRight(32, '0'))),
        },
      );
      ids.add(id);
    }
    final [author, sender, stranger, viewer] = ids;
    for (final (one, other) in [(author, sender), (sender, viewer)]) {
      await PeopleReadPgFixture(api).voteFor(one, other);
      await PeopleReadPgFixture(api).voteFor(other, one);
      // Each is among the people the other may forward to.
      await api.oauth.query(
        'INSERT INTO test_scores (viewer, peer, ctx) '
        "VALUES (@one, @other, ''), (@other, @one, '')",
        {'one': one, 'other': other},
      );
    }
    return (author: author, sender: sender, stranger: stranger, viewer: viewer);
  }

  Future<String> publish(String author, int kind) async {
    final id = generateId('B');
    await fixture().oauth.query(
      '''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at, expires_at)
VALUES (@id, @author, @title, 'Saturday', 0, @kind::int::smallint, 1, false,
  now(), CASE WHEN @kind::int = 1 THEN now() + interval '7 days' END)
''',
      {
        'id': id,
        'author': author,
        'title': kind == kindPost ? '' : 'Move a desk',
        'kind': kind,
      },
    );
    return id;
  }

  /// [answer] without the identities and times that differ between any two
  /// forwards, and with its cursors and tokens opened. [people] keep their
  /// numbers; any other identity is numbered as [answer] first names it.
  String comparable(String answer, Map<String, int> people) {
    final numbers = {...people};
    return answer
        .replaceAllMapped(
          RegExp('eyJ[A-Za-z0-9_-]+=*'),
          (match) => utf8.decode(
            base64Url.decode(base64Url.normalize(match[0]!)),
            allowMalformed: true,
          ),
        )
        .replaceAll(
          RegExp(
            r'\d{4}-\d\d-\d\d[T ]\d\d:\d\d:\d\d[\d.]*(?:Z|[+-]\d\d:?\d\d)?',
          ),
          'a time',
        )
        .replaceAllMapped(
          RegExp(
            r'\b(?:[A-Z]{1,2}[0-9a-f]{12}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\b',
          ),
          (match) =>
              'id ${numbers.putIfAbsent(match[0]!, () => numbers.length)}',
        );
  }

  for (final (name, kind) in [('Request', kindRequest), ('Post', kindPost)]) {
    test(
      'the agents of the sender, the author and a stranger get the same answers about a $name forwarded quietly as about a usual one, until and after it is «Not for me»',
      () async {
        final api = fixture();

        Future<Map<String, String>> life({required bool quietly}) async {
          final people = await newPeople();
          if (quietly) {
            await const QuietForwards().quietManually(
              people.viewer,
              people.sender,
            );
          }
          final item = await publish(people.author, kind);
          final viewer = await api.humanJwt(user: people.viewer);
          final numbers = {
            item: 0,
            people.author: 1,
            people.sender: 2,
            people.stranger: 3,
            people.viewer: 4,
          };
          for (final (from, to) in [
            (people.author, people.sender),
            (people.sender, people.viewer),
          ]) {
            await getIt<ForwardCase>().forward(
              senderId: from,
              beaconId: item,
              recipientIds: [to],
            );
          }
          // Reading about an item marks it as seen in the background.
          await api.expectMutationSuccess(
            await api.humanJwt(user: people.sender),
            'mutation { beaconForwardMarkRead(id: "$item") }',
            'beaconForwardMarkRead',
          );
          final stamp = await api.oauth.query(
            'SELECT ${QuietSpelling.deliveryColumn} '
            'FROM public.beacon_forward_edge '
            'WHERE beacon_id = @item AND recipient_id = @viewer',
            {'item': item, 'viewer': people.viewer},
          );
          expect(stamp.single.single, quietly);

          final seen = <String, String>{};
          Future<void> look(String moment) async {
            for (final (who, user) in [
              ('sender', people.sender),
              ('author', people.author),
              ('stranger', people.stranger),
            ]) {
              final answers = await readings(user, people, item);
              for (final MapEntry(key: tool, value: answer)
                  in answers.entries) {
                seen['$moment, $who: $tool'] = comparable(answer, numbers);
              }
            }
          }

          Future<Map<Object?, Object?>> viewerCalls(
            RemovalCall call,
            String id,
          ) async =>
              (await api.graphqlSuccess(
                    viewer,
                    'mutation { ${RemovalWire.field(call, id)} }',
                    call.operation,
                  ))!
                  as Map<Object?, Object?>;

          // Agents read a receipt a few seconds after it is stored; without
          // this, what they read would depend on how fast the test runs.
          await ageEvents(api, item);
          await look('forwarded');
          final quiet =
              (await api.graphqlSuccess(
                    viewer,
                    '{ ${QuietPageWire.operation} '
                    '{ ${QuietPageWire.selection} } }',
                    QuietPageWire.operation,
                  ))!
                  as Map;
          expect(
            [
              for (final row in quiet[QuietPageWire.items]! as List)
                (row as Map)[QuietPageWire.beaconId],
            ],
            [if (quietly) item],
            reason: 'where the viewer finds it',
          );
          await look('listed');
          await api.expectMutationSuccess(
            viewer,
            'mutation { beaconForwardMarkRead(id: "$item") }',
            'beaconForwardMarkRead',
          );
          await look('opened');
          final removed = await viewerCalls(RemovalWire.remove, item);
          await look('removed');
          await viewerCalls(
            RemovalWire.upgrade,
            removed[RemovalWire.decision]! as String,
          );
          await look('not for me');

          // These answers do speak of the forward.
          if (kind == kindRequest) {
            for (final who in ['sender', 'author']) {
              final tree = '$who: tentura_request_forward_tree';
              expect(seen['forwarded, $tree'], contains('id 4'));
              expect(seen['opened, $tree'], isNot(seen['listed, $tree']));
              expect(seen['removed, $tree'], isNot(seen['opened, $tree']));
            }
            expect(
              seen['forwarded, sender: tentura_request_forward_candidates'],
              allOf(contains('id 4'), contains('already_shared')),
            );
          } else {
            expect(
              seen['forwarded, sender: tentura_request_member_webs'],
              contains('id 4'),
            );
          }

          for (final MapEntry(:key, :value) in seen.entries) {
            for (final (moment, earlier) in [
              ('listed, ', 'forwarded, '),
              ('not for me, ', 'removed, '),
            ]) {
              if (!key.startsWith(moment)) continue;
              expect(
                value,
                seen[key.replaceFirst(moment, earlier)],
                reason: '$key, as before',
              );
            }
          }
          return seen;
        }

        final usual = await life(quietly: false);
        final quiet = await life(quietly: true);

        expect(quiet.keys, usual.keys);
        expect({
          for (final part in usual.keys)
            if (quiet[part] != usual[part])
              part: 'usual ${usual[part]}, quiet ${quiet[part]}',
        }, isEmpty);
      },
    );
  }
});
