@Tags(['pg', 'repo-files', 'mr'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/utils/id.dart';

import '../agent/mcp/mcp_capability_outward_pg_test.dart' show seedDirectInvite;
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../agent/requests/mcp_fact_fixture.dart' show FactRoom;
import '../support/client_direct_operations.dart';
import '../support/retired_graphql.dart';

const _legacyTables = [
  'person_capability_event',
  'phantom_capability_label',
  'capability_routing_mute',
  'invite_seed_prompt_state',
  'capability_evidence_edge',
  'beacon_closure_acknowledgement',
];

String _unknown(String type, String field) =>
    'Cannot query field "$field" on type "$type".';

void _denied(JsonObject result, {String? message}) {
  expect(result['errors'], isNotEmpty, reason: '$message: $result');
  if (message != null) {
    expect(
      jsonRows(result['errors']).map((error) => error['message']),
      contains(message),
    );
  }
  expect(result['data'], anyOf(isNull, isEmpty));
}

// Only report table names, not users' stored content, on a failed write guard.
Iterable<String> _changed(JsonObject before, JsonObject after) =>
    before.keys.where(
      (table) => !equals(before[table]).matches(after[table], {}),
    );

final _documents = ClientDocuments.read(Directory('../client/lib'));

extension on KnowledgeViewer {
  Future<JsonObject> post(String document) => mcp.graphqlBody(jwt, document);

  Future<JsonObject> clientResponse(
    String operation,
    JsonObject variables,
  ) async {
    final response = await mcp.oauth.api(
      Request(
        'POST',
        mcp.probe.baseUrl.resolve('/api/v2/graphql'),
        headers: {
          'authorization': 'Bearer $jwt',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'operationName': operation,
          'query': _documents.source(operation),
          'variables': variables,
        }),
      ),
    );
    expect(response.statusCode, 200);
    return jsonDecode(await response.readAsString()) as JsonObject;
  }

  Future<Object?> client(String operation, JsonObject variables) async {
    final result = await clientResponse(operation, variables);
    expect(result['errors'], isNull, reason: '$operation: $result');
    return (result['data']! as JsonObject).values.single;
  }

  Future<void> openClosure(String id, String helper) async {
    await sql(
      'UPDATE beacon SET status=${BeaconStatus.reviewOpen.smallintValue} WHERE id=@id',
      {'id': id},
    );
    await sql(
      "INSERT INTO beacon_closure(beacon_id,epoch,status,opened_at,closes_at) VALUES(@id,1,0,now(),now()+interval '6 days')",
      {'id': id},
    );
    await sql(
      'INSERT INTO beacon_closure_member(beacon_id,epoch,user_id,active_at_open) VALUES(@id,1,@peer,true)',
      {'id': id, 'peer': helper},
    );
  }

  Future<String> create({bool draft = false}) async {
    final result = graphqlObject(
      await mutate(
        'beaconCreate',
        'title:"Repair day" description:"Bring tools" draft:$draft',
        '{id}',
      ),
    );
    return result['id']! as String;
  }

  Future<String> deliver(String request, String recipient) async {
    final result = graphqlObject(
      await mutate(
        'beaconForward',
        'id:"$request" recipientIds:["$recipient"] note:"Bring a ladder"',
        '{deliveredRecipientIds}',
      ),
    );
    expect(result['deliveredRecipientIds'], [recipient]);
    return (await sql(
          'SELECT id FROM beacon_forward_edge WHERE beacon_id=@id AND recipient_id=@recipient AND sender_id=@sender',
          {'id': request, 'recipient': recipient, 'sender': id},
        )).single['id']!
        as String;
  }
}

Future<void> main() => McpPgFixture.register('tag free v2', (
  fixture,
) {
  late KnowledgeViewer author;
  late KnowledgeViewer peer;
  setUpAll(
    () => fixture().oauth.query('CREATE EXTENSION IF NOT EXISTS pgmer2'),
  );
  setUp(() async {
    final actors = LifecycleActors();
    author = await actors(fixture(), 'Alex');
    peer = await actors(fixture(), 'Dina');
    await author.people.voteFor(author.id, peer.id);
    await author.people.voteFor(peer.id, author.id);
  });

  test(
    'introspection omits retired roots, arguments, input members, result fields and types',
    () async {
      final schema = graphqlObject(
        await author.graph('__schema', '''
      __schema {
        queryType { fields(includeDeprecated:true) { name } }
        mutationType { fields(includeDeprecated:true) { name args { name } } }
        types { name fields(includeDeprecated:true) { name } inputFields { name } }
      }'''),
      );
      final exposed = <String>[];
      Map<String, JsonObject> named(Object? fields) => {
        for (final row in jsonRows(fields)) row['name']! as String: row,
      };
      final queries = named((schema['queryType']! as JsonObject)['fields']);
      final mutations = named(
        (schema['mutationType']! as JsonObject)['fields'],
      );
      expect(
        queries.keys,
        containsAll([
          'invitePromptStates',
          'inviteSeedPromptState',
          'personFriendContextBatch',
          'forwardCandidateContext',
          'beaconHierarchyCapabilities',
        ]),
      );
      exposed
        ..addAll(queries.keys.where(retiredQueries.contains))
        ..addAll(mutations.keys.where(retiredMutations.contains));
      for (final op in {
        ...requestWrites,
        ...retiredArguments.keys,
        'phantomCreateBatch',
        'inviteSeedPromptSkip',
      }) {
        expect(mutations, contains(op));
        final args = named(mutations[op]!['args']);
        expect(args, isNotEmpty, reason: op);
        final retired = requestWrites.contains(op)
            ? categories
            : retiredArguments[op] ?? const <String>{};
        exposed.addAll(args.keys.where(retired.contains).map((a) => '$op($a)'));
      }
      final types = named(schema['types']);
      for (final MapEntry(key: type, value: removed)
          in retiredMembers.entries) {
        final matches = types.keys.where((name) => bareName(name) == type);
        expect(matches, isNotEmpty, reason: type);
        for (final name in matches) {
          final row = types[name]!;
          final fields = named(
            row[type.endsWith('Input') ? 'inputFields' : 'fields'],
          );
          expect(fields, isNotEmpty, reason: name);
          exposed.addAll(
            fields.keys.where(removed.contains).map((f) => '$name.$f'),
          );
        }
      }
      exposed.addAll(
        types.keys.where((name) => retiredTypes.contains(bareName(name))),
      );
      expect(exposed, isEmpty);
    },
  );

  test(
    'custom type registration exposes no evidence, routing or band types',
    () {
      final names = customTypes
          .map((type) => type.name)
          .whereType<String>()
          .map(bareName);
      expect(names, contains('Beacon'));
      expect(names.where(retiredTypes.contains), isEmpty);
    },
  );

  for (final name in retiredQueries) {
    test('Query rejects $name as an unknown field', () async {
      final user = peer.id;
      final request = await author.create();
      final suffix = switch (name) {
        'myPrivateLabelsForUser' => '(subjectUserId:"$user")',
        'personCapabilityCues' => '(subjectUserId:"$user"){privateLabels}',
        'personTopCapabilitiesBatch' =>
          '(subjectUserIds:["$user"]){subjectId slugs}',
        'subjectiveTags' => '(targetId:"$user"){tagSlug}',
        'tagExplanation' => '(targetId:"$user" slug:"pets")',
        'capabilityTagEvidence' => '(targetId:"$user" slug:"pets"){nextCursor}',
        'myRoutingTags' => '',
        'forwardContext' => '(beaconId:"$request"){userId}',
        'forwardReasonsByBeacon' => '(id:"$request"){senderId slugs}',
        'phantomCapabilityLabels' =>
          '(phantomId:"${await author.mutate('phantomCreate', 'name:"Robin"')}")',
        _ => throw StateError(name),
      };
      _denied(
        await author.post('query { $name$suffix }'),
        message: _unknown('Query', name),
      );
    });
  }

  for (final name in retiredMutations) {
    test('Mutation rejects $name without touching labels or evidence', () async {
      final user = peer.id;
      await seedDirectInvite(fixture(), author.id, user);
      final request = await author.create();
      if (name == 'closureSaveAcknowledgements') {
        await author.openClosure(request, user);
      }
      final args = switch (name) {
        'capabilityPrivateLabelSet' ||
        'capabilitySetViewerVisible' => 'subjectUserId:"$user" slugs:["pets"]',
        'revokeAcknowledgement' =>
          'beaconId:"$request" subjectId:"$user" slug:"pets"',
        'setRoutingMute' => 'slug:"pets" muted:true',
        'seedRoutingAttestation' => 'subjectId:"$user" slugs:["pets"]',
        'closureSaveAcknowledgements' =>
          'beaconId:"$request" expectedEpoch:1 helperId:"$user" slugs:["pets"]',
        'phantomCapabilityLabelsSet' =>
          'phantomId:"${await author.mutate('phantomCreate', 'name:"Robin"')}" slugs:["pets"]',
        _ => throw StateError(name),
      };
      final before = await author.snapshot(_legacyTables);
      final result = await author.post('mutation { $name($args) }');
      expect(
        _changed(before, await author.snapshot(_legacyTables)),
        isEmpty,
        reason: '$name changed stored rows',
      );
      _denied(result, message: _unknown('Mutation', name));
    });
  }

  for (final op in requestWrites) {
    test(
      '$op rejects both category arguments and stores ordinary edits without them',
      () async {
        var key = 'id';
        var extra = '';
        String? edited;
        if (op.startsWith('beaconUpdate')) {
          edited = await author.create(draft: op == 'beaconUpdateDraft');
          await author.sql(
            "UPDATE beacon SET needs='pets',primary_need_slug='pets' WHERE id=@id",
            {'id': edited},
          );
          extra = 'id:"$edited"';
        } else if (op == 'beaconChildCreate') {
          key = 'beaconId';
          extra =
              'clientCommandId:"${generateId('C')}" parentBeaconId:"${await author.create()}"';
        } else if (op == 'beaconBudFromPost') {
          key = 'childBeaconId';
          final post = await FactRoom.create(
            fixture(),
            owner: author.id,
            post: true,
          );
          final root = (await author.sql(
            'SELECT post_root_message_id FROM beacon WHERE id=@id',
            {'id': post.id},
          )).single;
          extra =
              'clientCommandId:"${generateId('C')}" postId:"${post.id}" sourceMessageId:"${root['post_root_message_id']}"';
        }
        const content = 'title:"Meet at noon" description:"In the garden"';
        final violations = <String>[];
        for (final arg in categories) {
          final before = await author.rows('beacon');
          final result = await author.post(
            'mutation { $op($extra $content $arg:"transport") {$key} }',
          );
          if (!equals(before).matches(await author.rows('beacon'), {})) {
            violations.add('$op($arg) wrote a beacon');
          }
          try {
            _denied(result, message: 'Unknown argument "$arg" on field "$op".');
          } on TestFailure catch (error) {
            violations.add('$arg: $error');
          }
        }
        final value = graphqlObject(
          await author.mutate(op, '$extra $content', '{$key}'),
        );
        final id = value[key]! as String;
        if (edited != null) expect(id, edited);
        final row = (await author.sql(
          'SELECT title,description,needs,primary_need_slug FROM beacon WHERE id=@id',
          {'id': id},
        )).single;
        expect(row['title'], 'Meet at noon');
        expect(row['description'], 'In the garden');
        if (edited != null) {
          expect(row['needs'], 'pets');
          expect(row['primary_need_slug'], 'pets');
        }
        expect(violations, isEmpty);
      },
    );
  }

  test(
    'contact import refuses capabilities inside client row variables before creating any contact',
    () async {
      // GraphQL §3.10, Input Object coercion: an unknown key in a variable
      // is a request error, before any row of the batch can be applied.
      const operation = 'PhantomCreateBatch';
      final key = generateId('C');
      JsonObject variables({required bool legacy}) => {
        'keepContacts': true,
        'clientOpId': key,
        'rows': [
          {'name': 'Robin'},
          {
            'name': 'River',
            if (legacy) 'capabilities': ['pets'],
          },
        ],
      };
      final before = await author.snapshot([
        'phantom',
        'phantom_capability_label',
      ]);
      final response = await author.clientResponse(
        operation,
        variables(legacy: true),
      );
      expect(
        _changed(before, await author.snapshot(before.keys)),
        isEmpty,
        reason: '$response',
      );
      _denied(response);
      final result = graphqlObject(
        await author.client(operation, variables(legacy: false)),
      );
      expect(
        jsonRows(result['created']).map((row) => row['rowIndex']),
        unorderedEquals([0, 1]),
      );
      expect(result['refused'], isEmpty);
    },
  );

  _otherInputs(() => author, () => peer);
  _results(() => author, () => peer);
}, lastInclusiveVersion: '0436');

typedef _Viewer = KnowledgeViewer Function();

void _otherInputs(_Viewer owner, _Viewer other) {
  for (final (op, arg) in [
    for (final entry in retiredArguments.entries)
      for (final arg in entry.value) (entry.key, arg),
    ('phantomCreateBatch', 'capabilities'),
  ]) {
    test('$op refuses $arg before writing but accepts the ordinary call', () async {
      final author = owner();
      final peer = other();
      final caller = op == 'beaconOfferHelp' ? peer : author;
      final request = await author.create();
      final recipient = peer.id;
      final edge = op == 'beaconForwardUpdate'
          ? await author.deliver(request, recipient)
          : '';
      if (op == 'inviteSeedPromptAnswer') {
        await seedDirectInvite(author.mcp, author.id, recipient);
      }
      final input = switch (arg) {
        'recipientReasons' => '[{recipientId:"$recipient" slugs:["pets"]}]',
        'recipientBandProvenance' =>
          '[{recipientId:"$recipient" tier:"top" isExploration:false}]',
        _ => '["pets"]',
      };
      String call(String old) => switch (op) {
        'beaconOfferHelp' => '$op(id:"$request" message:"Count me in" $old)',
        'beaconForward' =>
          '$op(id:"$request" recipientIds:["$recipient"] note:"Bring a ladder" $old){deliveredRecipientIds}',
        'beaconForwardUpdate' => '$op(id:"$edge" note:"Revised" $old)',
        'phantomCreate' => '$op(name:"River" $old)',
        'phantomCreateBatch' =>
          '$op(rows:[{name:"River" $old}]){created{rowIndex} refused{rowIndex}}',
        'inviteSeedPromptAnswer' => '$op(subjectId:"$recipient" $old)',
        _ => throw StateError(op),
      };
      const tables = [
        ..._legacyTables,
        'beacon_help_offer',
        'beacon_forward_edge',
        'phantom',
        'attributed_statement',
      ];
      final before = await caller.snapshot(tables);
      final denied = await caller.post('mutation { ${call('$arg:$input')} }');
      final after = await caller.snapshot(tables);
      expect(
        _changed(before, after),
        isEmpty,
        reason: '$op accepted $arg: $denied',
      );
      _denied(denied);
      final value = await caller.mcp.graphqlSuccess(
        caller.jwt,
        'mutation { ${call('')} }',
        op,
      );
      switch (op) {
        case 'beaconForward':
          expect((value! as JsonObject)['deliveredRecipientIds'], [recipient]);
        case 'phantomCreate':
          expect(
            value,
            isA<String>().having((v) => v, 'contact id', isNotEmpty),
          );
        case 'phantomCreateBatch':
          final batch = value! as JsonObject;
          expect(batch['created'], hasLength(1));
          expect(batch['refused'], isEmpty);
        default:
          expect(value, isTrue);
      }
      if (op == 'beaconForward' || op == 'beaconForwardUpdate') {
        expect(
          (await author.sql(
            'SELECT note FROM beacon_forward_edge WHERE beacon_id=@id AND recipient_id=@recipient',
            {'id': request, 'recipient': recipient},
          )).single['note'],
          edge.isEmpty ? 'Bring a ladder' : 'Revised',
        );
      } else if (op == 'beaconOfferHelp') {
        expect(
          (await author.sql(
            'SELECT message FROM beacon_help_offer WHERE beacon_id=@id AND user_id=@recipient',
            {'id': request, 'recipient': recipient},
          )).single['message'],
          'Count me in',
        );
      } else if (op.startsWith('phantomCreate')) {
        expect(
          await author.sql(
            "SELECT id FROM phantom WHERE owner_id=@id AND display_name='River'",
            {'id': author.id},
          ),
          hasLength(1),
        );
      } else {
        expect(
          (graphqlObject(
            await author.client('InviteSeedPromptState', {
              'subjectId': recipient,
            }),
          ))['state'],
          'answered',
        );
      }
    });
  }
}

void _results(_Viewer owner, _Viewer other) {
  for (final type in retiredMembers.keys.where(
    (name) => !name.endsWith('Input'),
  )) {
    test(
      '$type retains ordinary data but rejects retired selections',
      () async {
        final author = owner();
        final peer = other();
        final id = await author.create();
        final ids = {'id': id, 'peer': peer.id};
        final (field, args, kept, expected) = switch (type) {
          'Beacon' => (
            'beaconUpdate',
            'id:"$id" title:"Repair day" description:"Bring tools"',
            'id',
            id,
          ),
          'BeaconHierarchySummary' => (
            'beaconChildPreview',
            'beaconId:"$id"',
            'title',
            'Repair day',
          ),
          'ConstellationRequest' => (
            'constellationFieldRequests',
            'ids:["$id"] participatedOnly:false showClosed:true',
            'title',
            'Repair day',
          ),
          'BeaconParticipantRow' => (
            'BeaconParticipantList',
            'beaconId:"$id"',
            'roleLabel',
            'Driver',
          ),
          'HelpOfferWithCoordinationRow' => (
            'helpOffersWithCoordination',
            'id:"$id"',
            'message',
            'On my way',
          ),
          'ClosureMember' => (
            'closureState',
            'beaconId:"$id"',
            'offerText',
            'On my way',
          ),
          'InviteSeedPromptState' => (
            'inviteSeedPromptState',
            'subjectId:"${peer.id}"',
            'state',
            'answered',
          ),
          _ => throw StateError(type),
        };
        if (kept == 'state') {
          await seedDirectInvite(author.mcp, author.id, peer.id);
          final before = await author.snapshot([
            'person_capability_event',
            'attributed_statement',
          ]);
          final single = {'subjectId': peer.id};
          final batch = {
            'subjectIds': [peer.id],
          };
          final pending = {
            'inviterUserId': author.id,
            'inviteeUserId': peer.id,
            'state': 'pending',
          };
          expect(await author.client('InvitePromptStates', batch), [pending]);
          expect(await author.client('InviteSeedPromptState', single), pending);
          expect(await author.client('InviteSeedPromptAnswer', single), isTrue);
          expect(await author.client('InviteSeedPromptState', single), {
            ...pending,
            'state': 'answered',
          });
          final guest = await LifecycleActors()(author.mcp, 'Chris');
          await seedDirectInvite(author.mcp, author.id, guest.id);
          final another = {'subjectId': guest.id};
          expect(await author.client('InviteSeedPromptSkip', another), isTrue);
          expect(
            (graphqlObject(
              await author.client('InviteSeedPromptState', another),
            ))['state'],
            'skipped',
          );
          expect(await author.snapshot(before.keys), before);
        } else if (type == 'BeaconHierarchySummary') {
          final capabilities = graphqlObject(
            await author.client('BeaconHierarchyCapabilities', {
              'beaconId': id,
            }),
          );
          expect(capabilities['canListChildren'], isTrue);
          expect(capabilities['canCreateChild'], isTrue);
        } else if (['roleLabel', 'message', 'offerText'].contains(kept)) {
          await author.sql(
            '''
          INSERT INTO beacon_help_offer(beacon_id,user_id,status,help_type,message,role_label)
          VALUES(@id,@peer,0,'["pets"]','On my way','Driver')''',
            ids,
          );
          if (kept == 'roleLabel') {
            await author.sql(
              '''
          INSERT INTO beacon_participant(id,beacon_id,user_id,role,status,room_access,offer_note)
            VALUES(@participant,@id,@peer,2,3,3,'On my way')''',
              {...ids, 'participant': generateId('P')},
            );
          } else if (kept == 'offerText') {
            await author.openClosure(id, peer.id);
          }
        }
        String selection(String name) =>
            type == 'ClosureMember' ? 'members { $name }' : name;
        final kind = type == 'Beacon' ? 'mutation' : 'query';
        String document(String name) =>
            '$kind { $field($args) { ${selection(name)} } }';
        final viewer = type == 'ConstellationRequest' ? peer : author;
        if (type == 'ConstellationRequest') {
          await author.sql(
            'UPDATE beacon SET is_discoverable=true WHERE id=@id',
            {'id': id},
          );
          await viewer.sees(author.id);
        }
        final value = await viewer.mcp.graphqlSuccess(
          viewer.jwt,
          document(kept),
          field,
        );
        final result = type == 'ClosureMember'
            ? (value! as JsonObject)['members']
            : value;
        final rows = result is List
            ? jsonRows(result)
            : [result! as JsonObject];
        expect(
          rows.map((row) => row[kept]),
          contains(expected),
        );
        // Hasura adds a prefix in the stitched SDL. Validation reports the
        // concrete name on the direct V2 endpoint, not the stitched name.
        final schema = graphqlObject(
          await viewer.graph('__schema', '__schema { types { name } }'),
        );
        final servedType = jsonRows(schema['types'])
            .map((row) => row['name']! as String)
            .singleWhere((name) => bareName(name) == type);
        final responses = {
          for (final name in retiredMembers[type]!)
            name: await viewer.post(document(name)),
        };
        for (final MapEntry(key: name, value: body) in responses.entries) {
          _denied(body, message: _unknown(servedType, name));
        }
      },
    );
  }

  test(
    'attention keeps visible forward notes and distinct senders without reason metadata',
    () async {
      final sender = owner();
      final viewer = other();
      final id = await sender.create();
      final edge = await sender.deliver(id, viewer.id);
      // Both forwardReasonsByBeacon and attention_provenance_data read
      // positive source_type=1 events. Tie this historical reason to the
      // actual delivered edge rather than just the sender/recipient pair.
      final evidence = await sender.sql(
        '''
          INSERT INTO person_capability_event (
          id, observer_user_id, subject_user_id, beacon_id, forward_edge_id,
          tag_slug, source_type, is_negative
        ) SELECT @event, sender_id, recipient_id, beacon_id, id, 'pets', 1, false
          FROM beacon_forward_edge WHERE id=@edge
          RETURNING forward_edge_id, tag_slug''',
        {'event': generateId('CE'), 'edge': edge},
      );
      expect(evidence.single, {'forward_edge_id': edge, 'tag_slug': 'pets'});
      final blocked = await LifecycleActors()(sender.mcp, 'Blocked');
      for (final user in [sender, viewer]) {
        await sender.people.voteFor(user.id, blocked.id);
        await sender.people.voteFor(blocked.id, user.id);
      }
      await blocked.deliver(id, viewer.id);
      await viewer.sql(
        'UPDATE inbox_item SET status=1 WHERE user_id=@viewer AND beacon_id=@id',
        {'viewer': viewer.id, 'id': id},
      );
      final friends = jsonRows(
        await sender.client('PersonFriendContextBatch', {
          'subjectUserIds': [viewer.id],
        }),
      );
      expect(friends.single['subjectId'], viewer.id);
      expect(friends.single['activeForwardsToCount'], 1);
      final candidate = graphqlObject(
        await sender.client('ForwardCandidateContextFetch', {
          'candidateId': viewer.id,
          'context': '',
        }),
      );
      expect(candidate['status'], isNotEmpty);
      expect(candidate['status'], isNot('unavailable'));
      expect(candidate['candidate_joined_at'], isNotNull);
      Future<JsonObject> groupedForward() async {
        final feed = graphqlObject(
          await viewer.graph(
            'attentionFeed',
            '''
          attentionFeed(view:"all",surface:"activity") {
            page { items { beaconId provenanceJson } }
          }''',
          ),
        );
        final items = jsonRows((feed['page']! as JsonObject)['items']);
        final matches = items
            .where(
              (row) => row['beaconId'] == id && row['provenanceJson'] != null,
            )
            .map(
              (row) =>
                  jsonDecode(row['provenanceJson']! as String) as JsonObject,
            )
            .where((p) => p.containsKey('senders'));
        expect(matches, isNotEmpty);
        return matches.first;
      }

      final both = await groupedForward();
      expect(
        jsonRows(both['senders']).map((row) => row['id']),
        unorderedEquals([sender.id, blocked.id]),
      );
      expect(both['totalDistinctSenders'], 2);
      await viewer.sql(
        'INSERT INTO user_block(blocker_id,blocked_id,origin_id) VALUES(@viewer,@blocked,@blocked)',
        {'viewer': viewer.id, 'blocked': blocked.id},
      );
      final provenance = await groupedForward();
      expect(provenance['totalDistinctSenders'], 1);
      final visible = jsonRows(provenance['senders']).single;
      final latest = provenance['latestNoteForward']! as JsonObject;
      expect(visible['id'], sender.id);
      expect(latest['senderId'], sender.id);
      expect(latest['forwardId'], edge);
      for (final row in [visible, latest]) {
        expect(row['displayName'], 'Alex');
        expect(row['notePreview'], 'Bring a ladder');
      }
      for (final payload in [provenance, both]) {
        expect(jsonEncode(payload), isNot(contains('"reasonSlugs":')));
      }
    },
  );
}
