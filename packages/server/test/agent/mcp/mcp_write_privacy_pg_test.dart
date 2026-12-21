@Tags(['pg', 'repo-files'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/agent_operation_repository.dart';
import 'package:tentura_server/domain/port/agent_operation_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../activity/agent_activity_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart' show personGetTool;
import 'mcp_phantom_lifecycle_fixture.dart';

const _noteDelete = 'tentura_person_note_delete';
const _photoDelete = 'tentura_person_photo_delete';

Future<void> main() => McpPgFixture.register('write_privacy', (fixture) {
  final actor = LifecycleActors();
  late KnowledgeViewer owner;
  setUp(() async {
    owner = await actor(fixture(), 'Organizer');
  });

  test('confirming an invitation cannot substitute for trust.write', () async {
    // The default grant has tentura.read and people.write only.
    final guest = await actor(fixture(), 'Guest');
    final code = (await owner.appInvite())['id']! as String;
    final before = await guest.snapshot([
      'vote_user',
      'user_trust_edge',
    ]);
    final response = await _confirmedCall(guest, invitationAccept, 'join', {
      'id': code,
    });
    expect(
      await guest.snapshot(before.keys),
      before,
      reason: 'people.write alone must not connect either account',
    );
    if (response.statusCode == 403) {
      expectMcpScopeDenial(response, 'trust.write');
    } else {
      // An implementation can also accept without connecting the accounts.
      final result = requireResult(response);
      expect(result['isError'], isNot(true));
      expect(result['structuredContent'], containsPair('id', code));
      await _expectAccepted(guest, code);
    }
  });

  test(
    'creating and replaying an invitation keeps its usable code out of the audit',
    () async {
      const args = {'addressee_name': 'Bicycle helper'};
      final created = await owner.apply(invitationCreate, 'prepare', args);
      final code = created['id']! as String;
      await _expectRedacted(owner, invitationCreate, code);
      final replay = await owner.apply(invitationCreate, 'prepare', args);
      expect(replay['id'], code);
      expect(jsonRows((await owner.read(invitationsList))['invitations']), [
        containsPair('id', code),
      ]);
      await _expectRedacted(owner, invitationCreate, code);
    },
  );

  for (final tool in [invitationUpdate, invitationDelete, invitationAccept]) {
    test(
      '$tool replays the invitation ID without storing the code in activity',
      () async {
        final caller = tool == invitationAccept
            ? await actor(fixture(), 'Guest', allScopes: true)
            : owner;
        final code = (await owner.appInvite())['id']! as String;
        final args = {
          'id': code,
          if (tool == invitationUpdate) 'addressee_name': 'New helper',
        };
        for (var attempt = 0; attempt < 2; attempt++) {
          expect((await caller.apply(tool, 'edit', args))['id'], code);
        }
        if (tool == invitationAccept) await _expectAccepted(caller, code);
        await _expectRedacted(caller, tool, code);
      },
    );
  }

  for (final tool in [_noteDelete, _photoDelete]) {
    test(
      '$tool refuses unrelated and missing accounts alike without recording a target',
      () async {
        final stranger = await owner.people.createUser('Unrelated neighbour');
        final missing = generateId('U');
        final replies = <http.Response>[];
        for (final (op, id) in [('one', stranger), ('two', missing)]) {
          final args = {'person_id': id};
          expect(
            refusal(await owner.call(personGetTool, args))['code'],
            'person_unavailable',
          );
          replies.add(await _confirmedCall(owner, tool, op, args));
        }
        final page = await fixture().activity(
          owner.jwt,
          owner.grant,
          names: true,
        );
        expect(
          _targetNames(page, tool, stranger),
          isEmpty,
          reason: 'A refused delete must not produce an activity effect',
        );
        expect(
          page['items'],
          isEmpty,
          reason: 'Neither delete has a visible target',
        );
        final denied = replies.map(refusal).toList();
        expect(denied.first['code'], 'person_unavailable');
        expect(denied.last['code'], denied.first['code']);
        final audit = await fixture().storedActivity(owner.grant);
        for (final id in [stranger, missing]) {
          expect(audit, isNot(contains(contains(id))));
        }
      },
    );

    test('past $tool entries cannot identify an unrelated account', () async {
      final stranger = await owner.people.createUser('Unrelated neighbour');
      final peer = await _visiblePeer(owner);
      await _recordLegacyDelete(owner, tool, 'visible', peer);
      await _recordLegacyDelete(owner, tool, 'unrelated', stranger);
      final page = await fixture().activity(
        owner.jwt,
        owner.grant,
        names: true,
      );
      expect(_targetNames(page, tool, peer), contains('Neighbour'));
      expect(
        _targetNames(page, tool, stranger),
        allOf(isNotEmpty, everyElement(isNull)),
      );
    });

    test(
      '$tool preserves an existing private record after the person leaves my Field',
      () async {
        final peer = await _visiblePeer(owner);
        final photo = tool == _photoDelete;
        final table = photo ? 'person_private_avatar' : 'person_note';
        if (photo) {
          await _addPhoto(owner, peer);
        } else {
          await owner.update(peer, 'remember', {'note': 'Shares seeds'});
          expect(
            (await owner.person(peer))['note'],
            readText('Shares seeds', by: 'self'),
          );
        }
        await _loseVisibility(owner, peer);
        final before = await owner.rows(table);
        expect(before, isNotEmpty);
        final response = await _confirmedCall(owner, tool, 'forget', {
          'person_id': peer,
        });
        expect(await owner.rows(table), before);
        expect(refusal(response)['code'], 'person_unavailable');
      },
    );
  }

  test(
    'a visible person without a private photo has nothing to delete',
    () async {
      final peer = await _visiblePeer(owner);
      expect((await owner.person(peer))['hasPrivateAvatar'], isFalse);
      final absent = await _confirmedCall(owner, _photoDelete, 'no-photo', {
        'person_id': peer,
      });
      final missing = await _confirmedCall(owner, _photoDelete, 'no-person', {
        'person_id': generateId('U'),
      });
      expect(refusal(absent)['code'], refusal(missing)['code']);
      final page = await fixture().activity(owner.jwt, owner.grant);
      expect(page['items'], isEmpty);
    },
  );

  test(
    'a fresh delete of an absent note is not a second successful deletion',
    () async {
      final peer = await _visiblePeer(owner);
      await owner.update(peer, 'remember', {'note': 'Repairs bikes'});
      final args = {'person_id': peer};
      await owner.write(_noteDelete, 'erase', args, destructive: true);
      expect((await owner.person(peer))['note'], isNull);
      expect(
        (await owner.apply(_noteDelete, 'erase', args))['person_id'],
        peer,
      );
      await owner.denied(_noteDelete, 'erase-again', args);
      final page = await fixture().activity(owner.jwt, owner.grant);
      expect(
        jsonRows(page['items']).map((item) => item['operationId']),
        unorderedEquals(['remember', 'erase']),
      );
    },
  );

  for (final tool in [_noteDelete, _photoDelete]) {
    test(
      '$tool removes the visible record and activity hides its name after visibility ends',
      () async {
        final peer = await _visiblePeer(owner);
        if (tool == _photoDelete) {
          await _addPhoto(owner, peer);
        } else {
          await owner.privateMutation(
            'mutation { personNoteUpsert(subjectUserId: "$peer", body: "Repairs bikes") }',
            'personNoteUpsert',
          );
        }
        final result = await owner.write(tool, 'erase', {
          'person_id': peer,
        }, destructive: true);
        expect(result['person_id'], peer);
        final person = await owner.person(peer);
        if (tool == _photoDelete) {
          expect(person['hasPrivateAvatar'], isFalse);
          expect(
            await owner.sql(
              'SELECT object_key FROM public.person_private_avatar '
              'WHERE owner_id = @owner AND subject_user_id = @peer',
              {'owner': owner.id, 'peer': peer},
            ),
            isEmpty,
          );
        } else {
          expect(person['note'], isNull);
        }
        Future<List<Object?>> names() async {
          final page = await fixture().activity(
            owner.jwt,
            owner.grant,
            names: true,
          );
          expect(
            jsonRows(page['items']),
            contains(
              allOf(
                containsPair('operationId', 'erase'),
                containsPair('tool', tool),
              ),
            ),
          );
          return _targetNames(page, tool, peer);
        }

        expect(await names(), contains('Neighbour'));
        await _loseVisibility(owner, peer);
        expect(await names(), allOf(isNotEmpty, everyElement(isNull)));
      },
    );
  }
});

// Older clients could record a successful delete for an arbitrary ID. Seed
// that result via the operation writer, independently of today's MCP checks.
Future<void> _recordLegacyDelete(
  KnowledgeViewer owner,
  String tool,
  String op,
  String person,
) async {
  final operations = AgentOperationRepository(getIt<TenturaDb>());
  final key = AgentOperationKey(
    grantId: owner.grant,
    tool: tool,
    operationId: op,
  );
  final args = {'person_id': person};
  final claim = await operations.claim(key, args);
  expect(claim, isA<AgentOperationAcquired>());
  await operations.complete(
    key,
    (claim as AgentOperationAcquired).fence,
    AgentOperationResult(args),
  );
}

Future<void> _addPhoto(KnowledgeViewer owner, String peer) async {
  await owner.people.ownerWrite(
    owner.id,
    '''
INSERT INTO public.person_private_avatar (owner_id, subject_user_id, object_key, blurhash, width, height)
VALUES (@owner, @id, @key, 'blurhash', 100, 100)
''',
    {'owner': owner.id, 'id': peer, 'key': 'private/$peer.webp'},
  );
  expect((await owner.person(peer))['hasPrivateAvatar'], isTrue);
}

List<Object?> _targetNames(JsonObject page, String tool, String person) => [
  for (final item in jsonRows(page['items']))
    if (item['tool'] == tool)
      for (final effect in jsonRows(item['effects']))
        if (effect['entityId'] == person) effect['name'],
];

Future<void> _expectAccepted(KnowledgeViewer guest, String code) async {
  expect(
    await guest.sql(
      'SELECT invited_id FROM public.invitation WHERE id = @id AND accepted_at IS NOT NULL',
      {'id': code},
    ),
    [containsPair('invited_id', guest.id)],
  );
}

// Keep the raw response so a scope challenge can be distinguished from an
// MCP error, including when a vulnerable grant proceeds past confirmation.
Future<http.Response> _confirmedCall(
  KnowledgeViewer actor,
  String tool,
  String op,
  JsonObject args,
) async {
  final input = {'operation_id': op, ...args};
  final response = await actor.call(tool, input);
  if (response.statusCode != 200) return response;
  if (requireResult(response)['structuredContent'] case {
    'code': 'confirmation_required',
  }) {
    return actor.call(tool, {...input, 'confirm': true});
  }
  return response;
}

Future<void> _expectRedacted(
  KnowledgeViewer actor,
  String tool,
  String code,
) async {
  await actor.mcp.onlyOperation(actor.jwt, actor.grant, tool);
  final audit = await actor.mcp.storedActivity(actor.grant);
  expect(audit, isNotEmpty);
  expect(
    audit.any((row) => row.contains(code)),
    isFalse,
    reason: '$tool persisted the invitation bearer code',
  );
}

Future<String> _visiblePeer(KnowledgeViewer owner) async {
  final peer = await owner.people.createUser('Neighbour');
  await owner.people.voteFor(owner.id, peer);
  return peer;
}

Future<void> _loseVisibility(KnowledgeViewer owner, String peer) async {
  await owner.sql(
    'DELETE FROM public.vote_user WHERE subject = @owner AND object = @peer',
    {'owner': owner.id, 'peer': peer},
  );
  expect(
    refusal(await owner.call(personGetTool, {'person_id': peer}))['code'],
    'person_unavailable',
  );
}
