@Tags(['pg'])
library;

import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';

import '../../support/field_arrange_pg_fixture.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import '../discussion/mcp_discussion_pg_fixture.dart';
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../requests/mcp_admission_pg_fixture.dart';
import '../requests/mcp_request_closure_pg_fixture.dart';
import '../requests/mcp_request_pg_fixture.dart';
import '../requests/mcp_share_pg_fixture.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'agent_activity_pg_fixture.dart';

const _arrange = 'tentura_field_arrange';
const _pin = 'tentura_field_pin';
const _unpin = 'tentura_field_unpin';
const _tags = 'tentura_tags_apply';
const _share = 'tentura_request_share';
const _remove = 'tentura_person_remove';
const _delete = 'tentura_discussion_delete';

// Each scenario performs the actual MCP write. Keep its postcondition with
// the setup so the log matrix and the individual undo tests use identical data.
typedef _Action = ({RequestPgFixture writer, Future<void> Function() verify});

const _handles = {
  _arrange: 'restores the original anchors and magnets over later manual moves',
  _pin: 'restores the layout without the new person pin',
  _unpin: 'restores the person pin at its original coordinates',
  _tags: 'restores the person’s exact previous tag memberships',
  draftTool: 'deletes the newly created draft Request',
  _share:
      'cancels the forward, revokes pre-approval and restores the grant count',
  connectTool: 'disconnects the new trust edge',
};
const _irreversible = [
  _remove,
  declineTool,
  removeTool,
  closeTool,
  _delete,
  blockTool,
];

Future<void> main() => registerGrantTests('activity_undo', (fixture) {
  test(
    'only arrange, pin, unpin, tags, draft, share with pre-approval and connect offer undo',
    () async {
      final api = fixture();
      final jwt = await api.humanJwt();
      final actions = {
        for (final tool in [..._handles.keys, ..._irreversible])
          tool: await _perform(api, tool),
      };
      final undoable = <String>[];
      for (final entry in actions.entries) {
        final writer = entry.value.writer;
        final owner = writer.owner == grantOwner
            ? jwt
            : await api.humanJwt(user: writer.owner);
        final row = await api.onlyOperation(owner, writer.grant.id, entry.key);
        expect(row['undoable'], isA<bool>());
        if (row['undoable'] == true) undoable.add(row['tool']! as String);
      }
      expect(undoable, unorderedEquals(_handles.keys));
    },
  );

  for (final entry in _handles.entries) {
    group(entry.key, () {
      test('undo ${entry.value}', () async {
        final api = fixture();
        await _expectUndo(api, entry.key);
      });
    });
  }

  group('Undo affects only assistant changes', () {
    group(connectTool, () => _connectUndoTests(fixture));
    group(_share, () => _placeholderUndoTests(fixture));
  });

  for (final tool in _irreversible) {
    test(
      '$tool has no undo and refusal preserves the action and its history',
      () async {
        final api = fixture();
        final action = await _perform(api, tool);
        final jwt = await api.humanJwt();
        final before = await api.storedActivity(action.writer.grant.id);
        expect(before, isNotEmpty);
        final row = await api.onlyOperation(jwt, action.writer.grant.id, tool);
        expect(row['undoable'], isFalse);
        await api.expectMutationRefused(
          jwt,
          undoMutation(row['id']! as String),
        );
        expect(await api.storedActivity(action.writer.grant.id), before);
        await action.verify();
        // A missing mutation or blanket denial must not count as a refusal.
        await _expectUndo(api, draftTool);
      },
    );
  }
});

