@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/contact_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';

import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('person_get', (fixture) {
  group('Person dossier visibility', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture data;
    late String owner;
    const ownerName = 'Garden owner';

    setUp(() async {
      harness = fixture();
      data = PeopleReadPgFixture(harness);
      owner = await data.createUser(ownerName);
    });

    test(
      'shows my phantom details with a sanitized, attributed note',
      () async {
        const phantomName = 'Anna K.';
        final person = await data.createPhantom(owner, phantomName);
        final other = await data.createPhantom(owner, 'Boris');
        final tags = [
          await data.createTag(owner, 'Neighbours'),
          await data.createTag(owner, 'Gardeners', order: 1),
        ];
        for (final tag in tags) {
          await data.tagPhantom(owner, tag, person);
        }
        await _addPrivateDetails(data, owner, person);
        await data.invite(owner, person, phantomName);
        final tie = await _createTie(
          owner,
          PersonSubject.user(owner),
          PersonSubject.phantom(person),
        );

        final token = await data.token(owner);
        final primary = await callPeopleReadTool(
          harness,
          token,
          personGetTool,
          {
            'person_id': person,
          },
        );
        final withoutLabels = await callPeopleReadTool(
          harness,
          token,
          personGetTool,
          {
            'person_id': other,
          },
        );
        final dossier = readToolOutput(primary);
        expect(dossier['id'], person);
        expect(dossier['displayName'], readText(phantomName));
        expect(dossier['note'], readText('hi', by: 'self', author: ownerName));
        expect(dossier['tagIds'], unorderedEquals(tags));
        expect(dossier['ties'], [_tie(tie, owner, person)]);
        expect(dossier['hasPrivateAvatar'], isTrue);
        expect(dossier['inviteState'], 'live');

        final bare = readToolOutput(withoutLabels);
        expect(bare['id'], other);
        expect(bare['displayName'], readText('Boris'));
        expect(bare['capabilities'], anyOf(isNull, isEmpty));
      },
    );

    test(
      'shows only name, ties and attribution for a shared phantom',
      () async {
        const peerName = 'Garden neighbour';
        final peer = await data.createUser(peerName);
        final foreign = await data.createPhantom(peer, 'Anna K.');
        final tag = await data.createTag(peer, 'Private to my neighbour');
        await data.tagPhantom(peer, tag, foreign);
        await _addPrivateDetails(data, peer, foreign);
        await data.invite(peer, foreign, 'Anna K.');
        final tie = await _createTie(
          peer,
          PersonSubject.user(peer),
          PersonSubject.phantom(foreign),
        );
        // Populate the same visibility cache used by the shared-map PG tests.
        await harness.oauth.query(
          '''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
''',
          {
            'viewer': owner,
            'peers': TypedValue(Type.textArray, [peer]),
          },
        );
        final field = await getIt<ConstellationFieldCase>().load(
          viewerId: owner,
          context: kConstellationContext,
        );
        expect(
          field.foreignPhantoms.map((entry) => entry.id),
          contains(foreign),
        );
        expect(field.ties.map((entry) => entry.id), contains(tie));

        final token = await data.token(owner);
        final dossier = readToolOutput(
          await callPeopleReadTool(harness, token, personGetTool, {
            'person_id': foreign,
          }),
        );
        expect(
          dossier.keys,
          unorderedEquals(['id', 'displayName', 'ties', 'attribution']),
        );
        expect(dossier['id'], foreign);
        expect(dossier['displayName'], readText('Anna K.'));
        expect(dossier['ties'], [_tie(tie, peer, foreign)]);
        expect(
          dossier['attribution'],
          containsPair('visibleOwners', [
            allOf(
              containsPair('id', peer),
              containsPair('displayName', readText(peerName)),
            ),
          ]),
        );
      },
    );

    test(
      'shows my contact name, shared Requests, ties and vote for a real person',
      () async {
        final peer = await data.createUser('Anna K.');
        await data.voteFor(owner, peer);
        await getIt<ContactCase>().set(
          viewerId: owner,
          subjectId: peer,
          contactName: 'Anna from the garden',
        );
        final phantom = await data.createPhantom(owner, 'Boris');
        final tie = await _createTie(
          owner,
          PersonSubject.phantom(phantom),
          PersonSubject.user(peer),
        );
        final request = await data.createRequest(owner, 'Plant new trees');
        await data.createRequest(owner, 'Private planting plan');
        await harness.oauth.query(
          'INSERT INTO public.beacon_participant '
          '(beacon_id, user_id, role, status, room_access) '
          'VALUES (@request, @peer, 2, 0, 3)',
          {'request': request, 'peer': peer},
        );

        final token = await data.token(owner);
        final dossier = readToolOutput(
          await callPeopleReadTool(harness, token, personGetTool, {
            'person_id': peer,
          }),
        );
        expect(dossier['id'], peer);
        expect(dossier['displayName'], readText('Anna K.'));
        expect(dossier['contactName'], readText('Anna from the garden'));
        expect(dossier['sharedRequests'], [
          allOf(
            containsPair('id', request),
            containsPair('title', readText('Plant new trees')),
          ),
        ]);
        expect(dossier['ties'], [_tie(tie, phantom, peer)]);
        expect(dossier['trustSignals'], containsPair('myVote', 1));
      },
    );
  });
});

Future<void> _addPrivateDetails(
  PeopleReadPgFixture data,
  String owner,
  String phantom,
) async {
  final parameters = {'owner': owner, 'id': phantom};
  await data.ownerWrite(
    owner,
    'INSERT INTO public.person_note (owner_id, subject_phantom_id, body) '
    'VALUES (@owner, @id, @body)',
    {...parameters, 'body': '<b>hi</b>\u0007'},
  );
  await data.ownerWrite(
    owner,
    'INSERT INTO public.person_private_avatar '
    '(owner_id, subject_phantom_id, object_key, blurhash, width, height) '
    "VALUES (@owner, @id, 'private/anna.webp', 'blurhash', 100, 100)",
    parameters,
  );
}

Future<String> _createTie(
  String author,
  PersonSubject from,
  PersonSubject to,
) => getIt<PhantomTieCase>().create(
  author: author,
  from: from,
  to: to,
  kind: PhantomTieKind.knowEachOther,
);

Matcher _tie(String id, String from, String to) => allOf(
  containsPair('id', id),
  containsPair('fromId', from),
  containsPair('toId', to),
  containsPair('kind', PhantomTieKind.knowEachOther.value),
);
