@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/port/witness_window_port.dart';
import 'package:tentura_server/domain/use_case/capability_projection_case.dart';
import 'package:tentura_server/domain/use_case/constellation_field_case.dart';
import 'package:tentura_server/domain/use_case/contact_case.dart';
import 'package:tentura_server/domain/use_case/phantom_tie_case.dart';
import 'package:tentura_server/utils/id.dart';

import 'mcp_knowledge_pg_fixture.dart' show refusal;
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('person_get', (fixture) {
  // People context reads a visible peer's MeritRank scores.
  setUpAll(() => PeopleReadPgFixture(fixture()).installForwardGraph());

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
      'shows my phantom details with a sanitized, attributed note and empty help_tags',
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
        expect(dossier['help_tags'], const <Object?>[]);

        final bare = readToolOutput(withoutLabels);
        expect(bare['id'], other);
        expect(bare['displayName'], readText('Boris'));
        expect(bare['capabilities'], anyOf(isNull, isEmpty));
      },
    );

    test(
      'refuses a visible person’s private entry like an id that does not exist',
      () async {
        const name = 'Anna K.';
        final peer = await data.createUser('Garden neighbour');
        final foreign = await data.createPhantom(peer, name);
        final tag = await data.createTag(peer, 'Private to my neighbour');
        await data.tagPhantom(peer, tag, foreign);
        await _addPrivateDetails(data, peer, foreign);
        await data.invite(peer, foreign, name);
        final tie = await _createTie(
          peer,
          PersonSubject.user(peer),
          PersonSubject.phantom(foreign),
        );
        await _cacheVisibility(harness, owner, peer);
        final field = await getIt<ConstellationFieldCase>().load(
          viewerId: owner,
          context: kConstellationContext,
        );
        expect(field.peers.map((entry) => entry.id), contains(peer));

        final token = await data.token(owner);
        Future<JsonObject> refused(String id) async {
          final response = await callPeopleReadTool(
            harness,
            token,
            personGetTool,
            {'person_id': id},
          );
          for (final secret in [name, tag, tie]) {
            expect(response.body, isNot(contains(secret)));
          }
          return refusal(response);
        }

        final missing = generateId('PH');
        final denied = await refused(foreign);
        expect(denied['code'], 'person_unavailable');
        expect(denied, await refused(missing));

        final context = await callPeopleReadTool(
          harness,
          token,
          'tentura_people_context',
          {
            'person_ids': [foreign, missing, peer],
          },
        );
        expect(readToolOutput(context)['items'], [
          {'id': foreign, 'status': 'unavailable'},
          {'id': missing, 'status': 'unavailable'},
          allOf(containsPair('id', peer), contains('displayName')),
        ]);
        expect(context.body, isNot(contains(name)));

        expect(field.foreignPhantoms, isEmpty);
        expect(field.ties, isEmpty);

        // The same id is a full dossier for the entry's owner. The OAuth fixture
        // reuses one state, so clear the viewer's finished authorization first.
        await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
        final owners = readToolOutput(
          await callPeopleReadTool(
            harness,
            await data.token(peer),
            personGetTool,
            {'person_id': foreign},
          ),
        );
        expect(owners['displayName'], readText(name));
        expect(owners['tagIds'], [tag]);
        expect(owners['ties'], [_tie(tie, peer, foreign)]);
      },
    );

    group('Real person help_tags', () {
      late String peer;
      late String witness;
      late String token;

      setUp(() async {
        peer = await data.createUser('Garden helper');
        witness = await data.createUser('Garden witness');
        // One-way trust puts the person on the map without granting mutual
        // visibility. Only the visible cases add the cached peer below.
        await data.voteFor(owner, peer);
        await _seedHelpEvidence(harness, owner, peer, witness);
        token = await data.token(owner);
      });

      Future<JsonObject> dossier() async => readToolOutput(
        await callPeopleReadTool(harness, token, personGetTool, {
          'person_id': peer,
        }),
      );

      Future<List<TagProjection>> profile() =>
          getIt<CapabilityProjectionCase>().subjectiveTags(
            actorId: owner,
            targetId: peer,
          );

      test('are empty for a map contact outside mutual visibility', () async {
        final person = await dossier();
        expect(person['id'], peer);
        expect(await profile(), isEmpty);
        expect(person['help_tags'], const <Object?>[]);
      });

      group('with mutual visibility', () {
        setUp(() => _cacheVisibility(harness, owner, peer));

        test(
          'match profile order across four tiers with explanations but no observer IDs',
          () async {
            const explanations = {
              'ownOutcome': 'own_experience',
              'networkOutcome': 'network_results',
              'ownRouting': 'you_forwarded',
              'networkSeed': 'network_picked',
            };
            final projected = await profile();
            expect(
              projected.map((tag) => tag.tier.name),
              orderedEquals(explanations.keys),
            );
            final person = await dossier();
            final tags = jsonRows(person['help_tags']);
            expect(
              tags.map((tag) => (tag['tag'], tag['tier'])),
              orderedEquals(
                projected.map((tag) => (tag.tagSlug, tag.tier.name)),
              ),
            );
            for (final tag in tags) {
              expect(tag.keys, unorderedEquals(['tag', 'tier', 'explanation']));
              expect(tag['explanation'], explanations[tag['tier']]);
            }
            for (final observer in [owner, witness]) {
              expect(jsonEncode(tags), isNot(contains(observer)));
            }
          },
        );

        test('stop being available when the viewer blocks the person', () async {
          final before = jsonRows((await dossier())['help_tags']);
          expect(before, hasLength(4));
          await harness.oauth.query(
            'INSERT INTO public.user_block (blocker_id, blocked_id, origin_id) '
            'VALUES (@owner, @peer, @owner)',
            {'owner': owner, 'peer': peer},
          );
          final response = await callPeopleReadTool(
            harness,
            token,
            personGetTool,
            {
              'person_id': peer,
            },
          );
          final body = jsonDecode(response.body) as JsonObject;
          final result = body['result'] as JsonObject?;
          if (body['error'] != null || result?['isError'] == true) {
            expect(response.body, contains('Person is unavailable'));
            for (final tag in before) {
              expect(response.body, isNot(contains(tag['tag']! as String)));
            }
          } else {
            expect(readToolOutput(response)['help_tags'], const <Object?>[]);
          }
        });

        test(
          'omit a tag removed by the viewer despite network evidence',
          () async {
            expect(
              (await profile()).map((tag) => tag.tagSlug),
              contains('pets'),
            );
            await harness.oauth.query(
              '''
INSERT INTO public.person_capability_event
  (id, observer_user_id, subject_user_id, tag_slug, source_type, is_negative)
VALUES (@id, @owner, @peer, 'pets', 0, true)
''',
              {'id': generateId('CE'), 'owner': owner, 'peer': peer},
            );
            final tags = jsonRows((await dossier())['help_tags']);
            expect(tags.map((tag) => tag['tag']), [
              'transport',
              'tools',
              'storage',
            ]);
          },
        );

        for (final (muted, tier, remaining) in [
          ('pets', 'networkOutcome', 'storage'),
          ('storage', 'networkSeed', 'pets'),
        ]) {
          test('a subject mute hides only the muted $tier tag', () async {
            expect(
              (await profile()).map((tag) => (tag.tagSlug, tag.tier.name)),
              contains((muted, tier)),
            );
            await harness.oauth.query(
              'INSERT INTO public.capability_routing_mute (user_id, tag_slug) '
              'VALUES (@peer, @slug)',
              {'peer': peer, 'slug': muted},
            );
            final tags = jsonRows((await dossier())['help_tags']);
            expect(
              tags.map((tag) => tag['tag']),
              unorderedEquals([
                'transport',
                'tools',
                remaining,
              ]),
            );
          });
        }
      });
    });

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