void _connectUndoTests(McpPgFixture Function() fixture) {
  late TrustPeoplePgFixture trust;
  late String person;
  late String jwt;

  setUp(() async {
    trust = TrustPeoplePgFixture(fixture(), grantOwner);
    person = await trust.createPerson();
    jwt = await fixture().humanJwt();
    expect(await trust.vote(person), isNull);
  });

  Future<void> ownerVotes(int amount) async {
    await getIt<UserTrustEdgeCase>().setUserVote(
      subjectUserId: grantOwner,
      objectUserId: person,
      amount: amount,
      confirmTrustLoss: amount == 0,
    );
    expect(await trust.vote(person), amount);
  }

  Future<JsonObject> connect() async {
    final writer = await fixture().writerFor([readScope, trustScope]);
    await trust.makeVisible([person]);
    expectApplied(
      await writer.call(connectTool, 'connect-peer', {'person_id': person}),
    );
    expect(await trust.vote(person), 1);
    return fixture().onlyOperation(jwt, writer.grant.id, connectTool);
  }

  test('an existing connection has no undo and cannot be removed', () async {
    await ownerVotes(1);
    final row = await connect();
    final response = await fixture().graphqlBody(
      jwt,
      undoMutation(row['id']! as String),
    );
    expect(
      {'undoable': row['undoable'], 'vote': await trust.vote(person)},
      {'undoable': false, 'vote': 1},
    );
    expectMutationRefusedBody(response);
  });

  test('undo preserves a connection the owner re-established', () async {
    final row = await connect();
    expect(row['undoable'], isTrue);
    await ownerVotes(0);
    await ownerVotes(1);

    // Use the id from before the manual changes, as a stale client would.
    final response = await fixture().graphqlBody(
      jwt,
      undoMutation(row['id']! as String),
    );
    if (response['errors'] == null) {
      expect(response['data'], containsPair('agentOperationUndo', true));
    } else {
      expectMutationRefusedBody(response);
    }
    expect(await trust.vote(person), 1);
  });
}

void _placeholderUndoTests(McpPgFixture Function() fixture) {
  late ForwardShare share;
  late String phantom;
  late RequestPgFixture writer;
  late String pendingId;

  setUp(() async {
    share = await ForwardShare.create(fixture());
    phantom = await share.phantom();
  });

  Future<JsonObject> pendingForward() async {
    final rows = await fixture().oauth.query(
      '''
SELECT * FROM public.phantom_pending_forward
WHERE beacon_id = @request AND sender_id = @owner AND phantom_id = @phantom
''',
      {'request': share.id, 'owner': grantOwner, 'phantom': phantom},
    );
    expect(rows, hasLength(1));
    return rows.single.toColumnMap();
  }

  Future<String> send({String? user, bool preapprove = false}) async {
    writer = await shareWriter(fixture(), admissionScope: preapprove);
    final result = expectApplied(
      await writer.call(_share, 'share-desk', {
        'request_id': share.id,
        'recipients': [if (user != null) user, phantom],
        if (preapprove) 'preapprove': true,
      }),
    );
    final output = result['structuredContent']! as JsonObject;
    final invite = jsonRows(output['pending']).single;
    expect(invite['phantom_id'], phantom);
    final pending = await pendingForward();
    pendingId = pending['id']! as String;
    expect(pending['state'], 'pending');
    expect(pending['preapproved_at'], preapprove ? isA<DateTime>() : isNull);
    expect(pending['preapproval_revoked_at'], isNull);
    return Uri.parse(invite['invite_link']! as String).pathSegments.last;
  }

  Future<JsonObject> signUp(String code) async {
    final account = await getIt<CredentialAuthCase>().resolveOrCreate(
      type: CredentialType.emailOtp,
      identifier: 'join-$code@example.test',
      displayName: 'New helper',
      inviteId: code,
    );
    expect(account.isNewAccount, isTrue);
    await getIt<PhantomMergeCase>().runDue(
      leaseOwner: 'invite-delivery',
      clock: DateTime.timestamp,
    );
    final delivered = await pendingForward();
    expect(delivered['id'], pendingId);
    expect(delivered['state'], 'delivered');
    expect(delivered['recipient_id'], account.accountId);
    final edge = await share.edge(account.accountId);
    expect(delivered['forward_edge_id'], edge['id']);
    expect(edge['cancelled_at'], isNull);
    return edge;
  }

  Future<void> undo() async {
    Future<JsonObject> operation() => fixture().onlyOperation(
      share.authorJwt,
      writer.grant.id,
      _share,
    );
    final before = await operation();
    expect(before['undoable'], isTrue);
    await fixture().expectMutationSuccess(
      share.authorJwt,
      undoMutation(before['id']! as String),
      'agentOperationUndo',
    );
    final after = await operation();
    expect(after['id'], before['id']);
    expect(after['undoable'], isFalse);
  }

  Future<void> expectEdge(JsonObject before, {required bool cancelled}) async {
    final after = await share.edge(before['recipient_id']! as String);
    expect(after['id'], before['id']);
    expect(after['cancelled_at'], cancelled ? isA<DateTime>() : isNull);
  }

  test('undo after signup cancels the delivered forward', () async {
    final delivered = await signUp(await send());
    await undo();
    await expectEdge(delivered, cancelled: true);
  });

  test('undo before signup lapses the pending forward as cancelled', () async {
    await send();
    await undo();
    final after = await pendingForward();
    expect(after['id'], pendingId);
    expect(after['state'], 'lapsed');
    expect(after['lapse_reason'], PhantomForwardLapsed.cancelledByOwner.reason);
  });

  test('undo cancels both direct and signup deliveries in one share', () async {
    final user = await share.recipient();
    final code = await send(user: user);
    final direct = await share.edge(user);
    expect(direct['cancelled_at'], isNull);
    final delivered = await signUp(code);
    await undo();
    await expectEdge(direct, cancelled: true);
    await expectEdge(delivered, cancelled: true);
  });

  test('undo spares manual forwards before and after signup', () async {
    final first = await share.recipient();
    await share.forward(first);
    final earlier = await share.edge(first);
    final delivered = await signUp(await send());
    final last = await share.recipient();
    await share.forward(last);
    final later = await share.edge(last);

    await undo();
    await expectEdge(delivered, cancelled: true);
    await expectEdge(earlier, cancelled: false);
    await expectEdge(later, cancelled: false);
  });

  test('undo revokes only pre-approval on a manual pending forward', () async {
    final link = await fixture().graphqlSuccess(share.authorJwt, '''
mutation {
  beaconForwardToPhantom(beaconId: "${share.id}", phantomId: "$phantom")
}
''', 'beaconForwardToPhantom');
    expect(link, startsWith('/invite/'));
    final original = await pendingForward();
    expect(original['state'], 'pending');
    expect(original['preapproved_at'], isNull);

    await send(preapprove: true);
    expect(pendingId, original['id']);
    await undo();
    final after = await pendingForward();
    expect(after['id'], original['id']);
    expect(after['state'], 'pending');
    expect(after['lapse_reason'], isNull);
    expect(after['preapproval_revoked_at'], isA<DateTime>());
  });
}

