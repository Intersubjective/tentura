@Tags(['pg', 'repo-files', 'multi-connection'])
library;

import 'dart:convert';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/task_worker_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../agent/requests/mcp_fact_fixture.dart' show FactRoom;
import '../support/pg_notification_recorder.dart';

const _evidence = [
  'person_capability_event',
  'capability_evidence_edge',
  'capability_evidence_generation',
  'attributed_statement',
  'statement_revision',
];
const _categories = 'needs:"pets,transport" primaryNeedSlug:"pets"';

Future<void> main() => McpPgFixture.register('request_cooperation', (
  fixture,
) {
  late KnowledgeViewer author;
  late KnowledgeViewer helper;
  final actors = LifecycleActors();
  Future<KnowledgeViewer> peer(String name) async {
    final other = await actors(fixture(), name, allScopes: true);
    await author.people.voteFor(author.id, other.id);
    await author.people.voteFor(other.id, author.id);
    return other;
  }

  setUp(() async {
    author = await actors(fixture(), 'Owner', allScopes: true);
    helper = await peer('Helper');
    // The transport fixture resets OAuth grants, not application data.
    await author.sql('TRUNCATE beacon, ${_evidence.join(', ')} CASCADE');
  });

  // Legacy arguments must fail validation before the ordinary write. Repeat
  // the same operation without them to check the retained side effects.
  Future<Object?> write(
    KnowledgeViewer actor,
    String op,
    String args,
    String retired, [
    String selection = '',
  ]) async {
    if (retired.isNotEmpty) {
      final tables = [
        ..._evidence,
        'beacon',
        'beacon_forward_edge',
        'beacon_help_offer',
      ];
      final before = await author.snapshot(tables);
      final reply = await fixture().graphqlBody(
        actor.jwt,
        'mutation { $op($args $retired)$selection }',
      );
      final errors = jsonRows(reply['errors']);
      expect(errors, isNotEmpty);
      for (final error in errors) {
        expect(error['message'], startsWith('Unknown argument '));
      }
      expect(await author.snapshot(tables), before);
    }
    return actor.mutate(op, args, selection);
  }

  Future<String> create({bool tagged = false, bool draft = false}) async {
    final result = graphqlObject(
      await write(
        author,
        'beaconCreate',
        'title:"Garden work" description:"Plant trees" draft:$draft',
        tagged ? _categories : '',
        '{id}',
      ),
    );
    return result['id']! as String;
  }

  Future<List<JsonObject>> forRequest(String id, String query) =>
      author.sql(query, {'id': id});

  Future<String> forward(
    String id, {
    KnowledgeViewer? to,
    String reasons = '',
  }) async {
    final recipient = (to ?? helper).id;
    final result = graphqlObject(
      await write(
        author,
        'beaconForward',
        'id:"$id" recipientIds:["$recipient"] note:"Please look"',
        reasons,
        '{deliveredRecipientIds}',
      ),
    );
    expect(result['deliveredRecipientIds'], [recipient]);
    final edge = (await author.sql(
      '''
SELECT e.id,e.note,i.status FROM beacon_forward_edge e JOIN inbox_item i
ON i.user_id=e.recipient_id AND i.beacon_id=e.beacon_id
WHERE e.beacon_id=@id AND e.recipient_id=@recipient AND e.sender_id=@sender
''',
      {'id': id, 'recipient': recipient, 'sender': author.id},
    )).single;
    expect(edge['note'], 'Please look');
    expect(edge['status'], 0);
    return edge['id']! as String;
  }

  Future<void> offer(
    String id, {
    KnowledgeViewer? by,
    String? type,
    String message = 'Happy to help',
  }) async {
    expect(
      await write(
        by ?? helper,
        'beaconOfferHelp',
        'id:"$id" message:"$message"',
        type == null ? '' : 'helpTypes:["$type"]',
      ),
      isTrue,
    );
  }

  Future<JsonObject> activeOffer(String id) async => (await author.sql(
    '''
SELECT message,help_type,edited_at,status FROM beacon_help_offer
WHERE beacon_id=@id AND user_id=@user AND status=0
''',
    {'id': id, 'user': helper.id},
  )).single;

  Future<void> noEvidence() async {
    expect(await author.snapshot(_evidence), {
      for (final table in _evidence) table: isEmpty,
    });
  }

  test(
    'fork copies the text into a draft without copying stored categories',
    () async {
      final id = await create();
      await forRequest(
        id,
        "UPDATE beacon SET needs='pets',primary_need_slug='pets' WHERE id=@id",
      );
      final result = graphqlObject(
        await author.mutate('beaconFork', 'id:"$id"', '{id}'),
      );
      final draft = result['id']! as String;
      expect(draft, isNot(id));
      expect(
        await forRequest(
          draft,
          'SELECT title,description,published_at,needs,primary_need_slug FROM beacon WHERE id=@id',
        ),
        [
          {
            'title': 'Garden work',
            'description': 'Plant trees',
            'published_at': null,
            'needs': '',
            'primary_need_slug': null,
          },
        ],
      );
      await noEvidence();
    },
  );

  Future<JsonObject> tool(String operation, JsonObject args) async {
    final input = {'operation_id': generateId('O'), ...args};
    final clean = {...input}
      ..remove('needs')
      ..remove('primary_need')
      ..remove('reasons');
    if (clean.length != input.length) {
      final tables = [..._evidence, 'beacon', 'beacon_forward_edge'];
      final before = await author.snapshot(tables);
      expectMcpError(
        await author.callWithApproval(operation, {
          ...input,
          'operation_id': generateId('O'),
        }),
        -32602,
      );
      expect(await author.snapshot(tables), before);
    }
    final result = requireResult(
      await author.callWithApproval(operation, clean),
    );
    expect(result['isError'], isNot(true), reason: operation);
    return result;
  }

  Future<({String source, String key})> creationArgs(String op) async {
    var source = 'clientOpId:"6f1c1c4e-0a53-4a3e-9d5b-0b7d3f2f9a11"';
    var key = 'id';
    if (op != 'beaconCreate') {
      source = 'clientCommandId:"${generateId('C')}"';
      if (op == 'beaconChildCreate') {
        source += ' parentBeaconId:"${await create()}"';
        key = 'beaconId';
      } else {
        final post = await FactRoom.create(
          fixture(),
          owner: author.id,
          post: true,
        );
        final message = (await forRequest(
          post.id,
          'SELECT post_root_message_id FROM beacon WHERE id=@id',
        )).single['post_root_message_id'];
        source += ' postId:"${post.id}" sourceMessageId:"$message"';
        key = 'childBeaconId';
      }
    }
    return (source: source, key: key);
  }

  Future<JsonObject> requestFields(String id) async => (await forRequest(
    id,
    'SELECT title,description,published_at IS NULL AS draft,needs,primary_need_slug FROM beacon WHERE id=@id',
  )).single;

  for (final (op, draft) in [
    ('beaconCreate', false),
    ('beaconCreate', true),
    ('beaconChildCreate', false),
    ('beaconBudFromPost', false),
    ('tentura_request_draft', true),
    ('tentura_request_create_child', true),
    ('tentura_post_create_request', false),
  ]) {
    test(
      '$op creates a ${draft ? 'draft' : 'published Request'} with the supplied text but no categories',
      () async {
        const title = 'Planting day';
        const description = 'Bring a spade';
        final String id;
        if (op.startsWith('tentura_')) {
          final result = await tool(op, {
            'title': title,
            'description': description,
            'needs': ['pets', 'transport'],
            'primary_need': 'pets',
            if (op == 'tentura_request_create_child')
              'parent_request_id': await create(),
            if (op == 'tentura_post_create_request')
              'post_id': (await FactRoom.create(
                fixture(),
                owner: author.id,
                post: true,
              )).id,
          });
          id =
              (result['structuredContent']! as JsonObject)['request_id']!
                  as String;
        } else {
          final (:source, :key) = await creationArgs(op);
          final state = op == 'beaconCreate' ? 'draft:$draft' : '';
          final result = graphqlObject(
            await write(
              author,
              op,
              '$source $state title:"$title" description:"$description"',
              _categories,
              '{$key}',
            ),
          );
          id = result[key]! as String;
        }
        expect(await requestFields(id), {
          'title': title,
          'description': description,
          'draft': draft,
          'needs': '',
          'primary_need_slug': null,
        });
        await noEvidence();
      },
    );
  }

  for (final (op, draft) in [
    ('beaconUpdate', false),
    ('beaconUpdateDraft', true),
    ('tentura_request_draft', true),
    ('tentura_request_edit', false),
  ]) {
    test(
      '$op changes the title without clearing or replacing historical categories',
      () async {
        // Each input starts on its own historical Request, so a destructive
        // empty edit cannot mask a later replacement or omission.
        final actual = <String, JsonObject>{};
        const modes = ['omitted', 'empty', 'transport'];
        for (final mode in modes) {
          final id = await create(draft: draft);
          await forRequest(
            id,
            "UPDATE beacon SET needs='pets',primary_need_slug='pets' WHERE id=@id",
          );
          final title = 'Revised plan $mode';
          if (op.startsWith('tentura_')) {
            await tool(op, {
              'request_id': id,
              'title': title,
              'description': 'Plant trees',
              if (mode == 'empty') 'needs': <String>[],
              if (mode == 'transport') ...{
                'needs': ['transport'],
                'primary_need': 'transport',
              },
            });
          } else {
            final args = switch (mode) {
              'empty' => 'needs:""',
              'transport' => 'needs:"transport" primaryNeedSlug:"transport"',
              _ => '',
            };
            expect(
              await write(
                author,
                op,
                'id:"$id" title:"$title" description:"Plant trees" context:"Garden" tags:"" isDiscoverable:true',
                args,
                '{id}',
              ),
              {'id': id},
            );
          }
          actual[mode] = await requestFields(id);
        }
        expect(actual, {
          for (final mode in modes)
            mode: {
              'title': 'Revised plan $mode',
              'description': 'Plant trees',
              'draft': draft,
              'needs': 'pets',
              'primary_need_slug': 'pets',
            },
        });
        await noEvidence();
      },
    );
  }

  for (final op in ['beaconCreate', 'beaconChildCreate', 'beaconBudFromPost']) {
    test(
      '$op retries ignore category differences but retain ordinary command identity',
      () async {
        final (:source, :key) = await creationArgs(op);
        String args(String title, String categories) =>
            '$source title:"$title" description:"Bring a spade" $categories';
        Future<Object?> send(String categories) async => (graphqlObject(
          await write(
            author,
            op,
            args('Garden party', ''),
            categories,
            '{$key}',
          ),
        ))[key];
        final first = await send(_categories);
        expect(first, isNotNull);
        if (op != 'beaconCreate') {
          final conflict = await fixture().graphqlBody(
            author.jwt,
            'mutation { $op(${args('Other title', '')}) {$key} }',
          );
          final error = jsonRows(conflict['errors']).single;
          expect(
            (error['extensions']! as JsonObject)['code'].toString(),
            '1313',
          );
        }
        for (final categories in [
          'needs:"transport" primaryNeedSlug:"transport"',
          '',
        ]) {
          expect(await send(categories), first);
        }
        expect(
          await author.sql(
            "SELECT id,needs,primary_need_slug FROM beacon WHERE title IN ('Garden party','Other title')",
          ),
          [
            {'id': first, 'needs': '', 'primary_need_slug': null},
          ],
        );
        await noEvidence();
      },
    );
  }

  test(
    'changing only help types keeps one unedited active offer without evidence',
    () async {
      final id = await create();
      await forward(id);
      await offer(id, type: 'pets');
      final first = await activeOffer(id);
      final initialEvidence = await author.snapshot(_evidence);
      await offer(id, type: 'transport');
      final second = await activeOffer(id);
      expect(
        await forRequest(
          id,
          'SELECT kind FROM beacon_commitment_event WHERE beacon_id=@id',
        ),
        [
          {'kind': CommitmentEventKind.offered.smallintValue},
        ],
      );
      expect(first, {
        'message': 'Happy to help',
        'help_type': null,
        'status': 0,
        'edited_at': second['edited_at'],
      });
      expect(second, first);
      expect(initialEvidence, {for (final table in _evidence) table: isEmpty});
      await noEvidence();
    },
  );

  test('a message edit preserves the old help type verbatim', () async {
    final id = await create();
    await forward(id);
    await offer(id);
    await forRequest(
      id,
      '''UPDATE beacon_help_offer SET help_type='["pets"]' WHERE beacon_id=@id''',
    );
    await offer(id, message: 'Available tomorrow', type: 'transport');
    final row = await activeOffer(id);
    expect(row['message'], 'Available tomorrow');
    expect(row['help_type'], '["pets"]');
    await noEvidence();
  });

  for (final perRecipient in [false, true]) {
    test(
      'delivery retains the direct note without ${perRecipient ? 'recipient' : 'shared'} reason evidence',
      () async {
        await forward(
          await create(),
          reasons: perRecipient
              ? 'recipientReasons:[{recipientId:"${helper.id}" slugs:["pets"]}]'
              : 'reasons:["pets"]',
        );
        await noEvidence();
      },
    );
  }

  Future<String> historicalForward(String id) async {
    final edge = await forward(id);
    await author.sql(
      '''
INSERT INTO person_capability_event
 (id,subject_user_id,observer_user_id,tag_slug,source_type,forward_edge_id,beacon_id)
VALUES (@event,@recipient,@sender,'pets',1,@edge,@id)
''',
      {
        'event': generateId('CE'),
        'recipient': helper.id,
        'sender': author.id,
        'edge': edge,
        'id': id,
      },
    );
    final pair = {'sender': author.id, 'recipient': helper.id};
    await author.sql(
      "INSERT INTO capability_evidence_generation(observer_user_id,subject_user_id,tag_slug,generation) VALUES (@sender,@recipient,'pets',1) ON CONFLICT DO NOTHING",
      pair,
    );
    await author.sql(
      "INSERT INTO capability_evidence_edge(observer_user_id,subject_user_id,tag_slug,s_out,built_from_gen) VALUES (@sender,@recipient,'pets',1,1) ON CONFLICT DO NOTHING",
      pair,
    );
    for (final table in _evidence.take(3)) {
      expect(await author.rows(table), isNotEmpty, reason: 'historical $table');
    }
    return edge;
  }

  for (final operation in ['beaconForwardUpdate', 'tentura_share_update']) {
    for (final reasons in [
      <String>[],
      ['transport'],
    ]) {
      test(
        '$operation ${operation == 'tentura_share_update' ? 'rejects reasons $reasons then' : 'with reasons $reasons'} edits only the note',
        () async {
          final id = await create();
          final edge = await historicalForward(id);
          final before = await author.snapshot(_evidence);
          if (operation == 'beaconForwardUpdate') {
            expect(
              await write(
                author,
                operation,
                'id:"$edge" note:"Revised"',
                'reasons:${jsonEncode(reasons)}',
              ),
              isTrue,
            );
          } else {
            await tool(operation, {
              'request_id': id,
              'recipient_id': helper.id,
              'note': 'Revised',
              'reasons': reasons,
            });
          }
          expect(
            await author.sql(
              'SELECT note FROM beacon_forward_edge WHERE id=@edge',
              {'edge': edge},
            ),
            [
              {'note': 'Revised'},
            ],
          );
          expect(await author.snapshot(_evidence), before);
        },
      );
    }
  }

  for (final operation in ['beaconForwardCancel', 'userBlock']) {
    test(
      '$operation cancels the last delivery but preserves historical evidence',
      () async {
        final id = await create();
        final edge = await historicalForward(id);
        final before = await author.snapshot(_evidence);
        expect(
          await author.mutate(
            operation,
            operation == 'userBlock'
                ? 'objectId:"${helper.id}" confirmTrustLoss:true'
                : 'id:"$edge"',
          ),
          isTrue,
        );
        expect(
          await author.sql(
            '''
SELECT e.cancelled_at IS NOT NULL AS cancelled,i.status FROM beacon_forward_edge e
JOIN inbox_item i ON i.beacon_id=e.beacon_id AND i.user_id=e.recipient_id
WHERE e.id=@edge
''',
            {'edge': edge},
          ),
          [
            {'cancelled': true, 'status': 3},
          ],
        );
        expect(await author.snapshot(_evidence), before);
      },
    );
  }
  Future<void> admit(
    String id,
    KnowledgeViewer person, {
    required bool tagged,
  }) async {
    await forward(id, to: person, reasons: tagged ? 'reasons:["pets"]' : '');
    await offer(id, by: person, type: tagged ? 'pets' : null);
    expect(
      await author.mutate(
        'acceptHelpOffer',
        'id:"$id" offerUserId:"${person.id}"',
        '{beaconId}',
      ),
      {'beaconId': id},
    );
    expect(
      await author.sql(
        'SELECT user_id FROM beacon_participant WHERE beacon_id=@id AND user_id=@user',
        {'id': id, 'user': person.id},
      ),
      hasLength(1),
    );
  }

  Future<void> withdraw(String id, KnowledgeViewer leaver) async {
    expect(
      await leaver.mutate(
        'beaconWithdraw',
        'id:"$id" withdrawReason:"timing" message:"Away"',
      ),
      isTrue,
    );

    expect(
      await author.sql(
        'SELECT status,withdraw_reason,message FROM beacon_help_offer WHERE beacon_id=@id AND user_id=@user',
        {'id': id, 'user': leaver.id},
      ),
      [
        {'status': 1, 'withdraw_reason': 'timing', 'message': 'Away'},
      ],
    );
  }

  Future<void> openReview(String id, List<KnowledgeViewer> participants) async {
    expect(await author.mutate('beaconClose', 'beaconId:"$id"'), isTrue);
    for (final person in participants) {
      expect(
        await author.mutate(
          'closureSaveOutcome',
          'beaconId:"$id" helperId:"${person.id}" expectedEpoch:1 outcome:done',
        ),
        isTrue,
      );
    }
  }

  Future<String> review(
    List<KnowledgeViewer> participants, {
    required bool tagged,
    KnowledgeViewer? leaver,
  }) async {
    final id = await create(tagged: tagged);
    for (final person in participants) {
      await admit(id, person, tagged: tagged);
    }
    if (leaver != null) {
      await admit(id, leaver, tagged: tagged);
      await withdraw(id, leaver);
    }
    await openReview(id, participants);
    return id;
  }

  Future<void> acknowledge(String id, {required bool tagged}) async {
    final reply = await fixture().graphqlBody(
      author.jwt,
      'mutation { closureSaveAcknowledgements(beaconId:"$id" helperId:"${helper.id}" expectedEpoch:1 ${tagged ? 'slugs:["pets"]' : ''}) }',
    );
    expect(
      jsonRows(reply['errors']).single['message'],
      'Cannot query field "closureSaveAcknowledgements" on type "Mutation".',
    );
  }

  Future<void> finish(String id) async {
    await forRequest(
      id,
      "UPDATE beacon_closure SET opened_at=now()-interval '8 days',closes_at=now()-interval '1 hour' WHERE beacon_id=@id",
    );
    await getIt<ClosureFinalizeSweepCase>().runDue();
    expect(
      await forRequest(
        id,
        'SELECT status FROM beacon_closure WHERE beacon_id=@id',
      ),
      [
        {'status': 1},
      ],
    );
  }

  Future<void> cooperate() async {
    final worker = await getIt.getAsync<TaskWorkerCase>();
    await getIt.resetLazySingleton<TaskWorkerCase>();
    await worker.tick();
  }

  Future<List<KnowledgeViewer>> team() async => [
    helper,
    await peer('Alex'),
    await peer('Jo'),
  ];

  test(
    'withdrawal and settlement retries preserve offers, notes, evaluations, trust and prompts without category effects',
    () async {
      final id = await create(tagged: true);
      final leaver = await peer('Sam');
      final members = await team();
      for (final member in members) {
        await admit(id, member, tagged: true);
      }
      await admit(id, leaver, tagged: true);
      Future<JsonObject> state() async => {
        'offers': await forRequest(
          id,
          'SELECT user_id,status,stake_state,withdraw_reason,message,help_type FROM beacon_help_offer WHERE beacon_id=@id ORDER BY user_id',
        ),
        'participants': await forRequest(
          id,
          'SELECT user_id,status,room_access,role FROM beacon_participant WHERE beacon_id=@id ORDER BY user_id',
        ),
        ...await author.snapshot([
          'beacon_commitment_event',
          'beacon_activity_event',
          'beacon_room_message',
          ..._evidence,
        ]),
      };
      await withdraw(id, leaver);
      final before = await state();
      await withdraw(id, leaver);
      final after = await state();
      await openReview(id, members);
      await acknowledge(id, tagged: true);
      await finish(id);
      await cooperate();
      final active = members.map((m) => m.id);
      expect(
        (await forRequest(
          id,
          "SELECT user_id FROM beacon_help_offer WHERE beacon_id=@id AND status=0 AND message='Happy to help'",
        )).map((r) => r['user_id']),
        unorderedEquals(active),
      );
      expect(
        (await forRequest(
          id,
          "SELECT recipient_id FROM beacon_forward_edge WHERE beacon_id=@id AND note='Please look'",
        )).map((r) => r['recipient_id']),
        unorderedEquals([...active, leaver.id]),
      );
      expect(
        (await forRequest(
          id,
          'SELECT user_id FROM beacon_closure_result WHERE beacon_id=@id AND outcome=1',
        )).map((r) => r['user_id']),
        unorderedEquals(active),
      );
      expect(
        await forRequest(
          id,
          'SELECT kind FROM trust_evidence WHERE beacon_id=@id',
        ),
        isNotEmpty,
      );
      expect(
        (await forRequest(
          id,
          'SELECT account_id FROM feedback_prompt WHERE beacon_id=@id',
        )).map((r) => r['account_id']),
        containsAll([author.id, ...active]),
      );
      const durable = [
        'beacon_closure',
        'beacon_closure_result',
        'trust_evidence',
        'feedback_prompt',
        ..._evidence,
      ];
      final settled = await author.snapshot(durable);
      await getIt<ClosureFinalizeSweepCase>().runDue();
      await cooperate();
      expect(await author.snapshot(durable), settled);
      expect(
        after,
        before,
        reason: 'repeated withdrawal must not repeat the transition',
      );
      await noEvidence();
    },
  );

  test(
    'saving acknowledgements leaves the existing selection intact and finalization ignores it',
    () async {
      final id = await review(await team(), tagged: false);
      await forRequest(
        id,
        "UPDATE beacon SET needs='pets,transport',primary_need_slug='pets' WHERE id=@id",
      );
      await author.sql(
        '''
INSERT INTO beacon_closure_acknowledgement (beacon_id,epoch,subject_id,evaluator_id,tag_slug,attribution)
VALUES (@id,1,@subject,@author,'transport','anonymous')
''',
        {'id': id, 'subject': helper.id, 'author': author.id},
      );
      const table = 'beacon_closure_acknowledgement';
      final before = await author.rows(table);
      expect(before, hasLength(1));
      await acknowledge(id, tagged: true);
      final saved = await author.rows(table);
      await finish(id);
      expect(
        {
          'saved': saved,
          'final': await author.rows(table),
          'confirmations': await forRequest(
            id,
            'SELECT tag_slug FROM person_capability_event WHERE beacon_id=@id AND source_type=3',
          ),
        },
        {'saved': before, 'final': before, 'confirmations': isEmpty},
      );
      await noEvidence();
    },
  );

  test(
    'admission, withdrawal and closure produce ordinary Activity and no category payloads or realtime evidence',
    () async {
      final databaseEnv = fixture().oauth.target.databaseEnv;
      final listener = await Connection.open(
        databaseEnv.pgEndpoint,
        settings: databaseEnv.pgEndpointSettings,
      );
      addTearDown(listener.close);
      await listener.execute('LISTEN entity_changes');
      final recorder = PgNotificationRecorder(
        listener.channels['entity_changes'],
      );
      addTearDown(recorder.cancel);
      final id = await review(
        await team(),
        tagged: true,
        leaver: await peer('Sam'),
      );
      await acknowledge(id, tagged: true);
      await finish(id);
      await recorder.flush(
        sendBarrier: (token) =>
            author.sql("SELECT pg_notify('entity_changes',@payload)", {
              'payload': jsonEncode({'entity': 'barrier', 'id': token}),
            }),
      );
      final receipts = await forRequest(
        id,
        'SELECT presentation_key FROM notification_outbox WHERE beacon_id=@id',
      );
      expect(
        receipts.map((r) => r['presentation_key']),
        containsAll([
          'relay_received',
          'help_offer_submitted',
          'closure_finalized',
        ]),
      );
      final activity = await forRequest(
        id,
        'SELECT type FROM beacon_activity_event WHERE beacon_id=@id',
      );
      expect(
        activity.map((r) => r['type']),
        containsAll([
          BeaconActivityEventTypeBits.participantJoined,
          BeaconActivityEventTypeBits.participantLeft,
        ]),
      );
      expect(
        await forRequest(
          id,
          'SELECT id FROM beacon_room_message WHERE beacon_id=@id',
        ),
        isNotEmpty,
      );
      final leaks = <String>[
        for (final table in [
          'beacon_activity_event',
          'notification_outbox',
          'beacon_room_message',
        ])
          if ((await forRequest(
            id,
            "SELECT 1 FROM $table t WHERE beacon_id=@id AND to_jsonb(t)::text ILIKE '%pets%'",
          )).isNotEmpty)
            table,
      ];
      expect(recorder.messages, isNotEmpty);
      final forbidden = RegExp(
        'person_capability_event|capability_evidence_edge|capability_evidence_generation|pets',
        caseSensitive: false,
      );
      expect(
        leaks,
        isEmpty,
        reason: 'category in Activity, notification or room payload',
      );
      expect(
        recorder.messages
            .where((message) => forbidden.hasMatch(jsonEncode(message)))
            .length,
        0,
        reason:
            'realtime must not announce capability writes or contain the supplied slug',
      );
      await noEvidence();
    },
  );

  test(
    'retrying close on a finalized Request returns success without reopening or duplicating settlement',
    () async {
      final people = await team();
      final id = await review(people, tagged: true);
      final outcomeArgs =
          'beaconId:"$id" helperId:"${helper.id}" expectedEpoch:1 outcome:done';
      // The first save was part of review(). Replaying it at the live epoch
      // must still leave just one evaluation per helper.
      expect(await author.mutate('closureSaveOutcome', outcomeArgs), isTrue);
      expect(
        await forRequest(
          id,
          'SELECT helper_id FROM beacon_closure_outcome WHERE beacon_id=@id',
        ),
        hasLength(people.length),
      );
      await acknowledge(id, tagged: true);
      await finish(id);
      await cooperate();
      Future<JsonObject> settlement() => author.snapshot(const [
        'beacon_closure',
        'beacon_closure_outcome',
        'beacon_closure_result',
        'trust_evidence',
        'feedback_prompt',
        ..._evidence,
      ]);
      final before = await settlement();
      expect(before['beacon_closure'], hasLength(1));
      expect(before['beacon_closure_result'], hasLength(people.length));
      expect(before['trust_evidence'], isNotEmpty);
      expect(before['feedback_prompt'], hasLength(people.length + 1));
      // Read both replies before asserting success so we also check for
      // side effects from a retry that returned an error.
      final repeated = await fixture().graphqlBody(
        author.jwt,
        'mutation { beaconClose(beaconId:"$id") }',
      );
      expect(await settlement(), before);
      final stale = await fixture().graphqlBody(
        author.jwt,
        'mutation { closureSaveOutcome($outcomeArgs) }',
      );
      final error = jsonRows(stale['errors']).single;
      expect((error['extensions']! as JsonObject)['code'].toString(), '1803');
      expect(await settlement(), before);
      await getIt<ClosureFinalizeSweepCase>().runDue();
      await cooperate();
      expect(await settlement(), before);
      expect(
        repeated['errors'],
        isNull,
        reason: 'the author already closed this Request',
      );
      expect(repeated['data'], {'beaconClose': true});
      await noEvidence();
    },
  );

  test(
    'equivalent closures retain evaluations, trust and one prompt per person across worker replays without inferring evidence',
    () async {
      final people = await team();
      Future<JsonObject> run(bool tagged) async {
        final id = await review(people, tagged: tagged);
        await acknowledge(id, tagged: tagged);
        await finish(id);
        await cooperate();
        final results = await forRequest(
          id,
          'SELECT user_id,outcome,band,helped FROM beacon_closure_result WHERE beacon_id=@id ORDER BY user_id',
        );
        expect(
          results.map((r) => r['user_id']),
          unorderedEquals(people.map((p) => p.id)),
        );
        expect(results.map((r) => r['outcome']), everyElement(1));
        final trust = await forRequest(
          id,
          'SELECT kind,subject_user_id,object_user_id,count FROM trust_evidence WHERE beacon_id=@id ORDER BY 1,2,3,4',
        );
        expect(trust, isNotEmpty);
        final prompts = await forRequest(
          id,
          'SELECT account_id FROM feedback_prompt WHERE beacon_id=@id ORDER BY 1',
        );
        expect(
          prompts.map((r) => r['account_id']),
          unorderedEquals([author.id, ...people.map((p) => p.id)]),
        );
        expect(
          await forRequest(
            id,
            'SELECT message FROM beacon_help_offer WHERE beacon_id=@id AND status=0',
          ),
          [
            for (final _ in people) {'message': 'Happy to help'},
          ],
        );
        expect(
          await forRequest(
            id,
            'SELECT note FROM beacon_forward_edge WHERE beacon_id=@id',
          ),
          [
            for (final _ in people) {'note': 'Please look'},
          ],
        );
        return {'results': results, 'trust': trust, 'prompts': prompts};
      }

      final control = await run(false);
      final untagged = await author.snapshot(_evidence);
      expect(await run(true), control);
      const durable = [
        'beacon_closure_result',
        'trust_evidence',
        'feedback_prompt',
        ..._evidence,
      ];
      final before = await author.snapshot(durable);
      await getIt<ClosureFinalizeSweepCase>().runDue();
      await cooperate();
      expect(await author.snapshot(durable), before);
      expect(untagged, {for (final table in _evidence) table: isEmpty});
      await noEvidence();
      expect(await author.rows('beacon_closure_acknowledgement'), isEmpty);
      expect(
        await author.sql(
          "SELECT id FROM beacon WHERE needs<>'' OR primary_need_slug IS NOT NULL",
        ),
        isEmpty,
      );
      expect(
        await author.sql(
          'SELECT user_id FROM beacon_help_offer WHERE help_type IS NOT NULL',
        ),
        isEmpty,
      );
    },
  );
}, lastInclusiveVersion: '0436');
