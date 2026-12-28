@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import '../agent/mcp/mcp_capability_outward_pg_test.dart' show seedDirectInvite;
import '../agent/mcp/mcp_knowledge_pg_fixture.dart'
    show privateLabels, setPrivateLabels;
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../support/deny_direct_grants.dart';

const _unknown = 'unknown_capability';
const _history = [
  'phantom_capability_label',
  'person_capability_event',
  'capability_evidence_edge',
  'attributed_statement',
];
const _personal = [
  'user_contact',
  'person_note',
  'person_tag',
  'person_tag_member',
  'phantom_tag_member',
  'phantom',
  'user_trust_edge',
];
const _invitations = [
  'invitation',
  'invite_genealogy',
  'invite_seed_prompt_state',
];
const _phantomSet = 'phantomCapabilityLabelsSet';
const _answer = 'inviteSeedPromptAnswer';
const _seed = 'seedRoutingAttestation';
const _seedTool = 'tentura_seed_routing_attestation';
const _visible = 'tentura_capability_set_viewer_visible';
const _promptFields = '{ inviterUserId inviteeUserId state slugs }';

Future<void> main() => McpPgFixture.register('private label retirement', (
  fixture,
) {
  final actor = LifecycleActors();
  late KnowledgeViewer owner;
  late String tag;
  setUp(() async {
    owner = await actor(fixture(), 'Owner', allScopes: true);
    tag = await owner.people.createTag(owner.id, 'Neighbours');
  });

  Future<String> create(String name, [String? slug]) async =>
      (await owner.mutate(
            'phantomCreate',
            'name:"$name" note:"Nearby" tagIds:["$tag"] '
                '${slug == null ? '' : 'capabilities:["$slug"]'}',
          ))!
          as String;

  Future<String> oldContact() async {
    final id = await create('Garden helper');
    await owner.people.ownerWrite(
      owner.id,
      '''
INSERT INTO phantom_capability_label(owner_id,phantom_id,tag_slug)
VALUES (@owner,@id,'transport')''',
      {'owner': owner.id, 'id': id},
    );
    return id;
  }

  Future<void> oldEvent(String id) async {
    await owner.sql(
      '''
INSERT INTO person_capability_event(id,observer_user_id,subject_user_id,source_type,tag_slug)
VALUES (@event,@owner,@id,0,'transport')''',
      {'event': 'legacy-$id', 'owner': owner.id, 'id': id},
    );
    await owner.sql(
      "INSERT INTO capability_evidence_edge(observer_user_id,subject_user_id,tag_slug,s_seed) VALUES (@owner,@id,'transport',1)",
      {'owner': owner.id, 'id': id},
    );
  }

  Future<String> peer() async {
    final id = await owner.people.createUser('Neighbour');
    await owner.people.voteFor(owner.id, id);
    return id;
  }

  Future<void> checkContact(String name, String id) async {
    expect(
      await owner.sql(
        '''
SELECT p.id,n.body,t.tag_id FROM phantom p
LEFT JOIN person_note n ON n.subject_phantom_id=p.id AND n.owner_id=p.owner_id
LEFT JOIN phantom_tag_member t ON t.phantom_id=p.id AND t.owner_id=p.owner_id AND t.tag_id=@tag
WHERE p.owner_id=@owner AND p.display_name=@name''',
        {'owner': owner.id, 'name': name, 'tag': tag},
      ),
      [
        {'id': id, 'body': 'Nearby', 'tag_id': tag},
      ],
    );
  }

  for (final slug in ['pets', _unknown]) {
    test(
      'phantomCreate keeps the name, note and personal tag but discards $slug',
      () async {
        final before = await owner.snapshot(_history);
        final id = await create('Single', slug);
        expect(id, isNot(slug));
        await checkContact('Single', id);
        expect(await owner.snapshot(_history), before);
      },
    );
    for (final op in ['phantomCreateBatch', 'tentura_people_add']) {
      test(
        '$op retries return the original contacts once without storing $slug',
        () async {
          final before = await owner.snapshot(_history);
          const names = ['Garden helper', 'Book club'];
          Future<JsonObject> send() async {
            if (op == 'tentura_people_add') {
              return owner.apply(op, 'import-contacts', {
                'rows': [
                  for (final name in names)
                    {
                      'name': name,
                      'note': 'Nearby',
                      'tagIds': [tag],
                      'capabilities': [slug],
                    },
                ],
              });
            }
            final rows = [
              for (final name in names)
                '{name:"$name" note:"Nearby" tagIds:["$tag"] capabilities:["$slug"]}',
            ];
            return (await owner.mutate(
                  op,
                  'clientOpId:"import-contacts" rows:$rows',
                  '{ created { rowIndex id } existing { rowIndex } refused { rowIndex } }',
                ))!
                as JsonObject;
          }

          final first = await send();
          expect(await send(), first);
          expect(jsonEncode(first), isNot(contains(jsonEncode(slug))));
          expect(first['refused'], isEmpty);
          expect(first['existing'], isEmpty);
          final created = jsonRows(first['created']);
          expect(created, hasLength(names.length));
          for (final (index, name) in names.indexed) {
            final row = created.singleWhere(
              (r) => (r['rowIndex'] ?? r['row_index']) == index,
            );
            await checkContact(name, row['id']! as String);
          }
          expect(await owner.snapshot(_history), before);
        },
      );
    }
  }

  for (final slug in ['pets', '', _unknown]) {
    final slugs = [if (slug.isNotEmpty) slug];
    for (final op in [_phantomSet, updatePerson]) {
      test(
        '$op ignores $slugs without replacing existing contact labels',
        () async {
          final id = await oldContact();
          final before = await owner.snapshot(_history);
          if (op == _phantomSet) {
            expect(
              await owner.mutate(
                op,
                'phantomId:"$id" slugs:${jsonEncode(slugs)}',
              ),
              isTrue,
            );
          } else {
            await owner.update(id, 'note-edit', {
              'note': 'New note',
              'capabilities': slugs,
            });
            expect(
              await owner.sql(
                'SELECT body FROM person_note WHERE subject_phantom_id=@id',
                {'id': id},
              ),
              [
                {'body': 'New note'},
              ],
            );
          }
          expect(await owner.snapshot(_history), before);
        },
      );
    }
    for (final op in [
      'capabilityPrivateLabelSet',
      'capabilitySetViewerVisible',
      setPrivateLabels,
      _visible,
    ]) {
      test(
        '$op accepts $slugs without editing history, evidence or personal details',
        () async {
          final id = await peer();
          await owner.update(id, 'personal', {
            'contact_name': 'My neighbour',
            'note': 'Nearby',
          });
          await owner.people.tagUser(owner.id, tag, id);
          await oldEvent(id);
          final before = await owner.snapshot([..._history, ..._personal]);
          for (final table in [
            'user_contact',
            'person_note',
            'person_tag_member',
            'person_capability_event',
            'capability_evidence_edge',
          ]) {
            expect(before[table], isNotEmpty, reason: table);
          }
          if (op.startsWith('tentura_')) {
            await owner.apply(op, 'labels', {'person_id': id, 'slugs': slugs});
          } else {
            expect(
              await owner.mutate(
                op,
                'subjectUserId:"$id" slugs:${jsonEncode(slugs)}',
              ),
              isTrue,
            );
          }
          expect(await owner.snapshot(before.keys), before);
        },
      );
    }
  }

  test(
    'a confirmed claim carries personal details but no labels and remains reversible after two worker runs',
    () async {
      final id = await oldContact();
      final user = await actor(fixture(), 'Neighbour');
      await owner.people.voteFor(owner.id, user.id);
      await owner.sees(user.id);
      final before = await owner.snapshot(_history);
      final proposal = await owner.proposeThroughApp(id, user);
      expect(
        await user.mutate(
          'phantomLinkProposalAnswer',
          'id:"$proposal" confirm:true',
        ),
        isTrue,
      );
      final worker = getIt<PhantomMergeCase>();
      for (final hour in [1, 2]) {
        final now = DateTime.now().toUtc().add(Duration(hours: hour));
        await worker.runDue(leaseOwner: 'claim-$hour', clock: () => now);
      }
      final job = (await owner.sql(
        '''
SELECT j.state,m.undo::text FROM phantom_merge_label_job j
JOIN phantom_merge m ON m.id=j.merge_id
WHERE m.phantom_id=@id AND m.user_id=@user''',
        {'id': id, 'user': user.id},
      )).single;
      expect(job['state'], 'done');
      expect(
        await owner.sql(
          '''
SELECT c.contact_name,t.tag_id FROM user_contact c JOIN person_tag_member t
ON t.owner_id=c.viewer_id AND t.person_id=c.subject_id
WHERE c.viewer_id=@owner AND c.subject_id=@user''',
          {'owner': owner.id, 'user': user.id},
        ),
        [
          {'contact_name': 'Garden helper', 'tag_id': tag},
        ],
      );
      expect(
        await owner.graph(
          'personNote',
          'personNote(subjectUserId:"${user.id}"){body}',
        ),
        [
          {'body': 'Nearby'},
        ],
      );
      final linked = await owner.snapshot(_history);
      expect(await owner.mutate('phantomUnmerge', 'phantomId:"$id"'), isTrue);
      await checkContact('Garden helper', id);
      expect(
        jsonDecode(job['undo']! as String),
        isNot(contains('copiedLabels')),
      );
      expect(linked, before);
      expect(await owner.snapshot(_history), before);
    },
  );

  Future<void> checkPrompt(String id, String state) async {
    final expected = {
      'inviterUserId': owner.id,
      'inviteeUserId': id,
      'state': state,
      'slugs': <String>[],
    };
    expect(
      await owner.graph(
        'inviteSeedPromptState',
        'inviteSeedPromptState(subjectId:"$id") $_promptFields',
      ),
      expected,
    );
    expect(
      await owner.graph(
        'invitePromptStates',
        'invitePromptStates(subjectIds:["$id"]) $_promptFields',
      ),
      [expected],
    );
    expect(
      (await owner.read(promptStates, {
        'subject_ids': [id],
      }))['prompts'],
      [expected],
    );
  }

  Future<void> action(String op, String id, String slug) async {
    if (op.startsWith('tentura_')) {
      await owner.apply(op, 'prompt-$op', {
        (op == _seedTool ? 'person_id' : 'subject_id'): id,
        if (op != promptSkip) 'slugs': [slug],
      });
    } else {
      expect(
        await owner.mutate(
          op,
          'subjectId:"$id" ${op == 'inviteSeedPromptSkip' ? '' : 'slugs:["$slug"]'}',
        ),
        isTrue,
      );
    }
  }

  test(
    'joining via invitation opens a pending prompt that can be answered without publishing labels',
    () async {
      final invite = await owner.appInvite();
      final before = await owner.snapshot(_history);
      final join = await getIt<CredentialAuthCase>().resolveOrCreate(
        type: CredentialType.emailOtp,
        identifier: 'join@example.test',
        displayName: 'New neighbour',
        inviteId: invite['id']! as String,
      );
      expect(join.isNewAccount, isTrue);
      await checkPrompt(join.accountId, 'pending');
      expect(await owner.snapshot(_history), before);
      await action(_answer, join.accountId, 'pets');
      await checkPrompt(join.accountId, 'answered');
      expect(await owner.snapshot(_history), before);
    },
  );

  for (final op in [_answer, promptAnswer, _seed, _seedTool]) {
    final answer = op == _answer || op == promptAnswer;
    for (final slug in ['pets', _unknown]) {
      test(
        '$op ignores $slug and ${answer ? 'answers' : 'allows skipping'} a pending prompt without evidence',
        () async {
          final id = await peer();
          await seedDirectInvite(fixture(), owner.id, id);
          await checkPrompt(id, 'pending');
          final before = await owner.snapshot([
            ..._history,
            'invite_genealogy',
            'user_trust_edge',
          ]);
          await action(op, id, slug);
          await checkPrompt(id, answer ? 'answered' : 'pending');
          expect(await owner.snapshot(before.keys), before);
          if (!answer) {
            await action(
              op == _seed ? 'inviteSeedPromptSkip' : promptSkip,
              id,
              slug,
            );
            await checkPrompt(id, 'skipped');
            expect(await owner.snapshot(before.keys), before);
          }
        },
      );
    }
  }

  for (final skip in ['inviteSeedPromptSkip', promptSkip]) {
    test(
      '$skip skips without erasing or exposing a pre-existing inviter label',
      () async {
        final id = await peer();
        await seedDirectInvite(fixture(), owner.id, id);
        await oldEvent(id);
        final before = await owner.snapshot([
          ..._history,
          'invite_genealogy',
          'user_trust_edge',
        ]);
        await action(skip, id, '');
        expect(await owner.snapshot(before.keys), before);
        await checkPrompt(id, 'skipped');
      },
    );
  }

  test(
    'label reads and person cues hide historical contact and account labels',
    () async {
      final contact = await oldContact();
      final id = await peer();
      await seedDirectInvite(fixture(), owner.id, id);
      await oldEvent(id);
      final before = await owner.snapshot(_history);
      final cues = (await owner.person(id))['capabilityCues']! as JsonObject;
      final graph = await owner.graph(
        'personCapabilityCues',
        'personCapabilityCues(subjectUserId:"$id"){privateLabels}',
      );
      final reads = {
        'phantomCapabilityLabels': await owner.graph(
          'phantomCapabilityLabels',
          'phantomCapabilityLabels(phantomId:"$contact")',
        ),
        'myPrivateLabelsForUser': await owner.graph(
          'myPrivateLabelsForUser',
          'myPrivateLabelsForUser(subjectUserId:"$id")',
        ),
        for (final person in [id, contact])
          '$privateLabels $person': (await owner.read(privateLabels, {
            'person_id': person,
          }))['slugs'],
        'personCapabilityCues': (graph! as JsonObject)['privateLabels'],
        'tentura_person_get': cues['privateLabels'],
        'any manual label': jsonRows(
          cues['viewerVisible'],
        ).where((r) => r['hasManualLabel'] == true).toList(),
        'manual': jsonRows(cues['viewerVisible'])
            .where(
              (r) => r['slug'] == 'transport' && r['hasManualLabel'] == true,
            )
            .toList(),
      };
      expect(reads, {for (final key in reads.keys) key: <String>[]});
      await checkPrompt(id, 'pending');
      expect(await owner.snapshot(_history), before);
    },
  );

  test('an invitation prompt hides previously recorded manual seeds', () async {
    final id = await peer();
    await seedDirectInvite(fixture(), owner.id, id);
    await oldEvent(id);
    final before = await owner.snapshot(_history);
    await checkPrompt(id, 'pending');
    expect(await owner.snapshot(_history), before);
  });

  Future<void> denied(String op, String id) async {
    final phantom = op == _phantomSet;
    final before = await owner.snapshot([
      ..._history,
      ..._personal,
      ..._invitations,
    ]);
    Object? firstRefusal;
    for (final slug in [null, 'pets', _unknown]) {
      final args =
          '${phantom ? 'phantomId' : 'subjectId'}:"$id" ${slug == null ? '' : 'slugs:["$slug"]'}';
      final body = await fixture().graphqlBody(
        owner.jwt,
        'mutation { $op($args) }',
      );
      final error = jsonRows(body['errors']).single;
      firstRefusal ??= error['message'];
      expect(error['message'], firstRefusal);
      expect((body['data'] as JsonObject?)?[op], isNot(true));
      expect(
        error['extensions'],
        containsPair('code', phantom ? '1002' : '1102'),
      );
      for (final value in [id, 'pets', _unknown, 'Hidden neighbour']) {
        expect(jsonEncode(body), isNot(contains(value)));
      }
      expect(await owner.snapshot(before.keys), before);
    }
  }

  test(
    'only an owner may submit ignored contact labels, regardless of slug validity',
    () async {
      final other = await owner.people.createUser('Other');
      await denied(
        _phantomSet,
        await owner.people.createPhantom(other, 'Hidden neighbour'),
      );
      final id = await oldContact();
      final before = await owner.snapshot(_history);
      expect(
        await owner.mutate(_phantomSet, 'phantomId:"$id" slugs:["$_unknown"]'),
        isTrue,
      );
      expect(await owner.snapshot(_history), before);
    },
  );

  for (final blocked in [true, false]) {
    test(
      '${blocked ? 'blocked inviters' : 'non-inviters'} cannot seed or answer even when labels are ignored',
      () async {
        final inviter = blocked
            ? owner.id
            : await owner.people.createUser('Other');
        final id = await owner.people.createUser('Hidden neighbour');
        await seedDirectInvite(fixture(), inviter, id);
        if (blocked) {
          await owner.sql(
            'INSERT INTO user_block(blocker_id,blocked_id,origin_id) VALUES (@id,@owner,@id)',
            {'owner': owner.id, 'id': id},
          );
        }
        await denied(_answer, id);
        await denied(_seed, id);
        final visible = await peer();
        await seedDirectInvite(fixture(), owner.id, visible);
        await action(_answer, visible, _unknown);
        await checkPrompt(visible, 'answered');
      },
    );
  }

  test(
    'private label tool refuses hidden people without revealing them but accepts visible people',
    () async {
      final id = await owner.people.createUser('Hidden neighbour');
      final before = await owner.snapshot([
        ..._history,
        ..._personal,
        ..._invitations,
      ]);
      for (final (index, slugs) in [
        <String>[],
        ['pets'],
        [_unknown],
      ].indexed) {
        final reply = await owner.call(setPrivateLabels, {
          'operation_id': 'hidden-$index',
          'person_id': id,
          'slugs': slugs,
        });
        expect(refusal(reply)['code'], 'person_unavailable');
        for (final value in [id, 'pets', _unknown, 'Hidden neighbour']) {
          expect(reply.body, isNot(contains(value)));
        }
        expect(await owner.snapshot(before.keys), before);
      }
      await owner.apply(setPrivateLabels, 'visible', {
        'person_id': await peer(),
        'slugs': [_unknown],
      });
      expect(await owner.snapshot(_history), {
        for (final key in _history) key: before[key],
      });
    },
  );

  test(
    'neither direct access nor an owner API call can add a label',
    () async {
      await expectNoDirectGrants(fixture().oauth.writer, [
        'phantom_capability_label',
        'person_capability_event',
        'invite_seed_prompt_state',
      ]);
      final before = await owner.snapshot(_history);
      final id = await create('Neighbour');
      expect(
        await owner.mutate(_phantomSet, 'phantomId:"$id" slugs:["pets"]'),
        isTrue,
      );
      expect(await owner.snapshot(_history), before);
    },
  );
});