Future<void> _expectUndo(McpPgFixture api, String tool) async {
  final action = await _perform(api, tool);
  final jwt = await api.humanJwt(user: action.writer.owner);
  final row = await api.onlyOperation(jwt, action.writer.grant.id, tool);
  expect(row['undone'], isFalse);
  expect(row['undoable'], isTrue);
  await api.expectMutationSuccess(
    jwt,
    undoMutation(row['id']! as String),
    'agentOperationUndo',
  );
  await action.verify();
  final after = await api.onlyOperation(jwt, action.writer.grant.id, tool);
  expect(after['id'], row['id']);
  expect(after['undone'], isTrue);
  expect(after['undoable'], isFalse);
}

Future<_Action> _perform(McpPgFixture api, String tool) async {
  final people = PeopleReadPgFixture(api);
  switch (tool) {
    case _arrange:
      return _arrangeField(api);
    case _pin:
    case _unpin:
      return _changePin(api, tool);
    case _tags:
      return _applyTags(api);
    case draftTool:
      final writer = await api.writerFor(requestScopes);
      final id = await writer.createDraft();
      return (
        writer: writer,
        verify: () => writer.expectDraftDeleted(id),
      );
    case _share:
      return _preapproveShare(api);
    case connectTool:
    case blockTool:
      final writer = await api.writerFor([readScope, trustScope]);
      final trust = TrustPeoplePgFixture(api, grantOwner);
      final person = await trust.createPerson();
      // This undo exercises the normal path, not sole-support consent.
      if (tool == connectTool) {
        await people.voteFor(await trust.createPerson(), person);
      }
      await trust.makeVisible([person]);
      final args = {'person_id': person};
      if (tool == connectTool) {
        expect(await trust.vote(person), isNull);
        expectApplied(await writer.call(tool, 'connect-peer', args));
        expect(await trust.vote(person), 1);
        return (
          writer: writer,
          verify: () async {
            expect(await trust.vote(person), anyOf(isNull, 0));
          },
        );
      }
      await _confirm(writer, tool, args);
      expect(await trust.isBlocked(person), isTrue);
      return _preserve(writer, trust.snapshot);
    case _remove:
      final writer = await api.writerFor(['people.write']);
      final person = await people.createPhantom(grantOwner, 'Garden neighbour');
      Future<List<Object?>> owners() async => [
        for (final row in await api.oauth.query(
          'SELECT owner_id FROM public.phantom WHERE id = @id',
          {'id': person},
        ))
          row.single,
      ];
      expect(await owners(), [grantOwner]);
      await _confirm(writer, tool, {'person_id': person});
      expect(await owners(), isEmpty);
      return _preserve(writer, owners);
    case declineTool:
    case removeTool:
      final offer = await AdmissionOffer.create(
        api,
        admitted: tool == removeTool,
      );
      final before = await offer.decisions();
      await _confirm(offer.data, tool, {
        ...offer.args,
        'reason': 'Timing changed',
      });
      expect(await offer.decisions(), hasLength(before.length + 1));
      expect(await offer.isAdmitted(), isFalse);
      return _preserve(offer.data, offer.snapshot);
    case closeTool:
      final writer = await api.writerFor(requestScopes);
      final id = await writer.seed(published: true);
      await _confirm(writer, tool, {'request_id': id});
      expect(
        (await writer.row(id))['status'],
        BeaconStatus.cancelled.smallintValue,
      );
      return _preserve(writer, () => writer.row(id));
    case _delete:
      final writer = await api.writerFor([
        'discussions.read',
        'discussions.write',
      ]);
      final author = await people.createUser('Organizer');
      final request = await people.createRequest(author, 'Move a desk');
      final room = DiscussionPgFixture(writer, author, request);
      await room.admitCaller();
      final id = await room.humanMessage('I can drive.');
      expect(await room.messages(), [containsPair('id', id)]);
      await _confirm(writer, tool, {'request_id': request, 'message_id': id});
      expect(await room.messages(), isEmpty);
      return _preserve(writer, room.messages);
    default:
      throw ArgumentError.value(tool);
  }
}