Future<void> _cacheVisibility(
  McpPgFixture harness,
  String viewer,
  String peer,
) => harness.oauth.query(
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
    'viewer': viewer,
    'peers': TypedValue(Type.textArray, [peer]),
  },
);

Future<void> _seedHelpEvidence(
  McpPgFixture harness,
  String viewer,
  String peer,
  String witness,
) async {
  await harness.oauth.query(
    '''
INSERT INTO public.person_capability_event
  (id, observer_user_id, subject_user_id, tag_slug, source_type)
VALUES (@outcome, @viewer, @peer, 'transport', 3),
       (@forward, @viewer, @peer, 'tools', 1)
''',
    {
      'outcome': generateId('CE'),
      'forward': generateId('CE'),
      'viewer': viewer,
      'peer': peer,
    },
  );
  // One admitted witness, with both channels for pets and only a seed for
  // storage. Muting pets must not let it fall back to the seed tier.
  await getIt<WitnessWindowPort>().storeWindow(
    egoId: viewer,
    normalizedContext: '',
    weights: [WitnessWeight(witnessUserId: witness, m: 1, admitted: true)],
  );
  await harness.oauth.query(
    '''
INSERT INTO public.capability_evidence_edge
  (observer_user_id, subject_user_id, tag_slug, s_out, s_seed)
VALUES (@witness, @peer, 'pets', 2, 1),
       (@witness, @peer, 'storage', 0, 1)
''',
    {'witness': witness, 'peer': peer},
  );
}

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
