@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../tool/mcp_conformance/probe.dart';
import '../agent/mcp/mcp_capability_outward_pg_test.dart' show seedDirectInvite;
import '../agent/mcp/mcp_phantom_lifecycle_fixture.dart';
import '../agent/mcp/mcp_tool_error_fixture.dart';
import '../agent/mcp/mcp_transport_fixture.dart';
import '../agent/requests/mcp_fact_fixture.dart' show FactRoom;
import 'optional_input_contract.dart' as contract;

const _modes = ['omitted', 'empty', 'populated', 'null'];
const _pets = ['pets'];

String _list(String key, String mode) => switch (mode) {
  'omitted' => '',
  'empty' => '$key: []',
  'null' => '$key: null',
  _ => '$key: ["pets"]',
};

JsonObject _array(String key, String mode) => {
  if (mode != 'omitted') key: mode == 'empty' ? <String>[] : _pets,
};

Future<void> main() => McpPgFixture.register('optional_inputs', (fixture) {
  test(
    'legacy and tag-free writes agree with the compatibility matrix on both transports',
    () async {
      final api = fixture();
      final actors = LifecycleActors();
      Future<KnowledgeViewer> actor(String name) =>
          actors(api, name, allScopes: true);
      final author = await actor('Author');
      final helper = await actor('Helper');
      final stranger = await actor('Stranger');
      final people = author.people;
      await people.voteFor(author.id, helper.id);
      await people.voteFor(helper.id, author.id);
      final sql = author.sql;
      final failures = <String>[];
      final executed = <String>{};
      // Run independent cells even when one mutation rejects its input. Report
      // each failure with its own operation and payload, not just the first one.
      Future<void> check(String label, Future<void> Function() body) async {
        try {
          await body();
        } on Object catch (e, stack) {
          failures.add(
            '$label: $e\n${stack.toString().split('\n').take(5).join('\n')}',
          );
        }
      }

      Future<void> replay(
        String op,
        String input,
        Future<void> Function(String) body, {
        String variant = '',
      }) async {
        for (final mode in _modes) {
          // V2 rejects literal null inside input objects during coercion,
          // before resolution. MCP's non-null JSON types can also reject it.
          if (mode == 'null' &&
              (op.startsWith('tentura_') ||
                  op == 'phantomCreateBatch' ||
                  input == 'recipientReasons.slugs')) {
            continue;
          }
          await check('$op $input $variant $mode', () async {
            // Keep this many independent writes out of the publication window.
            await sql(
              "UPDATE beacon SET created_at=now()-interval '2 days' WHERE user_id=@id",
              {'id': author.id},
            );
            await body(mode);
            for (final name in input.split(' ')) {
              // Clearing needs does not send an empty primary. The blank
              // scalar has its own validation replay below.
              if (mode == 'empty' && name.startsWith('primary')) continue;
              final path = switch (op) {
                'phantomCreateBatch' || 'tentura_people_add' => 'rows.$name',
                _ => name,
              };
              executed.add('$op.$path:$mode');
            }
          });
        }
      }

      // Snapshot the affected domain tables, including existing values: a
      // denied edit or soft deletion is a write even when counts don't change.
      Future<List<JsonObject>> snapshot() => sql(
        [
          for (final table in [
            'beacon',
            'beacon_help_offer',
            'beacon_forward_edge',
            'beacon_closure_acknowledgement',
            'phantom_capability_label',
            'person_capability_event',
            'capability_evidence_edge',
            'capability_evidence_generation',
            'attributed_statement',
            'beacon_activity_event',
            'notification_outbox',
            'beacon_room_message',
            'inbox_item',
            'invite_seed_prompt_state',
            'phantom',
            'person_note',
          ])
            "SELECT '$table' AS source, jsonb_agg(to_jsonb(t) ORDER BY to_jsonb(t))::text AS rows FROM $table t",
        ].join(' UNION ALL '),
      );
      Future<(Object?, Object?)> refused(
        KnowledgeViewer who,
        String mutation,
      ) async {
        final before = await snapshot();
        final reply = await api.graphqlBody(who.jwt, 'mutation { $mutation }');
        expect(
          await snapshot(),
          before,
          reason: 'refused mutation must be atomic',
        );
        final errors = jsonRows(reply['errors']);
        expect(errors, isNotEmpty);
        for (final error in errors) {
          expect(error['message'], isNotEmpty);
          expect(
            (error['extensions'] as JsonObject?)?['code']?.toString(),
            isNot('1000'),
            reason: 'not an internal error',
          );
        }
        final error = errors.first;
        return (
          error['message'],
          (error['extensions'] as JsonObject?)?['code'],
        );
      }

      Future<void> invalidTool(String op, JsonObject args) async {
        final before = await snapshot();
        final reply = await author.callWithApproval(op, {
          'operation_id': generateId('O'),
          ...args,
        });
        expect(await snapshot(), before);
        if (contract.retiredSeedTools.contains(op)) {
          expectUnknownTool(reply);
          return;
        }
        final body = jsonDecode(reply.body) as JsonObject;
        if (body['error'] case final JsonObject error) {
          expect(error['code'], -32602);
        } else {
          final result = body['result']! as JsonObject;
          expect(result['isError'], isTrue);
          final content = toolErrorDetails(result);
          expect(
            content['code'],
            isNot(anyOf('confirmation_required', '1000')),
          );
        }
      }

      Future<JsonObject> tool(
        KnowledgeViewer who,
        String op,
        JsonObject args,
      ) async {
        final input = {'operation_id': generateId('O'), ...args};
        final result = requireResult(await who.callWithApproval(op, input));
        expect(result['isError'], isNot(true), reason: '$op $result');
        return result['structuredContent']! as JsonObject;
      }

      Future<T> mutateAs<T extends Object>(
        String field,
        String arguments, [
        String selection = '',
      ]) async {
        final value = await author.mutate(field, arguments, selection);
        if (value is T) return value;
        fail('$field should return $T, got ${value.runtimeType}');
      }

      Future<String> create({bool draft = false}) async {
        final result = await mutateAs<JsonObject>(
          'beaconCreate',
          'title:"Walk the dog" description:"In the garden" draft:$draft',
          '{id}',
        );
        return result['id']! as String;
      }

      // Existing records predate the removal of category writes. Don't use
      // the create mutation to establish the value that an edit must retain.
      Future<String> legacy({bool draft = false}) async {
        final id = await create(draft: draft);
        await sql(
          "UPDATE beacon SET needs='pets', primary_need_slug='pets' WHERE id=@id",
          {'id': id},
        );
        return id;
      }

      Future<void> stored(
        String id,
        String needs, {
        String? title,
        String? description,
        bool? draft,
      }) async {
        final row = (await sql(
          'SELECT needs, primary_need_slug, title, description, published_at FROM beacon WHERE id=@id',
          {'id': id},
        )).single;
        if (description != null) expect(row['description'], description);
        expect(row['needs'], needs);
        expect(row['primary_need_slug'], needs.isEmpty ? isNull : 'pets');
        expect(
          await sql(
            'SELECT id FROM person_capability_event WHERE beacon_id=@id',
            {'id': id},
          ),
          isEmpty,
        );
        if (title != null) expect(row['title'], title);
        if (draft != null) {
          expect(row['published_at'], draft ? isNull : isNotNull);
        }
      }

      Future<({String post, String message})> post() async {
        final room = await FactRoom.create(api, owner: author.id, post: true);
        final root = (await sql(
          'SELECT post_root_message_id FROM beacon WHERE id=@id',
          {'id': room.id},
        )).single;
        return (
          post: room.id,
          message: root['post_root_message_id']! as String,
        );
      }

      for (final (op, draft) in [
        ('beaconCreate', false),
        ('beaconCreate', true),
        ('beaconBudFromPost', false),
        ('beaconChildCreate', false),
        ('beaconUpdate', false),
        ('beaconUpdateDraft', true),
      ]) {
        await replay(op, 'needs primaryNeedSlug', (mode) async {
          final edit = op.startsWith('beaconUpdate');
          final needs = edit ? 'transport' : 'pets,transport';
          final args = switch (mode) {
            'omitted' => '',
            'empty' => 'needs:""',
            'null' => 'needs:null primaryNeedSlug:null',
            _ =>
              'needs:"$needs" primaryNeedSlug:"${edit ? 'transport' : 'pets'}"',
          };
          var extra = '';
          var key = 'id';
          String? edited;
          if (edit) {
            edited = await legacy(draft: draft);
            extra = 'id:"$edited" context:"Garden" tags:"" isDiscoverable:true';
          } else if (op == 'beaconCreate') {
            extra = 'draft:$draft';
          } else {
            extra = 'clientCommandId:"${generateId('C')}"';
            if (op == 'beaconChildCreate') {
              key = 'beaconId';
              extra += ' parentBeaconId:"${await create()}"';
            } else {
              key = 'childBeaconId';
              final source = await post();
              extra +=
                  ' postId:"${source.post}" sourceMessageId:"${source.message}"';
            }
          }
          if (mode != 'omitted') {
            await refused(
              author,
              '$op(title:"Feed the pets" description:"In the garden" $extra $args){$key}',
            );
            return;
          }
          final result = await mutateAs<JsonObject>(
            op,
            'title:"Feed the pets" description:"In the garden" $extra $args',
            '{$key}',
          );
          final id = result[key]! as String;
          if (edit) expect(id, edited);
          await stored(
            id,
            edit ? 'pets' : '',
            description: 'In the garden',
            title: 'Feed the pets',
            draft: draft,
          );
        }, variant: draft ? 'draft' : 'published');
      }

      for (final edit in [false, true]) {
        const op = 'tentura_request_draft';
        await replay(op, 'needs primary_need', (mode) async {
          final id = edit ? await legacy(draft: true) : null;
          final args = <String, Object?>{
            'title': 'Pet care',
            'description': 'In the garden',
            if (edit) 'request_id': id,
            if (mode == 'empty') 'needs': <String>[],
            if (mode == 'populated') ...{
              'needs': edit ? ['transport'] : ['pets', 'transport'],
              'primary_need': edit ? 'transport' : 'pets',
            },
          };
          if (mode != 'omitted') return invalidTool(op, args);
          final result = await tool(author, op, args);
          if (edit) expect(result['request_id'], id);
          await stored(
            result['request_id']! as String,
            edit ? 'pets' : '',
            description: 'In the garden',
            title: 'Pet care',
            draft: true,
          );
        }, variant: edit ? 'edit' : 'create');
      }
      await check('tentura_request_update retains published needs', () async {
        final id = await legacy();
        await tool(author, 'tentura_request_update', {
          'request_id': id,
          'title': 'More dog walks',
        });
        await stored(id, 'pets', title: 'More dog walks');
      });

      Future<void> deliver(String id) async {
        final delivery = await mutateAs<JsonObject>(
          'beaconForward',
          'id:"$id" recipientIds:["${helper.id}"]',
          '{deliveredRecipientIds}',
        );
        expect(delivery['deliveredRecipientIds'], [helper.id]);
      }

      Future<List<JsonObject>> events(String id) => sql(
        'SELECT tag_slug, source_type FROM person_capability_event WHERE beacon_id=@id',
        {'id': id},
      );
      Future<void> offer(
        String mode, {
        bool edit = false,
        bool mcp = false,
      }) async {
        final id = await create();
        await deliver(id);
        Future<void> send(String args) async {
          expect(
            await helper.mutate(
              'beaconOfferHelp',
              'id:"$id" message:"Happy to help" $args',
            ),
            isTrue,
          );
        }

        if (edit) await send('');
        if (mode != 'omitted') {
          await refused(
            helper,
            'beaconOfferHelp(id:"$id" message:"Happy to help" ${_list('helpTypes', mode)})',
          );
          return;
        }
        if (mcp) {
          await tool(helper, 'tentura_offer_help', {
            'request_id': id,
            'message': 'Happy to help',
          });
        } else {
          await send(_list('helpTypes', mode));
        }
        final row = (await sql(
          'SELECT status, message, help_type FROM beacon_help_offer WHERE beacon_id=@id AND user_id=@user',
          {'id': id, 'user': helper.id},
        )).single;
        expect(row['status'], 0);
        expect(row['message'], 'Happy to help');
        expect(row['help_type'], isNull);
        expect(await events(id), isEmpty);
      }

      await replay('beaconOfferHelp', 'helpTypes', offer);
      await check(
        'a repeated offer stays category-free',
        () => offer('omitted', edit: true),
      );
      await check('tentura_offer_help', () => offer('omitted', mcp: true));

      Future<String> forward(String id, String args, {bool mcp = false}) async {
        if (mcp) {
          await tool(author, 'tentura_request_share', {
            'request_id': id,
            'recipients': [helper.id],
            'notes': 'Please look',
          });
        } else {
          final delivery = await mutateAs<JsonObject>(
            'beaconForward',
            'id:"$id" recipientIds:["${helper.id}"] note:"Please look" $args',
            '{deliveredRecipientIds}',
          );
          expect(delivery['deliveredRecipientIds'], [helper.id]);
        }
        final edge = (await sql(
          'SELECT id,note FROM beacon_forward_edge WHERE beacon_id=@id AND recipient_id=@recipient',
          {'id': id, 'recipient': helper.id},
        )).single;
        expect(edge['note'], 'Please look');
        return edge['id']! as String;
      }

      for (final input in [
        'reasons',
        'recipientReasons',
        'recipientReasons.slugs',
        'recipientBandProvenance',
      ]) {
        await replay('beaconForward', input, (mode) async {
          final id = await create();
          if (mode != 'omitted') {
            final args = switch (input) {
              'recipientReasons.slugs' =>
                'recipientReasons:[{recipientId:"${helper.id}" ${_list('slugs', mode)}}]',
              'recipientReasons' when mode == 'populated' =>
                'recipientReasons:[{recipientId:"${helper.id}" slugs:["pets"]}]',
              'recipientBandProvenance' when mode == 'populated' =>
                'recipientBandProvenance:[{recipientId:"${helper.id}" isExploration:true}]',
              _ => _list(input, mode),
            };
            await refused(
              author,
              'beaconForward(id:"$id" recipientIds:["${helper.id}"] $args){deliveredRecipientIds}',
            );
            return;
          }
          await forward(id, '');
          expect(await events(id), isEmpty);
        });
      }
      await check('tentura_request_share delivers without reasons', () async {
        final id = await create();
        await forward(id, '', mcp: true);
        expect(await events(id), isEmpty);
      });
      await replay('beaconForwardUpdate', 'reasons', (mode) async {
        final id = await create();
        final edge = await forward(id, '');
        if (mode != 'omitted') {
          await refused(
            author,
            'beaconForwardUpdate(id:"$edge" note:"Revised" ${_list('reasons', mode)})',
          );
          return;
        }
        expect(
          await author.mutate(
            'beaconForwardUpdate',
            'id:"$edge" note:"Revised" ${_list('reasons', mode)}',
          ),
          isTrue,
        );
        expect(
          (await sql('SELECT note FROM beacon_forward_edge WHERE id=@id', {
            'id': edge,
          })).single['note'],
          'Revised',
        );
        expect(
          await sql(
            'SELECT tag_slug FROM person_capability_event WHERE forward_edge_id=@id AND deleted_at IS NULL',
            {'id': edge},
          ),
          isEmpty,
        );
      });
      Future<String> closing() async {
        final id = await create();
        await deliver(id);
        await helper.mutate(
          'beaconOfferHelp',
          'id:"$id" message:"Count me in"',
        );
        for (final name in ['Peer One', 'Peer Two']) {
          final peer = await people.createUser(name);
          await sql(
            'INSERT INTO beacon_help_offer (beacon_id,user_id,status) VALUES (@id,@user,0)',
            {'id': id, 'user': peer},
          );
          await CommitmentRepository(getIt<TenturaDb>()).record(
            beaconId: id,
            userId: peer,
            actorUserId: author.id,
            kind: CommitmentEventKind.acknowledged,
          );
        }
        await CommitmentRepository(getIt<TenturaDb>()).record(
          beaconId: id,
          userId: helper.id,
          actorUserId: author.id,
          kind: CommitmentEventKind.acknowledged,
        );
        expect(await author.mutate('beaconClose', 'beaconId:"$id"'), isTrue);
        expect(
          await author.mutate(
            'closureSaveOutcome',
            'beaconId:"$id" helperId:"${helper.id}" expectedEpoch:1 outcome:done',
          ),
          isTrue,
        );
        return id;
      }

      const save = 'closureSaveAcknowledgements';
      String subject(String id, {int epoch = 1}) =>
          'beaconId:"$id" helperId:"${helper.id}" expectedEpoch:$epoch';
      Future<void> acknowledge(String id, String args) async {
        await refused(author, '$save(${subject(id)} $args)');
      }

      await replay(save, 'slugs', (mode) async {
        final id = await closing();
        await sql(
          '''
INSERT INTO beacon_closure_acknowledgement(beacon_id,epoch,subject_id,evaluator_id,tag_slug,attribution)
VALUES (@id,1,@subject,@who,'transport','anonymous')
''',
          {'id': id, 'subject': helper.id, 'who': author.id},
        );
        await acknowledge(id, _list('slugs', mode));
        expect(
          await sql(
            'SELECT tag_slug,attribution FROM beacon_closure_acknowledgement WHERE beacon_id=@id AND evaluator_id=@who AND subject_id=@subject',
            {'id': id, 'who': author.id, 'subject': helper.id},
          ),
          [
            {'tag_slug': 'transport', 'attribution': 'anonymous'},
          ],
        );
      });
      await check(
        'finalizing after a rejected acknowledgement matches never saving acknowledgements',
        () async {
          Future<List<JsonObject>> finish({required bool omit}) async {
            final id = await closing();
            if (omit) await acknowledge(id, '');
            await sql(
              "UPDATE beacon_closure SET opened_at=now()-interval '8 days',closes_at=now()-interval '1 hour' WHERE beacon_id=@id",
              {'id': id},
            );
            await getIt<ClosureFinalizeSweepCase>().runDue();
            final completed = await sql(
              'SELECT r.outcome,b.status=1 AS complete FROM beacon_closure_result r JOIN beacon_closure b ON b.beacon_id=r.beacon_id WHERE r.beacon_id=@id AND r.user_id=@user',
              {'id': id, 'user': helper.id},
            );
            expect(completed, [
              {'outcome': 1, 'complete': true},
            ]);
            expect(await events(id), isEmpty);
            return completed;
          }

          final control = await finish(omit: false);
          expect(await finish(omit: true), control);
        },
      );

      final tag = await people.createTag(author.id, 'Neighbours');
      var serial = 0;
      Future<void> labels(String id, List<String> expected) async {
        expect(
          await sql(
            'SELECT tag_slug FROM phantom_capability_label WHERE phantom_id=@id',
            {'id': id},
          ),
          [
            for (final slug in expected) {'tag_slug': slug},
          ],
        );
      }

      for (final op in [
        'phantomCreate',
        'phantomCreateBatch',
        'tentura_people_add',
      ]) {
        await replay(op, 'capabilities', (mode) async {
          final name = 'Dog walker ${++serial}';
          const note = 'Nearby';
          if (mode != 'omitted' && op != 'tentura_people_add') {
            final args = 'name:"$name" ${_list('capabilities', mode)}';
            await refused(
              author,
              op == 'phantomCreate'
                  ? '$op($args)'
                  : '$op(rows:[{$args}]){created{rowIndex}}',
            );
            return;
          }
          if (op == 'phantomCreate') {
            expect(
              await author.mutate(
                op,
                'name:"$name" ${_list('capabilities', mode)}',
              ),
              isNotEmpty,
            );
          } else if (op == 'tentura_people_add') {
            final args = <String, Object?>{
              'rows': [
                {
                  'name': name,
                  'note': note,
                  'tagIds': [tag],
                  ..._array('capabilities', mode),
                },
              ],
            };
            if (mode != 'omitted') return invalidTool(op, args);
            await tool(author, op, args);
          } else {
            final args =
                'name:"$name" note:"$note" tagIds:["$tag"] ${_list('capabilities', mode)}';
            final batch = await mutateAs<JsonObject>(
              op,
              'rows:[{$args}]',
              '{created{rowIndex} refused{rowIndex}}',
            );
            expect(batch['created'], hasLength(1));
            expect(batch['refused'], isEmpty);
          }
          final row = (await sql(
            '''
SELECT p.id,n.body,t.tag_id FROM phantom p
LEFT JOIN person_note n ON n.subject_phantom_id=p.id
LEFT JOIN phantom_tag_member t ON t.phantom_id=p.id AND t.tag_id=@tag
WHERE p.owner_id=@owner AND p.display_name=@name''',
            {'owner': author.id, 'name': name, 'tag': tag},
          )).single;
          if (op != 'phantomCreate') {
            expect(row['body'], note);
            expect(row['tag_id'], tag);
          }
          await labels(row['id']! as String, []);
        });
      }
      await check(
        'single contact with personal note and tags but no capabilities',
        () async {
          final id = await mutateAs<String>(
            'phantomCreate',
            'name:"Pet sitter" note:"Nearby" tagIds:["$tag"]',
          );
          expect(
            await sql(
              '''
SELECT p.display_name,n.body,t.tag_id FROM phantom p
JOIN person_note n ON n.subject_phantom_id=p.id
JOIN phantom_tag_member t ON t.phantom_id=p.id
WHERE p.owner_id=@owner AND p.id=@id''',
              {'owner': author.id, 'id': id},
            ),
            [
              {'display_name': 'Pet sitter', 'body': 'Nearby', 'tag_id': tag},
            ],
          );
          await labels(id, []);
        },
      );
      const setLabels = 'phantomCapabilityLabelsSet';
      Future<String> tagged() async {
        final id = await people.createPhantom(
          author.id,
          'Transport ${++serial}',
        );
        await people.ownerWrite(
          author.id,
          "INSERT INTO phantom_capability_label(owner_id,phantom_id,tag_slug) VALUES (@owner,@id,'transport')",
          {'owner': author.id, 'id': id},
        );
        return id;
      }

      for (final op in [setLabels, 'tentura_person_update']) {
        await replay(op, op == setLabels ? 'slugs' : 'capabilities', (
          mode,
        ) async {
          final id = await tagged();
          if (op == setLabels) {
            await refused(
              author,
              '$op(phantomId:"$id" ${_list('slugs', mode)})',
            );
          } else {
            final args = <String, Object?>{
              'person_id': id,
              'note': 'Next door',
              ..._array('capabilities', mode),
            };
            if (mode != 'omitted') return invalidTool(op, args);
            await tool(author, op, args);
            expect(
              (await sql(
                'SELECT body FROM person_note WHERE subject_phantom_id=@id',
                {'id': id},
              )).single['body'],
              'Next door',
            );
          }
          await labels(id, ['transport']);
        });
      }

      Future<String> invited() async {
        final guest = await people.createUser('Guest ${++serial}');
        await people.voteFor(author.id, guest);
        await seedDirectInvite(api, author.id, guest);
        return guest;
      }

      Future<List<JsonObject>> ledger(String guest) => sql(
        'SELECT id,tag_slug,deleted_at IS NULL AS active FROM person_capability_event WHERE subject_user_id=@guest AND observer_user_id=@owner ORDER BY tag_slug',
        {'guest': guest, 'owner': author.id},
      );
      Future<int> state(String guest) async =>
          (await sql(
                'SELECT state FROM invite_seed_prompt_state WHERE invitee_user_id=@guest AND inviter_user_id=@owner',
                {'guest': guest, 'owner': author.id},
              )).single['state']!
              as int;
      const seed = 'seedRoutingAttestation';
      const answer = 'inviteSeedPromptAnswer';
      const seedTool = 'tentura_seed_routing_attestation';
      const answerTool = 'tentura_invite_seed_prompt_answer';
      for (final op in [answer, seed, answerTool, seedTool]) {
        final mcp = op.startsWith('tentura_');
        final answering = op == answer || op == answerTool;
        if (mcp) {
          await check('$op tools/list', () async {
            final listed = listedMcpTools(
              await listMcpTools(api.probe, author.token),
            );
            expect(listed.map((t) => t['name']), isNot(contains(op)));
          });
        }
        Future<void> send(String guest, String mode) async {
          if (mcp) {
            await invalidTool(op, {
              'confirm': true,
              (answering ? 'subject_id' : 'person_id'): guest,
              ..._array('slugs', mode),
            });
          } else if (op == seed || mode != 'omitted') {
            await refused(
              author,
              '$op(subjectId:"$guest" ${_list('slugs', mode)})',
            );
          } else {
            expect(
              await author.mutate(
                op,
                'subjectId:"$guest" ${_list('slugs', mode)}',
              ),
              isTrue,
            );
          }
        }

        await check(
          '$op omission on a pending prompt without evidence',
          () async {
            final guest = await invited();
            await send(guest, 'omitted');
            expect(await ledger(guest), isEmpty);
            expect(await state(guest), answering && !mcp ? 1 : 0);
          },
        );
        await replay(op, 'slugs', (mode) async {
          final guest = await invited();
          await sql(
            "INSERT INTO person_capability_event (id,subject_user_id,observer_user_id,tag_slug,source_type) VALUES (@id,@guest,@owner,'transport',4)",
            {'id': generateId('E'), 'guest': guest, 'owner': author.id},
          );
          final before = await ledger(guest);
          expect(before.single['active'], true);
          final initial = await state(guest);
          await send(guest, mode);
          final after = await ledger(guest);
          expect(after, before);
          expect(
            await state(guest),
            op == answer && mode == 'omitted' ? 1 : initial,
          );
        });
      }
      // Retired fields are refused even when the remaining payload is valid.
      for (final op in [
        'tentura_request_create_child',
        'tentura_request_edit',
        'tentura_post_create_request',
      ]) {
        await replay(op, 'needs primary_need', (mode) async {
          final edit = op == 'tentura_request_edit';
          final id = edit ? await legacy() : null;
          final args = <String, Object?>{
            'title': 'Another dog walk',
            'description': 'In the garden',
            if (edit) 'request_id': id,
            if (op == 'tentura_request_create_child')
              'parent_request_id': await create(),
            if (op == 'tentura_post_create_request')
              'post_id': (await post()).post,
            if (mode == 'empty') 'needs': <String>[],
            if (mode == 'populated') ...{
              'needs': edit ? ['transport'] : ['pets', 'transport'],
              'primary_need': edit ? 'transport' : 'pets',
            },
          };
          if (mode != 'omitted') return invalidTool(op, args);
          final result = await tool(author, op, args);
          await stored(
            id ?? result['request_id']! as String,
            edit ? 'pets' : '',
            description: 'In the garden',
            title: 'Another dog walk',
            draft: op == 'tentura_request_create_child',
          );
        });
      }
      await replay('tentura_share_update', 'reasons', (mode) async {
        final id = await create();
        final edge = await forward(id, '');
        final args = <String, Object?>{
          'request_id': id,
          'recipient_id': helper.id,
          'note': 'Next week',
          ..._array('reasons', mode),
        };
        if (mode != 'omitted') return invalidTool('tentura_share_update', args);
        await tool(author, 'tentura_share_update', args);
        expect(
          (await sql('SELECT note FROM beacon_forward_edge WHERE id=@id', {
            'id': edge,
          })).single['note'],
          'Next week',
        );
        expect(
          await sql(
            'SELECT tag_slug FROM person_capability_event WHERE forward_edge_id=@id AND deleted_at IS NULL',
            {'id': edge},
          ),
          isEmpty,
        );
      });

      await check('refusal setup', () async {
        await sql(
          "UPDATE beacon SET created_at=now()-interval '2 days' WHERE user_id=@id",
          {'id': author.id},
        );
        final private = await create();
        final closed = await closing();
        final phantom = await tagged();
        final guest = await invited();
        final blocked = await invited();
        await sql(
          'INSERT INTO user_block(blocker_id,blocked_id,origin_id) VALUES (@guest,@owner,@guest)',
          {'guest': blocked, 'owner': author.id},
        );
        for (final (label, who, field, args, legacy, selection) in [
          (
            'non-author',
            helper,
            'beaconUpdate',
            'id:"$private" title:"Not mine" description:"In the garden" context:"Changed" tags:"" isDiscoverable:true',
            'needs:"pets" primaryNeedSlug:"pets"',
            '{id}',
          ),
          (
            'unreadable offer',
            stranger,
            'beaconOfferHelp',
            'id:"$private" message:"Let me help"',
            'helpTypes:["pets"]',
            '',
          ),
          (
            'unreadable forward',
            stranger,
            'beaconForward',
            'id:"$private" recipientIds:["${helper.id}"]',
            'reasons:["pets"]',
            '{deliveredRecipientIds}',
          ),
          ('non-member', stranger, save, subject(closed), 'slugs:["pets"]', ''),
          (
            'stale epoch',
            author,
            save,
            subject(closed, epoch: 2),
            'slugs:["pets"]',
            '',
          ),
          (
            'other owner',
            helper,
            setLabels,
            'phantomId:"$phantom"',
            'slugs:["pets"]',
            '',
          ),
          (
            'non-inviter',
            stranger,
            answer,
            'subjectId:"$guest"',
            'slugs:["pets"]',
            '',
          ),
          (
            'blocked',
            author,
            answer,
            'subjectId:"$blocked"',
            'slugs:["pets"]',
            '',
          ),
          (
            'bad attribution',
            author,
            save,
            '${subject(closed)} attribution:"public"',
            'slugs:["pets"]',
            '',
          ),
          (
            'missing title',
            author,
            'beaconCreate',
            'description:"In the garden"',
            'needs:"pets"',
            '{id}',
          ),
        ]) {
          await check(label, () async {
            await refused(who, '$field($args $legacy)$selection');
            final current = await refused(who, '$field($args)$selection');
            if (field != save &&
                field != setLabels &&
                label != 'missing title') {
              expect(current.$2, isNotNull);
            }
          });
        }
        await deliver(private);
        await check('unknown private label remains invalid', () async {
          await refused(
            author,
            '$setLabels(phantomId:"$phantom" slugs:["unknown_capability"])',
          );
        });
        for (final args in [
          '',
          'needs:"unknown_capability"',
          'needs:"pets" primaryNeedSlug:"transport"',
        ]) {
          await check('category-free creation with $args', () async {
            if (args.isNotEmpty) {
              await refused(
                author,
                'beaconCreate(title:"Walk" description:"Outside" $args){id}',
              );
              return;
            }
            final result = await mutateAs<JsonObject>(
              'beaconCreate',
              'title:"Walk" description:"Outside" $args',
              '{id}',
            );
            await stored(
              result['id']! as String,
              '',
              title: 'Walk',
              description: 'Outside',
              draft: false,
            );
          });
        }
        for (final args in [
          '',
          'helpTypes:["unknown_capability"]',
          'helpTypes:["pets","transport","storage","tools","calls"]',
        ]) {
          await check('ordinary offer with $args', () async {
            final id = await create();
            await deliver(id);
            if (args.isNotEmpty) {
              await refused(
                helper,
                'beaconOfferHelp(id:"$id" message:"I can help" $args)',
              );
              return;
            }
            expect(
              await helper.mutate(
                'beaconOfferHelp',
                'id:"$id" message:"I can help" $args',
              ),
              isTrue,
            );
            expect(
              await sql(
                'SELECT status, message, help_type FROM beacon_help_offer WHERE beacon_id=@id AND user_id=@user',
                {'id': id, 'user': helper.id},
              ),
              [
                {'status': 0, 'message': 'I can help', 'help_type': null},
              ],
            );
            expect(await events(id), isEmpty);
          });
        }
        for (final args in [
          '',
          'reasons:["unknown_capability"]',
          'recipientReasons:[{recipientId:"${helper.id}" slugs:["unknown_capability"]}]',
        ]) {
          await check('ordinary delivery with $args', () async {
            final id = await create();
            if (args.isNotEmpty) {
              await refused(
                author,
                'beaconForward(id:"$id" recipientIds:["${helper.id}"] $args){deliveredRecipientIds}',
              );
              return;
            }
            await forward(id, args);
            expect(await events(id), isEmpty);
          });
        }
        final draft = await legacy(draft: true);
        await sql(
          "UPDATE beacon SET needs='pets',primary_need_slug='pets' WHERE id=@id",
          {'id': private},
        );
        final source = await post();
        for (final (op, args, field) in [
          ('beaconCreate', '', 'id'),
          (
            'beaconUpdate',
            'id:"$private" context:"Test" tags:"" isDiscoverable:true',
            'id',
          ),
          (
            'beaconUpdateDraft',
            'id:"$draft" context:"Test" tags:"" isDiscoverable:true',
            'id',
          ),
          (
            'beaconBudFromPost',
            'postId:"${source.post}" sourceMessageId:"${source.message}" clientCommandId:"${generateId('C')}"',
            'childBeaconId',
          ),
          (
            'beaconChildCreate',
            'parentBeaconId:"$private" clientCommandId:"${generateId('C')}"',
            'beaconId',
          ),
        ]) {
          await check('$op rejects a blank primary', () async {
            await refused(
              author,
              '$op(title:"Another walk" description:"In the garden" $args primaryNeedSlug:""){$field}',
            );
            executed.add('$op.primaryNeedSlug:empty');
          });
        }
        for (final (op, args) in <(String, JsonObject)>[
          ('tentura_request_draft', {}),
          ('tentura_request_edit', {'request_id': private, 'confirm': true}),
          ('tentura_request_create_child', {'parent_request_id': private}),
          (
            'tentura_post_create_request',
            {'post_id': source.post, 'confirm': true},
          ),
        ]) {
          await check(
            '$op rejects a blank legacy primary',
            () async {
              await invalidTool(op, {
                'title': 'Another walk',
                'description': 'In the garden',
                'needs': _pets,
                'primary_need': '',
                ...args,
              });
              executed.add('$op.primary_need:empty');
            },
          );
        }
        for (final (op, args) in <(String, JsonObject)>[
          ('tentura_request_update', {'title': 'Update title'}),
          (answerTool, {'slugs': _pets}),
          (seedTool, {'slugs': _pets}),
          ('tentura_person_update', {'note': 'No target'}),
        ]) {
          await check('$op requires a target', () async {
            await invalidTool(op, {
              if (op != 'tentura_person_update') 'confirm': true,
              ...args,
            });
            if (op == answerTool || op == seedTool) {
              await invalidTool(op, {'confirm': true});
            }
          });
        }
      });
      await check(
        'live and reviewed tool schemas retain only non-taxonomy inputs',
        () async {
          final listed = listedMcpTools(
            await listMcpTools(api.probe, author.token),
          );
          final live = contract.toolFlags({
            for (final tool in listed) tool['name']! as String: tool,
          });
          final reviewed =
              jsonDecode(
                    File(
                      '${contract.plans}/mcp-legacy-schemas.json',
                    ).readAsStringSync(),
                  )
                  as JsonObject;
          expect(
            live,
            contract.toolFlags(
              (reviewed['tools']! as JsonObject).cast<String, JsonObject>(),
            ),
          );
          expect(live, isEmpty);
        },
      );
      await check(
        'every matrix row replays omitted, empty and populated payloads',
        () async {
          expect(
            File(contract.matrixPath).existsSync(),
            isTrue,
            reason: 'Missing checked-in compatibility matrix',
          );
          final matrix = contract.rows(contract.matrixPath);
          final expected = {
            for (final row in matrix)
              for (final mode in ['omitted', 'empty', 'populated'])
                '${contract.key(row)}:$mode',
          };
          expect(
            executed.where((cell) => !cell.endsWith(':null')).toSet(),
            expected,
          );
        },
      );
      if (failures.isNotEmpty) fail(failures.join('\n'));
    },
  );
}, lastInclusiveVersion: '0436', contactMatchHmacKeys: '1:people-add-test-key');