Future<void> _confirm(
  RequestPgFixture writer,
  String tool,
  JsonObject args,
) async {
  final id = expectConfirmationRequired(
    await writer.call(tool, 'decision', args),
  );
  expectApplied(await writer.call(tool, id, args, confirm: true));
}

Future<_Action> _preserve(
  RequestPgFixture writer,
  Future<Object> Function() read,
) async {
  final afterWrite = await read();
  return (
    writer: writer,
    verify: () async {
      expect(await read(), afterWrite);
    },
  );
}

Future<_Action> _changePin(McpPgFixture api, String tool) async {
  final field = FieldArrangeFixture();
  await field.reset(api);
  final writer = await api.writerFor([
    readScope,
    'field.write',
  ], owner: field.owner);
  final token = writer.grant.token;
  final person = await field.peer();
  final neighbour = await field.peer();
  final wasPinned = tool == _unpin;
  await field.pin({
    neighbour: (x: 4, y: -3),
    if (wasPinned) person: (x: -21, y: 17),
  });

  Future<void> expectLayout({required bool pinned, required bool moved}) async {
    final page = readToolOutput(
      await callPeopleReadTool(api, token, fieldGetTool),
    );
    final nodes = jsonRows(page['nodes']);
    final target = nodes.singleWhere((node) => node['id'] == person);
    expect(target, containsPair('pinned', pinned));
    expect(target, containsPair('xUnits', pinned ? -21 : null));
    expect(target, containsPair('yUnits', pinned ? 17 : null));
    final other = nodes.singleWhere((node) => node['id'] == neighbour);
    expect(other, containsPair('xUnits', moved ? 9 : 4));
    expect(other, containsPair('yUnits', moved ? 8 : -3));
  }

  await expectLayout(pinned: wasPinned, moved: false);
  final preview = expectApplied(
    await callPeopleReadTool(api, token, tool, {
      'ids': [person],
      if (!wasPinned)
        'positions': {
          person: {'xUnits': -21, 'yUnits': 17},
        },
    }),
  );
  final plan = preview['structuredContent']! as JsonObject;
  final applied = expectApplied(
    await writer.call(tool, 'change-pin', {
      'preview_token': plan['preview_token'],
    }),
  );
  expect(applied['structuredContent'], containsPair('snapshot_id', isNotEmpty));
  // Restoring the recorded snapshot must do more than reverse the target pin.
  await field.pin({neighbour: (x: 9, y: 8)});
  await expectLayout(pinned: !wasPinned, moved: true);
  return (
    writer: writer,
    verify: () => expectLayout(pinned: wasPinned, moved: false),
  );
}

Future<_Action> _arrangeField(McpPgFixture api) async {
  final field = FieldArrangeFixture();
  await field.reset(api);
  final writer = await api.writerFor(['field.write'], owner: field.owner);
  final tag = await field.circle(3);
  await field.circle(2);
  final person = field.tags[tag]!.first;
  await field.pin({person: (x: -21, y: 17)});
  await field.magnet(tag, (x: 4, y: -3));

  Future<List<JsonObject>> layout() async => [
    for (final row in await api.oauth.query(
      '''
SELECT target_id AS id, x_units, y_units FROM public.constellation_anchor
WHERE viewer_id = @owner AND tombstone_at IS NULL
UNION ALL
SELECT tag_id AS id, x_units, y_units FROM public.constellation_tag_magnet
WHERE viewer_id = @owner ORDER BY id
''',
      {'owner': field.owner},
    ))
      row.toColumnMap(),
  ];
  final original = await layout();
  expect(original.map((row) => row['id']), containsAll([person, tag]));
  final preview =
      expectApplied(
            await callPeopleReadTool(api, writer.grant.token, _arrange, {
              'mode': 'by_tags',
              'scope': 'all',
              'groups': [
                for (final id in field.tags.keys) {'tagId': id},
              ],
            }),
          )['structuredContent']!
          as JsonObject;
  expectApplied(
    await writer.call(_arrange, 'arrange-circles', {
      'preview_token': preview['preview_token'],
    }),
  );
  final arranged = await layout();
  expect(arranged, isNot(equals(original)));
  await field.pin({person: (x: 10, y: 14)});
  await field.magnet(tag, (x: -15, y: 8));
  final manual = await layout();
  expect(
    manual,
    containsAll([
      {'id': person, 'x_units': 10, 'y_units': 14},
      {'id': tag, 'x_units': -15, 'y_units': 8},
    ]),
  );
  return (
    writer: writer,
    verify: () async {
      expect(await layout(), original);
    },
  );
}

Future<_Action> _applyTags(McpPgFixture api) async {
  final owner = await api.createUser();
  final writer = await api.writerFor(['people.write'], owner: owner);
  final people = PeopleReadPgFixture(api);
  final person = await people.createUser('Neighbour');
  final old = await people.createTag(owner, 'Neighbours', order: 10);
  final keep = await people.createTag(owner, 'Friends', order: 11);
  final added = await people.createTag(owner, 'Gardeners', order: 12);
  await people.tagUser(owner, old, person);
  await people.tagUser(owner, keep, person);
  Future<List<Object?>> tags() async => [
    for (final row in await api.oauth.query(
      'SELECT tag_id FROM public.person_tag_member WHERE owner_id = @owner AND person_id = @person ORDER BY tag_id',
      {'owner': owner, 'person': person},
    ))
      row.single,
  ];
  final original = await tags();
  expect(original, unorderedEquals([old, keep]));
  expectApplied(
    await writer.call(_tags, 'change-circles', {
      'tags': [
        for (final (tag, op) in [(old, 'remove'), (added, 'add')])
          {
            'id': tag,
            'ops': [
              {'personId': person, 'op': op, 'source': 0},
            ],
          },
      ],
    }),
  );
  expect(await tags(), unorderedEquals([added, keep]));
  return (
    writer: writer,
    verify: () async {
      expect(await tags(), original);
    },
  );
}

Future<_Action> _preapproveShare(McpPgFixture api) async {
  final share = await ForwardShare.create(api);
  final writer = await shareWriter(api, admissionScope: true);
  final recipient = await share.recipient();
  Future<int> count() async {
    final grants = jsonRows(
      await api.graphqlSuccess(
        share.authorJwt,
        '{ myAgentGrants { id preapprovalCount } }',
        'myAgentGrants',
      ),
    );
    final grant = grants.singleWhere((row) => row['id'] == writer.grant.id);
    return grant['preapprovalCount']! as int;
  }

  final before = await count();
  expectApplied(
    await writer.call(_share, 'share-desk', {
      'request_id': share.id,
      'recipients': [recipient],
      'preapprove': true,
    }),
  );
  final edge = await share.edge(recipient);
  expect(edge['cancelled_at'], isNull);
  expect(edge['preapproved_at'], isA<DateTime>());
  expect(edge['preapproval_revoked_at'], isNull);
  expect(await count(), before + 1);
  return (
    writer: writer,
    verify: () async {
      final cancelled = await share.edge(recipient);
      expect(cancelled['id'], edge['id']);
      expect(cancelled['cancelled_at'], isA<DateTime>());
      expect(cancelled['preapproval_revoked_at'], isA<DateTime>());
      expect(await count(), before);
    },
  );
}
