@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:graphql_parser2/graphql_parser2.dart' as gql;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/agent_client_registration_controller.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_authorize_page.dart';
import 'package:tentura_server/api/controllers/oauth/oauth_discovery_controller.dart';
import 'package:tentura_server/api/controllers/private_avatar_download_controller.dart';
import 'package:tentura_server/api/controllers/push_action_controller.dart';
import 'package:tentura_server/api/http/dev_login_path.dart';
import 'package:tentura_server/consts.dart';

import 'mcp_coverage_fixture.dart';

const _router = 'lib/api/root_router.dart';
const _client = 'packages/client/lib';

// Check reviewed additions separately so both historical digests still pin
// every original property and the exact required fields.
const _pollString = {'type': 'string', 'minLength': 1};

Object? _historicalInput(String name, InventoryJson tool) {
  final input = beforeBatonActions(name, tool)['inputSchema'];
  if (name != 'tentura_discussion_act') return input;
  if (input
      case final InventoryJson schema &&
          {'properties': final InventoryJson properties}) {
    final original = {...properties};
    expect(original.remove('question'), _pollString);
    expect(original.remove('variants'), {
      'type': 'array',
      'items': _pollString,
      'minItems': 2,
    });
    expect(original.remove('poll_type'), {
      'type': 'string',
      'enum': ['single', 'multiple', 'range'],
    });
    expect(original.remove('is_anonymous'), {'type': 'boolean'});
    expect(original.remove('allow_revote'), {'type': 'boolean'});
    if (original['action']
        case final InventoryJson action &&
            {'enum': final List<Object?> values}) {
      final actions = [...values];
      expect(actions.remove('poll_create'), isTrue);
      original['action'] = {...action, 'enum': actions};
      return {...schema, 'properties': original};
    }
  }
  fail('Expected the discussion action input schema');
}

Object? _historicalOutput(String name, InventoryJson tool) {
  final output = beforeBatonActions(name, tool)['outputSchema'];
  if (name != 'tentura_field_restore' && name != 'tentura_discussion_act') {
    return output;
  }
  if (output
      case final InventoryJson outputMap &&
          {'properties': final InventoryJson properties}) {
    final original = {...properties};
    if (name == 'tentura_discussion_act') {
      expect(original.remove('polling_id'), _pollString);
      expect(original.remove('message_id'), _pollString);
    } else {
      expect(original.remove('skipped'), {
        'type': 'array',
        'items': {'type': 'object'},
      });
    }
    return {...outputMap, 'properties': original};
  }
  fail('Expected the $name output schema');
}

void main({bool auditLiveCoverage = false}) {
  test(
    'the frozen Request close schema adds an optional Boolean and keeps the legacy call and full parity',
    () {
      final snapshot =
          jsonDecode(
                File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
              )
              as InventoryJson;
      final tools = beforeToolHelp(snapshot['tools']! as InventoryJson);
      final close = tools['tentura_request_close']! as InventoryJson;
      beforeCloseConfirmation(close);
      expect(close['legacyCalls'], [
        {'request_id': 'B0a1b2c3d4e5f'},
      ]);
      final row = inventoryRows(readInventory()).singleWhere(
        (entry) => entry['id'] == 'gql.BeaconClose',
      );
      expect(row['status'], 'full');
      expect(row['tools'], contains('tentura_request_close'));
    },
  );

  test('the report counts each exclusion category as the inventory does', () {
    final counted = <String, int>{};
    for (final row in inventoryRows(readInventory())) {
      if (row['exclusion'] case final String category) {
        counted[category] = (counted[category] ?? 0) + 1;
      }
    }
    final section = RegExp(
      r'^## Exclusions\n([\s\S]*?)(?=^## |(?![\s\S]))',
      multiLine: true,
    ).firstMatch(coverageArtifact('md'));
    final published = {
      for (final line in RegExp(
        r'^- (.+): (\d+) rows$',
        multiLine: true,
      ).allMatches(section![1]!))
        line[1]!: int.parse(line[2]!),
    };
    expect(published, counted);
  });

  test(
    'Community onboarding inventory records reproducible evidence and accounts for Intro navigation',
    () async {
      if (auditLiveCoverage) {
        final audit = await Process.run('timeout', [
          '--kill-after=5s',
          '120s',
          Platform.resolvedExecutable,
          'run',
          checker,
        ]);
        expect(audit.exitCode, 0, reason: '${audit.stdout}\n${audit.stderr}');
        expect(audit.stdout, contains('problems: 0'));
      }
      const evidence = 'packages/server/test/agent/parity/b11_pg_test.dart';
      const prompt = 'mcp.tentura_bring_network';
      const guide = 'route.post.mcp';
      const introId = 'screen.IntroScreen';
      final rows = inventoryRows(readInventory());
      final required = <String, InventoryJson>{};
      for (final id in [prompt, guide, introId]) {
        final matching = rows.where((row) => row['id'] == id);
        expect(matching, hasLength(1), reason: 'Inventory must list $id');
        required[id] = matching.single;
      }
      expect(required[prompt]!['status'], isIn(['full', 'partial']));
      expect(names(required[guide]!, 'tools'), contains('tentura_guide'));
      final intro = required[introId]!;
      final onboarding = rows.where(
        (row) => row['owner'] == 'B11' || required.containsKey(row['id']),
      );
      for (final row in onboarding) {
        expect(
          row['testPath'],
          contains(evidence),
          reason: 'Evidence for ${row['id']}',
        );
      }
      if (intro['status'] == 'missing') {
        expect(
          intro['owner'],
          allOf(isA<String>(), isNot(isEmpty), isNot('B11')),
          reason: 'Outstanding UI work must have a follow-up owner',
        );
      }
      if (intro['status'] == 'excluded') {
        expect(
          intro['exclusionReason'],
          isA<String>().having(
            (text) => text.trim(),
            'explanation',
            isNotEmpty,
          ),
        );
      }
      final section = RegExp(
        r'^### B11[^\n]*\n([\s\S]*?)(?=^#{1,3} |(?![\s\S]))',
        multiLine: true,
      ).firstMatch(coverageArtifact('md'));
      expect(
        section?.group(1),
        contains(evidence),
        reason: 'Published onboarding evidence',
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  group('Post tools document access, preserve schemas and defer media', () {
    const evidence = 'packages/server/test/agent/parity/b06_pg_test.dart';
    const draft = 'tentura_post_draft';
    const getPost = 'tentura_post_get';
    const list = 'tentura_post_list';
    const recipients = 'tentura_post_recipients';
    const publish = 'tentura_post_publish';
    const tools = [draft, getPost, list, recipients, publish];
    const actions = {
      'gql.MyPosts': [list],
      'gql.PostSummary': [getPost],
      'gql.PostUpdateDraft': [draft],
      'gql.PostPublish': [publish],
      'screen.PostCreateScreen': [draft, recipients, publish],
    };

    test(
      'each Post action points to its live tools, scopes and regression evidence; attachments stay with media',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final MapEntry(key: id, value: expected) in actions.entries) {
          final row = rows[id]!;
          expect(row['owner'], 'B06', reason: id);
          expect(row['status'], isIn(['partial', 'full']), reason: id);
          expect(row['testPath'], contains(evidence), reason: id);
          expect(names(row, 'tools'), containsAll(expected), reason: id);
          // A mixed screen needs both scopes, not either reduced grant alone.
          final scope = switch (id) {
            'screen.PostCreateScreen' => 'full',
            'gql.MyPosts' || 'gql.PostSummary' => 'tentura.read',
            _ => 'requests.write',
          };
          expect(names(row, 'visibleUnder'), contains(scope), reason: id);
          for (final tool in expected) {
            for (final field in ['inputSchema', 'outputSchema']) {
              expect(row[field], contains(tool), reason: '$id $field');
            }
          }
        }
        for (final id in [
          'gql.PostDraftAttachmentAdd',
          'gql.PostDraftAttachmentRemove',
        ]) {
          final row = rows[id]!;
          expect(row['owner'], 'M02', reason: id);
          expect(
            names(row, 'tools').where(tools.contains),
            isEmpty,
            reason: id,
          );
        }
      },
    );

    test(
      'the Post coverage section documents both grants and links each action to evidence',
      () {
        final md = coverageArtifact('md');
        final start = md.indexOf('### B06 ');
        expect(start, isNonNegative);
        final end = md.indexOf('\n### ', start + 1);
        final section = md.substring(start, end < 0 ? null : end);
        for (final item in [
          ...tools,
          'tentura.read',
          'requests.write',
          evidence,
          ...actions.keys,
        ]) {
          expect(section, contains(item));
        }
        for (final action in actions.keys) {
          expect(
            section,
            matches(RegExp('${RegExp.escape(action)}`? (partial|full)')),
          );
        }
      },
    );

    test(
      'Post coverage documents why agents neither address phantoms nor receive their personal links',
      () {
        final row = inventoryRows(
          readInventory(),
        ).singleWhere((row) => row['id'] == 'gql.PostPublish');
        expect(row['status'], 'partial');
        expect(names(row, 'tools'), unorderedEquals([publish]));
        expect(
          names(row, 'visibleUnder'),
          unorderedEquals(['full', 'requests.write']),
        );

        final md = coverageArtifact('md');
        final start = md.indexOf('### B06 ');
        expect(start, isNonNegative);
        final end = md.indexOf('\n### ', start + 1);
        final section = md.substring(start, end < 0 ? null : end);
        final denial = RegExp(
          r"\b(?:cannot|can['’]t|do(?:es)? not|must not|not|never|no|exclud\w*|unsupported|unavailable|out of scope)\b",
          caseSensitive: false,
        );
        for (final (source, text) in [
          ('manifest gap', row['gap']! as String),
          ('B06 section', section),
        ]) {
          final boundary = text
              .split(RegExp(r'[.!?]\s+|\n\s*\n'))
              .where(denial.hasMatch)
              .join(' ');
          expect(
            boundary,
            matches(RegExp(r'\bphantoms?\b', caseSensitive: false)),
            reason: '$source denies phantom recipients',
          );
          expect(
            boundary,
            matches(
              RegExp(
                r'\b(?:invitation|invite|personal|handover)[ -]+(?:links?|URLs?)\b',
                caseSensitive: false,
              ),
            ),
            reason: '$source denies handing links back',
          );
        }

        final snapshot =
            jsonDecode(
                  File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
                )
                as InventoryJson;
        final schema =
            beforeToolHelp(snapshot['tools']! as InventoryJson)[publish]!
                as InventoryJson;
        Object? canonical(Object? value) => switch (value) {
          final InventoryJson map => {
            for (final key in map.keys.toList()..sort())
              key: canonical(map[key]),
          },
          final List<Object?> items => items.map(canonical).toList(),
          _ => value,
        };
        final payload = jsonEncode(
          canonical([schema['inputSchema'], schema['outputSchema']]),
        );
        expect(
          sha256.convert(utf8.encode(payload)).toString(),
          'd4d26aabcc99dc480327725ebd51d8ecc58c29f223c47e1fac0920faeacf8361',
          reason: 'Existing Post publication tool schemas do not change',
        );
      },
    );

    test(
      'the frozen schemas add text-only Post tools without changing earlier contracts',
      () {
        final snapshot =
            jsonDecode(
                  File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
                )
                as InventoryJson;
        final registry = beforeTaxonomyRetirement(
          snapshot['tools']! as InventoryJson,
        );
        const fields = {
          draft: [
            'operation_id',
            'post_id',
            'body',
            'forward_policy',
            'lifetime_hours',
          ],
          getPost: ['post_id'],
          list: ['limit', 'cursor'],
          recipients: ['post_id'],
          publish: [
            'operation_id',
            'post_id',
            'body',
            'recipient_ids',
            'notes',
          ],
        };
        for (final tool in tools) {
          expect(registry, contains(tool));
          final schema = registry[tool]! as InventoryJson;
          final input = schema['inputSchema']! as InventoryJson;
          final properties = input['properties']! as InventoryJson;
          expect(properties.keys, containsAll(fields[tool]!), reason: tool);
          expect(
            properties.keys.where(
              (name) => RegExp(
                'attachment|media|image|file',
                caseSensitive: false,
              ).hasMatch(name),
            ),
            isEmpty,
          );
          expect(schema['outputSchema'], containsPair('type', 'object'));
        }

        // SHA-256 of each pre-Post [inputSchema, outputSchema] with sorted
        // object keys. Independent of reformatting, example calls and additions.
        Object? canonical(Object? value) => switch (value) {
          InventoryJson map => {
            for (final key in map.keys.toList()..sort())
              key: canonical(map[key]),
          },
          List<Object?> items => items.map(canonical).toList(),
          _ => value,
        };
        const legacy = {
          'tentura_attention':
              '3004c346ecf610d0ba83e244b337003efb26eb1546ca2d053d573ada6d55c888',
          'tentura_attention_ack':
              '2d6c038db91795b05e81abacd9fecb0eb568db4a4bae839bd9f3c64ef62d607b',
          'tentura_block':
              '7058fc840ce70d68e65d68208edef7eeb0f616b4fefe8438de23038a33c22646',
          'tentura_candidate_assess':
              '100651f76e4cc0a90cd4b91273826ab2627dfdbee5c59b4e1f39bca52c1dbb2c',
          'tentura_cant_help':
              'e0e0f6c044e7b281e4f7c2094b7b61487081144261603e73e0c2d8e74196af0a',
          'tentura_connect':
              '7058fc840ce70d68e65d68208edef7eeb0f616b4fefe8438de23038a33c22646',
          'tentura_contacts_check':
              '784b92a3dc15cef38f84e5481c9a88523a107d53b2a393de36d6e1352fb700e2',
          'tentura_disconnect':
              '7058fc840ce70d68e65d68208edef7eeb0f616b4fefe8438de23038a33c22646',
          'tentura_discussion_act':
              '905af83a342f0d8383e548cc56b13f04d5337b5d6188bf231eaba7cde582636f',
          'tentura_discussion_delete':
              '747ef93aa6cca1879a9be64a2f761274acf3115517988d5ccaa15a18666b80c9',
          'tentura_discussion_post':
              '815d0d2a7a346c835135777a73883ccf464394ded1b09db5c4b622b782cd476a',
          // Attachment filenames use the same untrusted-text envelope as body.
          'tentura_discussion_read':
              'b5f4662a29139cdda5c48f01d63708765d432a5f43df9dcd4e726736e832eeb4',
          'tentura_field_arrange':
              'e6a666ef516ac63c4cb0f38e74c6692b220265ce3196ed876d9f9232363463a7',
          'tentura_field_get':
              '8f57c1c29e7744f64c8a07e201d841aaceeb389162b4adcb80206903cf46d6b9',
          'tentura_field_pin':
              '36724ff5136316543f5eb74f439abf077c076708ef5dea2bcd461008b3d80d44',
          'tentura_field_restore':
              'd47194cfa9c1b44301b6cdb2cc103ae9bbf68db5d3883421f1e73c6823152670',
          'tentura_field_unpin':
              '77144953dd312740c1cf58423e788579d28f6b12705140cc7cbc895144aa8523',
          'tentura_guide':
              '0a0bb01180b30e57dec3c74ed55e0dedfad0f985083b565abf669c226c094c20',
          'tentura_invites_prepare':
              '08786b702b096c1c8f58038a69fdd7e436accc4bb5bbfde6c4e10a129f9140fc',
          'tentura_member_remove':
              'fd8bbb393a32fb7ee54a62b58006ed1c44c886886a66233bbc727768b0f58e39',
          'tentura_offer_accept':
              '6205bef52da06b8f07b079dfcc217f392a3e49eb176beec8affd3f302fd2802d',
          'tentura_offer_decline':
              'fd8bbb393a32fb7ee54a62b58006ed1c44c886886a66233bbc727768b0f58e39',
          'tentura_offer_help':
              '5203e8a4d2fd8267937dad344b9405244974e0fb20ac0bb826461b77968f3d4a',
          'tentura_offer_withdraw':
              '1c5043f6988e081dcc9044da2bbf6970fd702c5525b05861f76290686a0be6dc',
          'tentura_overview':
              '059332478615c1dc582b4f7a5cfb3b77a16a2962d619ea4f66d0657123dca246',
          'tentura_people_add':
              'b274ad701f9951c2b64d4009d153487976a230cee33256264d31e6c0d3f65e43',
          'tentura_people_context':
              '2b4c5b22167fb7926b319f7e62563cf1994c06a30e03d5d7575534a192f75e8f',
          'tentura_people_list':
              'fd7d3219589185ef515ceefb6bc70c674c76f8e4342d73d1906f37a6f60fb653',
          'tentura_person_explain_reachability':
              'f76fc4d6d98680050219e973afa3937efb6a192eb4afe5b463353ce830b228d1',
          'tentura_person_get':
              '2666b3ab6efe6f68768a12376d3945c2eb780f05cd10ebda1a2a03f915f7052f',
          'tentura_person_remove':
              'db3618effda09a6ce760ce7ecd78c905214d2bd9100c2f81bebca08db800b7a9',
          'tentura_person_tag_evidence':
              '1d0ac4ff56e547a7ab4b4e37f3490edf109c5ea49c11e516b8f604f3669241ff',
          'tentura_person_update':
              'c04a9b234f9d0ccfea2f000bfb78e4a22b33c377643d68f643e2ee215e3345c0',
          'tentura_profile_update':
              '63dd424e06a447a2e28bd8907330c623d851fdcce1fc8121e2e883cd7136ce84',
          'tentura_request_close':
              'c9ec02c66ce5f8d4600fb798c9fa453a78c63a5e7a1939f764872535787bfe3d',
          'tentura_request_discard':
              '588d2501ed30d854378286e50fc1bbf8f3e1d5907c6412cab9aac3ddd03891b9',
          'tentura_request_draft':
              '9bab003a5d1c757c6c9efc0eb5328f4b8944c4c114f458db89cfb005b0f5c801',
          'tentura_request_forward_candidates':
              'b7059e16594807d268bbcd170beca92bf05a9608081df01280623305750deb19',
          'tentura_request_get':
              '86f14e1f287f556fd3fc8696901965c2db127979ce0c8f6aabe0ca6df631f226',
          'tentura_request_publish':
              'e0e0f6c044e7b281e4f7c2094b7b61487081144261603e73e0c2d8e74196af0a',
          'tentura_request_reopen':
              'c9ec02c66ce5f8d4600fb798c9fa453a78c63a5e7a1939f764872535787bfe3d',
          'tentura_request_search':
              'dab7cb803d71acd2521c1d8caf611b17ac31966bcee9657a6ef2ca36bb808cd1',
          'tentura_request_share':
              'ffc0ca6e620da8ac49c5941b678554d70794cb7194abc5954ccb98575c36d111',
          'tentura_request_state':
              '41ee73a85bfcef049ed4756654705f126fab596904a07c7b7c6b14fc6187aa5d',
          'tentura_request_update':
              '508df758c72899dfb3c81d2ee421f97cd4c287468c11642f41f16031eb354731',
          'tentura_requests_list':
              'fe68e44cd7c23a2bfc7ec9f3166b41438f5b764a29bfd7362d3cbc42b0fab7eb',
          'tentura_share_cancel':
              'c8385f0c18df5a5778afacf4497c848175f74afae49ca6f27cfe4fcf63b9f874',
          'tentura_tags_apply':
              'c555748d1304a886ad772c672d940055ce476824c19a13e2de2166e9184db817',
          'tentura_tags_list':
              'c0984a3f33665fabbdca1d39c1077ed8fdd81b4fe0444216e49e4144de15942a',
          'tentura_ties_set':
              'cf7b5a37778ce30c6390212a200ebf945949c636ef8ded3691102786bac43cc9',
          'tentura_unblock':
              '7058fc840ce70d68e65d68208edef7eeb0f616b4fefe8438de23038a33c22646',
        };
        for (final MapEntry(key: name, value: expected) in legacy.entries) {
          final tool = registry[name]! as InventoryJson;
          final encoded = jsonEncode(
            canonical([
              _historicalInput(name, tool),
              _historicalOutput(name, tool),
            ]),
          );
          expect(
            sha256.convert(utf8.encode(encoded)).toString(),
            expected,
            reason: name,
          );
        }
      },
    );

    for (final language in ['en', 'ru']) {
      test(
        'the $language guide explains the Post workflow and deferred media support',
        () {
          final guides = Directory('assets/agent_guide/$language')
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.md'))
              .map((file) => file.readAsStringSync())
              .where((text) => tools.any(text.contains))
              .join('\n');
          for (final tool in tools) {
            expect(guides, contains(tool));
          }
          final media = language == 'en'
              ? r'media|attach|photo|image'
              : r'медиа|вложен|прикреп|фото|изображен';
          final deferred = language == 'en'
              ? r'later|not yet|not supported|unavailable|not available|future|M02|deferred|text.only'
              : r'позже|позднее|пока|недоступ|не поддерж|M02|только текст';
          // A separate media section may explain the text-only limitation.
          expect(
            guides,
            matches(RegExp(media, caseSensitive: false)),
            reason: 'Describe Post media or attachments',
          );
          expect(
            guides,
            matches(RegExp(deferred, caseSensitive: false)),
            reason: 'Explain that Post attachments are not available yet',
          );
        },
      );
    }
  });

  group('Request draft preparation evidence', () {
    const b05 = 'packages/server/test/agent/parity/b05_pg_test.dart';
    const draft = 'tentura_request_draft';
    const publish = 'tentura_request_publish';
    const discard = 'tentura_request_discard';
    const search = 'tentura_request_search';
    const rowTools = {
      'gql.BeaconCreate': [draft],
      'gql.BeaconUpdateDraft': [draft],
      'gql.BeaconPublish': [publish],
      'screen.BeaconCreateScreen': [draft, publish, discard],
    };

    test(
      'the inventory traces draft, edit, publish and discard to tools, schemas and the B05 entrypoint',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final MapEntry(key: id, value: tools) in rowTools.entries) {
          final row = rows[id];
          expect(row, isNotNull, reason: 'Missing $id in the action inventory');
          expect(row!['owner'], 'B05', reason: id);
          expect(row['status'], isIn(['full', 'partial']), reason: id);
          expect(names(row, 'tools'), containsAll(tools), reason: id);
          expect(names(row, 'visibleUnder'), contains('requests.write'));
          expect(row['testPath'], contains(b05), reason: id);
          for (final tool in tools) {
            for (final field in [
              'liveHandler',
              'inputSchema',
              'outputSchema',
            ]) {
              expect(row[field], contains(tool), reason: '$id $field');
            }
          }
        }
      },
    );

    test('the B05 section names every draft tool, its scope and evidence', () {
      final markdown = coverageArtifact('md');
      final start = markdown.indexOf('### B05 ');
      expect(start, isNonNegative, reason: 'No B05 section');
      final end = markdown.indexOf('\n### ', start + 1);
      final section = markdown.substring(start, end < 0 ? null : end);
      for (final tool in [draft, publish, discard, search]) {
        expect(section, contains('`$tool`'), reason: tool);
      }
      expect(section, contains('requests.write'));
      expect(section, matches(RegExp('Evidence:[^\\n]*${RegExp.escape(b05)}')));
    });

    test('the schema snapshot records discard and a taxonomy-free draft', () {
      final snapshot =
          jsonDecode(
                File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
              )
              as InventoryJson;
      final tools = snapshot['tools']! as InventoryJson;
      expect(tools, contains(discard), reason: 'Freeze the $discard schema');
      final input =
          (tools[discard]! as InventoryJson)['inputSchema']! as InventoryJson;
      expect(input['required'], contains('request_id'));
      final drafted =
          (tools[draft]! as InventoryJson)['inputSchema']! as InventoryJson;
      expect(drafted['required'], ['operation_id', 'title']);
      final fields = drafted['properties']! as InventoryJson;
      expect(
        fields.keys,
        containsAll(['operation_id', 'request_id', 'title', 'description']),
      );
      expect(fields, isNot(contains('needs')));
      expect(fields, isNot(contains('primary_need')));
    });

    // Words each guide uses for a draft and for a published Request.
    const wording = {
      'en': (draft: 'draft', published: 'publish'),
      'ru': (draft: 'черновик', published: 'опубликован'),
    };
    List<String> paragraphs(String language) => File(
      'assets/agent_guide/$language/requests.md',
    ).readAsStringSync().split(RegExp(r'\n\s*\n'));

    for (final language in ['en', 'ru']) {
      test(
        'the $language Request guide explains the draft timing fields together with the deadline day format',
        () {
          final timing = paragraphs(language).where(
            (p) => ['start_at', 'end_at', 'deadline_date'].every(p.contains),
          );
          expect(
            timing,
            isNotEmpty,
            reason:
                '$language guide: one passage must explain start_at, '
                'end_at and deadline_date together',
          );
          expect(
            timing.any((p) => p.contains('YYYY-MM-DD')),
            isTrue,
            reason: '$language guide: give the deadline_date format',
          );
        },
      );

      test(
        'the $language Request guide explains discarding a draft and that a published Request cannot be discarded',
        () {
          final words = wording[language]!;
          final passage = paragraphs(language).where(
            (p) =>
                p.contains('`$discard`') &&
                p.toLowerCase().contains(words.draft) &&
                p.toLowerCase().contains(words.published),
          );
          expect(
            passage,
            isNotEmpty,
            reason:
                '$language guide: one passage must name `$discard`, say '
                'it removes a draft and that a published Request is refused',
          );
        },
      );
    }
  });

  group('Request recipient selection', () {
    const tool = 'tentura_request_forward_candidates';
    const evidence = 'packages/server/test/agent/parity/b04_pg_test.dart';
    const actions = [
      'gql.ForwardCandidatesFetch',
      'gql.ForwardCandidateContextFetch',
      'screen.ForwardBeaconScreen',
    ];

    test(
      'the inventory traces both reads and the forward screen to the tool and schemas',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final id in actions) {
          final row = rows[id]!;
          expect(names(row, 'tools'), contains(tool), reason: id);
          // visibleUnder applies to every tool on a row. A read-only grant
          // cannot advertise the screen's write tool as well as its preview.
          expect(
            names(row, 'visibleUnder'),
            unorderedEquals([
              'full',
              if (id != 'screen.ForwardBeaconScreen') 'tentura.read',
            ]),
            reason: id,
          );
          expect(row['status'], isIn(['full', 'partial']), reason: id);
          for (final field in ['inputSchema', 'outputSchema']) {
            expect(row[field], contains(tool), reason: '$id $field');
          }
          expect(row['testPath'], contains(evidence), reason: id);
        }
        expect(
          names(rows['screen.ForwardBeaconScreen']!, 'tools'),
          contains('tentura_request_share'),
        );
      },
    );

    test(
      'the published coverage links candidate and context actions to regression evidence',
      () {
        final report = coverageArtifact('md');
        final start = report.indexOf('### B04 ');
        expect(start, isNonNegative);
        final end = report.indexOf('\n### ', start + 1);
        final section = report.substring(start, end < 0 ? null : end);
        for (final item in [tool, evidence, ...actions]) {
          expect(section, contains(item));
        }
      },
    );

    test(
      'candidate discovery is recorded beside the original share contract',
      () {
        final snapshot =
            jsonDecode(
                  File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
                )
                as InventoryJson;
        final tools = snapshot['tools']! as InventoryJson;
        final share = tools['tentura_request_share']! as InventoryJson;
        final input = share['inputSchema']! as InventoryJson;
        final output = share['outputSchema']! as InventoryJson;
        expect(input['required'], ['request_id', 'recipients']);
        expect(
          (input['properties']! as InventoryJson).keys,
          unorderedEquals([
            'request_id',
            'recipients',
            'notes',
            'preapprove',
            'operation_id',
            'confirm',
          ]),
        );
        expect(output['required'], [
          'delivered',
          'pending',
          'skipped',
          'performed_count',
        ]);
        expect(tools, contains(tool));
        final candidates = tools[tool]! as InventoryJson;
        expect(
          candidates['inputSchema'],
          containsPair('required', ['request_id']),
        );
        expect(candidates['outputSchema'], containsPair('type', 'object'));
        expect(candidates['legacyCalls'], contains(contains('request_id')));
      },
    );
  });

  test('Request state traces the read alongside frozen Request details', () {
    final snapshot =
        jsonDecode(
              File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
            )
            as InventoryJson;
    final tools = beforeToolHelp(snapshot['tools']! as InventoryJson);
    expect(tools['tentura_request_get'], {
      'inputSchema': {
        'type': 'object',
        'properties': {
          'request_id': {'type': 'string'},
        },
        'required': ['request_id'],
      },
      'outputSchema': {
        'type': 'object',
        'required': ['id', 'title', 'description'],
      },
      'legacyCalls': [
        {'request_id': 'B0a1b2c3d4e5f'},
      ],
    });
    const name = 'tentura_request_state';
    final rows = inventoryRows(readInventory()).where(
      (row) => names(row, 'tools').contains(name),
    );
    expect(rows, isNotEmpty, reason: 'Missing $name in the action inventory');
    expect(
      rows,
      contains(
        allOf(
          containsPair('owner', 'B01'),
          containsPair('visibleUnder', contains('tentura.read')),
          containsPair('inputSchema', contains(name)),
          containsPair('outputSchema', contains(name)),
          containsPair(
            'testPath',
            anyOf(
              'packages/server/test/agent/mcp/mcp_request_state_pg_test.dart',
              'packages/server/test/agent/parity/b01_pg_test.dart',
            ),
          ),
        ),
      ),
    );
  });

  test('Request search is traced on the Request list and screen rows', () {
    const name = 'tentura_request_search';
    const b02 = 'packages/server/test/agent/parity/b02_pg_test.dart';
    final rows = {
      for (final row in inventoryRows(readInventory())) row['id']: row,
    };
    for (final id in [
      'gql.BeaconsFetchByUserId',
      'screen.BeaconScreen',
      'screen.InvolvedBeaconScreen',
    ]) {
      final row = rows[id];
      expect(row, isNotNull, reason: 'Missing $id in the action inventory');
      expect(names(row!, 'tools'), contains(name), reason: id);
      // The existing list stays traced beside the search.
      expect(names(row, 'tools'), contains('tentura_requests_list'));
      // The row may list the B02 entrypoint beside earlier evidence.
      expect(row['testPath'], contains(b02), reason: id);
      expect(row['status'], isIn(statuses), reason: id);
      expect(row['inputSchema'], contains(name), reason: id);
      expect(row['outputSchema'], contains(name), reason: id);
      expect(row['liveHandler'], contains(name), reason: id);
    }
    final snapshot =
        jsonDecode(
              File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
            )
            as InventoryJson;
    final tools = snapshot['tools']! as InventoryJson;
    expect(tools, contains(name), reason: 'Freeze the $name schema');
    final frozen = tools[name]! as InventoryJson;
    expect(
      ((frozen['inputSchema']! as InventoryJson)['properties']!
              as InventoryJson)
          .keys,
      containsAll(['query', 'status', 'relation', 'limit', 'cursor']),
    );
    expect(
      (frozen['outputSchema']! as InventoryJson)['required'],
      containsAll(['items', 'nextCursor']),
    );
    // The existing list contract stays frozen, including the pagination help.
    expect(tools['tentura_requests_list'], {
      'inputSchema': {
        'type': 'object',
        'properties': {
          'cursor': {
            'type': 'string',
            'description':
                'Opaque next cursor from this tool with the same filters; omit for the first page.',
          },
          'limit': {
            'type': 'integer',
            'minimum': 1,
            'maximum': 100,
            'description': 'Page size; default 50. 1–100.',
          },
        },
      },
      'outputSchema': {
        'type': 'object',
        'required': ['items', 'nextCursor'],
      },
      'legacyCalls': [<String, Object?>{}],
    });
    expect(coverageArtifact('md'), contains(name));
  });

  group('People reachability and batch context evidence', () {
    const reachability = 'tentura_person_explain_reachability';
    const context = 'tentura_people_context';
    const b03 = 'packages/server/test/agent/parity/b03_pg_test.dart';

    test('both people reads have read-only action descriptors', () {
      final actions = actionDescriptors(readInventory());
      for (final name in [reachability, context]) {
        expect(actions, contains(name), reason: 'Missing $name descriptor');
        final descriptor = actions[name]!;
        expect(descriptor['kind'], 'read', reason: name);
        expect(descriptor['scopes'], ['tentura.read'], reason: name);
        expect(descriptor['restrictions'], contains('scope'), reason: name);
        expect(
          descriptor['reasonCodes'],
          allOf(isA<List<Object?>>(), contains('person_unavailable')),
          reason: name,
        );
      }
    });

    test('the profile and people-context rows trace the new reads', () {
      final rows = {
        for (final row in inventoryRows(readInventory())) row['id']: row,
      };
      // Each row names the read that covers it: mutual-connection context is
      // what reachability reports; the batch summary carries shared work.
      expect(rows, isNot(contains('gql.PersonTopCapabilitiesBatch')));
      const covering = {
        'gql.PersonFriendContextBatch': [reachability],
        'gql.PersonSharedContexts': [context],
        'gql.ProfileCoCommitted': [context],
        'gql.BeaconsInvolvedWithAuthor': [context],
        'gql.UserFetchById': <String>[],
        'screen.ProfileViewScreen': <String>[],
      };
      final cited = <String>{};
      for (final MapEntry(key: id, value: required) in covering.entries) {
        final row = rows[id];
        expect(row, isNotNull, reason: 'Missing $id in the action inventory');
        final tools = names(row!, 'tools');
        for (final tool in required) {
          expect(tools, contains(tool), reason: '$id is covered by $tool');
        }
        expect(
          tools.where({reachability, context}.contains),
          isNotEmpty,
          reason: '$id names no B03 read',
        );
        cited.addAll(tools.where({reachability, context}.contains));
        for (final tool in tools.where({reachability, context}.contains)) {
          expect(row['liveHandler'], contains(tool), reason: id);
          expect(row['inputSchema'], contains(tool), reason: id);
          expect(row['outputSchema'], contains(tool), reason: id);
        }
        expect(names(row, 'visibleUnder'), contains('tentura.read'));
        expect(row['status'], isIn(['full', 'partial']), reason: id);
        expect(row['testPath'], contains(b03), reason: id);
      }
      expect(cited, {reachability, context});
      // The dossier stays traced beside the new reads.
      for (final id in ['gql.UserFetchById', 'screen.ProfileViewScreen']) {
        expect(names(rows[id]!, 'tools'), contains('tentura_person_get'));
      }
    });

    test('the B03 section names both reads and their evidence', () {
      final markdown = coverageArtifact('md');
      final start = markdown.indexOf('### B03 ');
      expect(start, isNonNegative, reason: 'No B03 section');
      final end = markdown.indexOf('\n### ', start + 1);
      final section = markdown.substring(start, end < 0 ? null : end);
      expect(section, contains(reachability));
      expect(section, contains(context));
      expect(section, contains(b03));
      // Like the B02 section: an Evidence line pointing at the parity test,
      // and an explicit statement of what is still partial.
      expect(section, matches(RegExp('Evidence:[^\\n]*${RegExp.escape(b03)}')));
      expect(section, matches(RegExp(r'Still partial:\s*\S')));
    });

    test('existing people reads keep their frozen schemas', () {
      final snapshot =
          jsonDecode(
                File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
              )
              as InventoryJson;
      final tools = beforeToolHelp(snapshot['tools']! as InventoryJson);
      expect(tools['tentura_person_get'], {
        'inputSchema': {
          'type': 'object',
          'properties': {
            'person_id': {'type': 'string'},
          },
          'required': ['person_id'],
        },
        'outputSchema': {
          'type': 'object',
          'required': ['id', 'displayName'],
          'oneOf': [
            {
              'required': ['ties'],
            },
            {
              'required': ['ownerDisplayName'],
              'maxProperties': 3,
            },
          ],
        },
        'legacyCalls': [
          {'person_id': 'U0a1b2c3d4e5f'},
        ],
      });
      expect(tools['tentura_people_list'], {
        'inputSchema': {
          'type': 'object',
          'properties': {
            'tag': {'type': 'string'},
            'kind': {
              'enum': ['user', 'phantom'],
            },
            'status': {
              'enum': ['none', 'live', 'merged'],
            },
            'query': {'type': 'string'},
            'cursor': {'type': 'string'},
            'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100},
          },
        },
        'outputSchema': {
          'type': 'object',
          'required': ['people', 'nextCursor'],
        },
        'legacyCalls': [<String, Object?>{}],
      });
      expect(tools['tentura_candidate_assess'], {
        'inputSchema': {
          'type': 'object',
          'properties': {
            'request_id': {'type': 'string'},
            'user_id': {'type': 'string'},
          },
          'required': ['request_id', 'user_id'],
        },
        'outputSchema': {
          'type': 'object',
          'required': [
            'familiarity',
            'reasons',
            'flags',
            'offer',
            'preapproved',
          ],
        },
        'legacyCalls': [
          {'request_id': 'B0a1b2c3d4e5f', 'user_id': 'U0a1b2c3d4e5f'},
        ],
      });
    });
  });

  group('Personal invitation evidence', () {
    const b08 = 'packages/server/test/agent/parity/b08_pg_test.dart';
    const prepare = 'tentura_invites_prepare';
    const share = 'tentura_request_share';
    const rowTools = {
      'gql.PhantomInviteEnsure': (tool: prepare, scope: 'people.write'),
      'gql.ForwardBeacon': (tool: share, scope: 'requests.write'),
    };

    test(
      'the invite link and share actions trace to their tools and the B08 entrypoint',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final MapEntry(key: id, value: (:tool, :scope))
            in rowTools.entries) {
          final row = rows[id];
          expect(row, isNotNull, reason: 'Missing $id in the action inventory');
          expect(row!['owner'], 'B08', reason: id);
          expect(row['status'], isIn(['full', 'partial']), reason: id);
          expect(names(row, 'tools'), contains(tool), reason: id);
          expect(names(row, 'visibleUnder'), contains(scope), reason: id);
          for (final field in ['liveHandler', 'inputSchema', 'outputSchema']) {
            expect(row[field], contains(tool), reason: '$id $field');
          }
          expect(row['testPath'], contains(b08), reason: id);
        }
      },
    );

    test(
      'the B08 section names both invitation tools, their scopes and evidence',
      () {
        final markdown = coverageArtifact('md');
        final start = markdown.indexOf('### B08 ');
        expect(start, isNonNegative, reason: 'No B08 section');
        final end = markdown.indexOf('\n### ', start + 1);
        final section = markdown.substring(start, end < 0 ? null : end);
        for (final tool in [prepare, share]) {
          expect(section, contains('`$tool`'), reason: tool);
        }
        expect(section, contains('people.write'));
        expect(section, contains('requests.write'));
        expect(
          section,
          matches(RegExp('Evidence:[^\\n]*${RegExp.escape(b08)}')),
        );
      },
    );

    test(
      'the schema snapshot describes link binding, pending shares, redemption and replay',
      () {
        final tools =
            (jsonDecode(
                      File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
                    )
                    as InventoryJson)['tools']!
                as InventoryJson;
        InventoryJson at(Object? node, List<String> path) {
          var value = node;
          for (final key in path) {
            value = (value! as InventoryJson)[key];
          }
          return value! as InventoryJson;
        }

        String describe(Object? property) =>
            ((property! as InventoryJson)['description'] as String?) ?? '';

        final prepared = tools[prepare]! as InventoryJson;
        final item = at(prepared, [
          'outputSchema',
          'properties',
          'results',
          'items',
          'properties',
        ]);
        final reason = describe(item['reason']);
        for (final outcome in ['joining', 'merged', 'not_found']) {
          expect(reason, contains(outcome), reason: '$prepare reason');
        }
        expect(
          describe(item['link']),
          contains(share),
          reason: '$prepare link: say it is the link a pending share returned',
        );

        final shared = tools[share]! as InventoryJson;
        final pending = at(shared, [
          'outputSchema',
          'properties',
          'pending',
          'items',
          'properties',
        ]);
        expect(
          describe(pending['invite_link']),
          allOf(contains('?r='), contains(prepare)),
          reason:
              '$share invite_link: say it carries the Request and is the '
              'same personal link $prepare returns',
        );

        for (final (name, tool) in [(prepare, prepared), (share, shared)]) {
          final key = describe(
            at(tool, ['inputSchema', 'properties'])['operation_id'],
          ).toLowerCase();
          expect(
            key,
            allOf(contains('replay'), contains('current')),
            reason: '$name operation_id: say a replay returns the current link',
          );
        }
      },
    );

    List<String> paragraphs(String language) => File(
      'assets/agent_guide/$language/people-not-on-tentura.md',
    ).readAsStringSync().split(RegExp(r'\n\s*\n'));

    // Words each guide must use to explain the outcome, not only name it.
    final explain = {
      'en': (
        accepted: RegExp('accept', caseSensitive: false),
        current: RegExp('current link', caseSensitive: false),
        same: RegExp('same link', caseSensitive: false),
      ),
      'ru': (
        accepted: RegExp('принял|принят', caseSensitive: false),
        current: RegExp('текущ[а-я]* ссылк', caseSensitive: false),
        same: RegExp(
          'т(у|а|ой) же (персональн[а-я]* )?ссылк',
          caseSensitive: false,
        ),
      ),
    };

    for (final language in ['en', 'ru']) {
      final words = explain[language]!;
      test(
        'the $language guide for people not on Tentura explains that an accepted link reports joining then merged and that a replay returns the current link',
        () {
          final outcomes = paragraphs(language).where(
            (p) =>
                [
                  '`$prepare`',
                  '`joining`',
                  '`merged`',
                  'operation_id',
                ].every(p.contains) &&
                p.contains(words.accepted) &&
                p.contains(words.current),
          );
          expect(
            outcomes,
            isNotEmpty,
            reason:
                '$language guide: one passage must say that after the link '
                'is accepted `$prepare` reports `joining` and then `merged`, '
                'and that an operation_id replay returns the current link',
          );
        },
      );

      test(
        'the $language guide for people not on Tentura explains that a pending share link carries the Request and is the same personal link',
        () {
          final binding = paragraphs(language).where(
            (p) =>
                [
                  '`$share`',
                  '`pending`',
                  '`invite_link`',
                  '`$prepare`',
                  '?r=',
                ].every(p.contains) &&
                p.contains(words.same),
          );
          expect(
            binding,
            isNotEmpty,
            reason:
                '$language guide: one passage must explain that a pending '
                'share link from `$share` carries the Request (?r=) and is '
                'the same personal link `$prepare` returns',
          );
        },
      );
    }
  });

  group('Organizing invited people evidence', () {
    const b09 = 'packages/server/test/agent/parity/b09_pg_test.dart';
    const tagsApply = 'tentura_tags_apply';
    const personUpdate = 'tentura_person_update';
    const arrange = 'tentura_field_arrange';
    const restore = 'tentura_field_restore';
    const rowTools = {
      'gql.PersonTagCreate': (tool: tagsApply, scope: 'people.write'),
      'gql.PersonTagMembersApply': (tool: tagsApply, scope: 'people.write'),
      'gql.PhantomUpdate': (tool: personUpdate, scope: 'people.write'),
      'gql.ConstellationAnchorsApply': (tool: arrange, scope: 'field.write'),
      'gql.ConstellationLayoutSnapshotRestore': (
        tool: restore,
        scope: 'field.write',
      ),
    };

    test(
      'the tag, person, arrangement and restore actions trace to their tools and the organizing regression entrypoint',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final MapEntry(key: id, value: (:tool, :scope))
            in rowTools.entries) {
          final row = rows[id];
          expect(row, isNotNull, reason: 'Missing $id in the action inventory');
          expect(row!['status'], isIn(['full', 'partial']), reason: id);
          expect(names(row, 'tools'), contains(tool), reason: id);
          expect(names(row, 'visibleUnder'), contains(scope), reason: id);
          for (final field in ['liveHandler', 'inputSchema', 'outputSchema']) {
            expect(row[field], contains(tool), reason: '$id $field');
          }
          // These actions now have dedicated lifecycle and Field suites.
          final evidence = id == 'gql.PhantomUpdate'
              ? 'packages/server/test/agent/parity/n02_pg_test.dart'
              : 'packages/server/test/agent/parity/n03_pg_test.dart';
          expect(row['testPath'], evidence, reason: id);
        }
      },
    );

    test(
      'the coverage markdown section names the organizing tools, scopes, conflict and evidence path',
      () {
        final markdown = coverageArtifact('md');
        final start = markdown.indexOf('### B09 ');
        expect(start, isNonNegative, reason: 'No B09 section');
        final end = markdown.indexOf('\n### ', start + 1);
        final section = markdown.substring(start, end < 0 ? null : end);
        for (final tool in [tagsApply, personUpdate, arrange, restore]) {
          expect(section, contains('`$tool`'), reason: tool);
        }
        expect(section, contains('people.write'));
        expect(section, contains('field.write'));
        expect(section, contains('`unpinned_only`'));
        expect(section, contains('`conflict`'));
        expect(
          section,
          matches(RegExp('Evidence:[^\\n]*${RegExp.escape(b09)}')),
        );
      },
    );

    List<String> paragraphs(String language) => File(
      'assets/agent_guide/$language/tags-and-field.md',
    ).readAsStringSync().split(RegExp(r'\n\s*\n'));

    // A statement holds when one sentence of a passage says all its parts.
    bool says(String passage, List<RegExp> parts) => passage
        .split(RegExp(r'(?<=[.!?;])\s+'))
        .any((sentence) => parts.every(sentence.contains));

    // Each guide must state the rule, not only name the tool.
    RegExp ci(String pattern) => RegExp(pattern, caseSensitive: false);
    final statements = {
      'en': (
        invited: ci('invit'),
        overlap: ci('more than one tag|several tags|overlapping tags'),
        privateNote: ci('private note'),
        pinned: ci('pinned|pins'),
        staysPut: ci(
          'stay|keep|remain|unchanged|in place|(do|does|will) not move|never move',
        ),
        preview: ci(r'\bpreview'),
        stale: ci(r'\bstale\b|\boutdated\b|out of date'),
        restoring: ci(r'\brestor'),
        keep: ci(
          [
            '(do|does|will) not (delete|remove|change|undo|touch)',
            r'never (delete|remove|change|undo|touch)e?s?\b',
          ].join('|'),
        ),
        tags: ci(r'\btags?\b'),
        notes: ci(r'\bnotes?\b'),
        later: ci(
          '(after|since) the snapshot|(made|added|edited|written) later',
        ),
      ),
      'ru': (
        invited: ci('приглаш'),
        overlap: ci('нескольк[а-я]* метк|пересекающ[а-я]* метк'),
        privateNote: ci('личн[а-я]* заметк|приватн[а-я]* заметк'),
        pinned: ci('закреп'),
        staysPut: ci(
          'оста[её]тся|остаются|на месте|не сдвига|не перемещ|сохраня',
        ),
        preview: ci('предпросмотр|превью'),
        stale: ci('устаревш|устарел'),
        restoring: ci('восстанов'),
        keep: ci('не удаля|не меня|не трога|не затрагива|не отменя'),
        tags: ci('метк'),
        notes: ci('заметк'),
        later: ci('после снимка|(сделан|добавлен|изменён|изменен)[а-я]* позже'),
      ),
    };

    for (final language in ['en', 'ru']) {
      final rule = statements[language]!;

      test(
        'the $language Field guide explains organizing invited people with overlapping tags and private notes',
        () {
          final passage = paragraphs(language).where(
            (p) =>
                ['`$tagsApply`', '`$personUpdate`'].every(p.contains) &&
                says(p, [rule.invited]) &&
                says(p, [rule.overlap]) &&
                says(p, [rule.privateNote]),
          );
          expect(
            passage,
            isNotEmpty,
            reason:
                '$language guide: one passage must say how to put invited '
                'people in overlapping tags with `$tagsApply` and keep a '
                'private note with `$personUpdate`',
          );
        },
      );

      test(
        'the $language Field guide explains that arranging keeps pinned people in place and refuses a stale preview as a conflict',
        () {
          final passage = paragraphs(language).where(
            (p) =>
                ['`$arrange`', '`unpinned_only`'].every(p.contains) &&
                says(p, [rule.pinned, rule.staysPut]) &&
                says(p, [RegExp('`conflict`'), rule.stale, rule.preview]),
          );
          expect(
            passage,
            isNotEmpty,
            reason:
                '$language guide: one passage must say `$arrange` with '
                '`unpinned_only` leaves pinned people where they are, and in '
                'one sentence that a stale preview is refused with `conflict`',
          );
        },
      );

      test(
        'the $language Field guide explains that restoring a snapshot keeps tags and notes made later',
        () {
          final passage = paragraphs(language).where(
            (p) =>
                p.contains('`$restore`') &&
                says(p, [
                  rule.restoring,
                  rule.keep,
                  rule.tags,
                  rule.notes,
                  rule.later,
                ]),
          );
          expect(
            passage,
            isNotEmpty,
            reason:
                '$language guide: one sentence must say that restoring with '
                '`$restore` does not delete or change tags and notes made '
                'after the snapshot',
          );
        },
      );
    }
  });

  group('Resuming onboarding evidence', () {
    const b10 = 'packages/server/test/agent/parity/b10_pg_test.dart';
    const resume = 'tentura_onboarding_resume';
    const row = 'mcp.$resume';
    const writeScopes = ['people.write', 'field.write', 'requests.write'];
    const statuses = ['done', 'pending', 'changed', 'conflict', 'unavailable'];
    const interventions = [
      'confirmation_required',
      'conflict',
      'person_unavailable',
      'check_external_draft',
    ];

    test(
      'the resume tool is an inventoried action with its write scopes and reason codes',
      () {
        final actions = readInventory()['actions']! as InventoryJson;
        final action = actions[resume] as InventoryJson?;
        expect(action, isNotNull, reason: 'No $resume action descriptor');
        expect(
          (action!['scopes']! as List<Object?>).cast<String>(),
          containsAll(writeScopes),
        );
        expect(
          (action['reasonCodes']! as List<Object?>).cast<String>(),
          containsAll([
            'rate_limited',
            'cap_reached',
            'operation_in_progress',
            'confirmation_required',
            'conflict',
            'person_unavailable',
            'check_external_draft',
          ]),
        );
        expect(
          documentedReasonCodes(readInventory()),
          containsAll(
            (action['reasonCodes']! as List<Object?>).cast<String>(),
          ),
        );
      },
    );

    test(
      'the resume tool has an inventory row with its status, live handler, schemas and the resume regression entrypoint',
      () {
        final rows = {
          for (final r in inventoryRows(readInventory())) r['id']: r,
        };
        final entry = rows[row];
        expect(
          entry,
          isNotNull,
          reason: 'Missing $row in the action inventory',
        );
        expect(entry!['status'], isIn(['full', 'partial']));
        if (entry['status'] != 'full') expect(entry['owner'], 'B10');
        expect(names(entry, 'tools'), [resume]);
        expect(names(entry, 'visibleUnder'), contains('full'));
        expect(
          entry['liveHandler'],
          contains('packages/server/lib/api/controllers/mcp/'),
        );
        for (final field in ['inputSchema', 'outputSchema']) {
          expect(entry[field], contains(resume), reason: field);
        }
        for (final scope in writeScopes) {
          expect(entry['authorization'], contains(scope), reason: scope);
        }
        expect(entry['testPath'], contains(b10));
      },
    );

    test(
      'the coverage markdown has a B10 section naming the resume tool, its status, scopes, statuses and evidence path',
      () {
        final markdown = coverageArtifact('md');
        // Any heading level naming B10; the section runs to the next heading
        // of the same or a higher level.
        final heading = RegExp(
          r'^(#{2,4}) [^\n]*\bB10\b',
          multiLine: true,
        ).firstMatch(markdown);
        expect(heading, isNotNull, reason: 'No B10 section');
        final level = heading!.group(1)!.length;
        final next = RegExp(
          '^#{1,$level} ',
          multiLine: true,
        ).allMatches(markdown).where((m) => m.start > heading.start);
        final section = markdown.substring(
          heading.start,
          next.isEmpty ? null : next.first.start,
        );
        expect(section, contains('`$resume`'));
        expect(
          section,
          matches(RegExp('${RegExp.escape(row)}`? (partial|full)')),
          reason: 'the inventory status of $row',
        );
        for (final scope in writeScopes) {
          expect(section, contains(scope), reason: scope);
        }
        for (final word in [
          '`run_key`',
          '`item_key`',
          '`intervention`',
          for (final status in statuses) '`$status`',
          for (final code in interventions) '`$code`',
        ]) {
          expect(section, contains(word), reason: word);
        }
        expect(section, contains(b10), reason: 'evidence path');
      },
    );

    test(
      'the frozen schemas add the resume tool and keep every earlier tool name and payload',
      () {
        final snapshot =
            jsonDecode(
                  File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
                )
                as InventoryJson;
        final registry = beforeTaxonomyRetirement(
          snapshot['tools']! as InventoryJson,
        );
        final added = registry[resume] as InventoryJson?;
        expect(added, isNotNull, reason: 'No frozen schema for $resume');
        expect(added!['inputSchema'], containsPair('type', 'object'));
        expect(added['outputSchema'], containsPair('type', 'object'));

        Object? canonical(Object? value) => switch (value) {
          final InventoryJson map => {
            for (final key in map.keys.toList()..sort())
              key: canonical(map[key]),
          },
          final List<Object?> items => items.map(canonical).toList(),
          _ => value,
        };
        // The 56 tools frozen before onboarding resume (with the reviewed
        // person_get shared entry, the discussion_read filename envelope and the
        // additive conversation-action and Fact quote fields of discussion_post and
        // discussion_act),
        // and SHA-256 of their
        // sorted-key [inputSchema, outputSchema] pairs together.
        const earlier =
            'tentura_attention,tentura_attention_ack,tentura_block,'
            'tentura_candidate_assess,tentura_cant_help,tentura_connect,'
            'tentura_contacts_check,tentura_disconnect,tentura_discussion_act,'
            'tentura_discussion_delete,tentura_discussion_post,'
            'tentura_discussion_read,tentura_field_arrange,tentura_field_get,'
            'tentura_field_pin,tentura_field_restore,tentura_field_unpin,'
            'tentura_guide,tentura_invites_prepare,tentura_member_remove,'
            'tentura_offer_accept,tentura_offer_decline,tentura_offer_help,'
            'tentura_offer_withdraw,tentura_overview,tentura_people_add,'
            'tentura_people_context,tentura_people_list,'
            'tentura_person_explain_reachability,tentura_person_get,'
            'tentura_person_remove,tentura_person_tag_evidence,'
            'tentura_person_update,tentura_post_draft,tentura_post_get,'
            'tentura_post_list,tentura_post_publish,tentura_post_recipients,'
            'tentura_profile_update,tentura_request_close,'
            'tentura_request_discard,tentura_request_draft,'
            'tentura_request_forward_candidates,tentura_request_get,'
            'tentura_request_publish,tentura_request_reopen,'
            'tentura_request_search,tentura_request_share,'
            'tentura_request_state,tentura_request_update,'
            'tentura_requests_list,tentura_share_cancel,tentura_tags_apply,'
            'tentura_tags_list,tentura_ties_set,tentura_unblock';
        const digest =
            '7897368ad60b60c29b7fc7aab349022d0004529392b903fcb2d063f47d1183d7';
        final tools = earlier.split(',');
        expect(registry.keys, containsAll(tools));
        final frozen = {
          for (final name in tools)
            name: canonical([
              _historicalInput(name, registry[name]! as InventoryJson),
              _historicalOutput(name, registry[name]! as InventoryJson),
            ]),
        };
        expect(
          sha256.convert(utf8.encode(jsonEncode(frozen))).toString(),
          digest,
        );
      },
    );

    RegExp ci(String pattern) => RegExp(pattern, caseSensitive: false);
    final rules = {
      'en': (
        resume: ci(r'\bresum'),
        later: ci('24 hours|another session|later session|next session'),
        external: ci('external draft|draft (outcome|id)'),
        check: ci('check (it )?(first|before)|before retrying'),
      ),
      'ru': (
        resume: ci('возобнов|продолж'),
        later: ci('24 час|другой сессии|следующей сессии|позже'),
        external: ci('внешн[а-я]* черновик'),
        check: ci('провер[а-я]* (сначала|перед)|прежде чем повтор'),
      ),
    };

    // Guide text split at headings: one section per topic.
    List<String> guideSections(String language) => [
      for (final file in Directory('assets/agent_guide/$language').listSync())
        if (file is File && file.path.endsWith('.md'))
          ...file.readAsStringSync().split(RegExp(r'\n(?=#{1,4} )')),
    ];

    for (final language in ['en', 'ru']) {
      test(
        'the $language guide explains resuming a run, its item statuses and intervention codes',
        () {
          final rule = rules[language]!;
          final sections = guideSections(
            language,
          ).where((s) => s.contains('`$resume`')).toList();
          expect(sections, isNotEmpty, reason: '$language: $resume');
          final resuming = sections.where(
            (s) =>
                rule.resume.hasMatch(s) &&
                rule.later.hasMatch(s) &&
                [
                  // Resuming means calling again with the same keys.
                  '`run_key`',
                  '`item_key`',
                  for (final status in statuses) '`$status`',
                  for (final code in interventions) '`$code`',
                ].every(s.contains),
          );
          expect(
            resuming,
            isNotEmpty,
            reason:
                '$language: one section with $resume explains resuming later, '
                'every status ($statuses) and intervention ($interventions)',
          );
        },
      );

      test(
        'the $language guide explains checking an unknown external draft before retrying',
        () {
          final rule = rules[language]!;
          final passages = [
            for (final section in guideSections(language))
              ...section.split(RegExp(r'\n\s*\n')),
          ];
          final external = passages.where(
            (p) =>
                rule.external.hasMatch(p) &&
                rule.check.hasMatch(p) &&
                p.contains('`check_external_draft`'),
          );
          expect(
            external,
            isNotEmpty,
            reason: '$language: unknown external draft outcome',
          );
        },
      );
    }
  });

  group('Statement and feedback operations', () {
    const suite =
        'packages/server/test/statement_search/m01_consent_tools_pg_test.dart';
    // Each operation of the app with the tools that replace it for an
    // assistant. Consent has none.
    const provided = {
      'statementOwnList': ['tentura_statements_own'],
      'statementSharedRequests': ['tentura_statement_shared_requests'],
      'statementReviewList': ['tentura_statement_reviews'],
      'statementReviewDetail': ['tentura_statement_reviews'],
      'statementResponseDetail': ['tentura_statement_response'],
      'statementProfileList': ['tentura_person_statements'],
      'statementSubmit': ['tentura_statement_submit'],
      'statementEdit': ['tentura_statement_edit'],
      'statementWithdraw': ['tentura_statement_withdraw'],
      'statementRemove': ['tentura_statement_remove'],
      'statementReport': ['tentura_statement_report'],
      'statementResponseReport': ['tentura_statement_report'],
      'feedbackPromptDetail': ['tentura_feedback_prompt'],
      'feedbackPromptLater': ['tentura_feedback_prompt_later'],
      'feedbackPromptDismiss': ['tentura_feedback_prompt_dismiss'],
      'feedbackPromptUndo': ['tentura_feedback_prompt_undo'],
    };
    const writes = {
      'tentura_statement_submit',
      'tentura_statement_edit',
      'tentura_statement_withdraw',
      'tentura_statement_remove',
      'tentura_statement_report',
    };

    /// The rows about a server [operation], however the row is named.
    List<InventoryJson> rowsAbout(String operation) {
      final named = RegExp('\\b$operation\\b', caseSensitive: false);
      final rows = [
        for (final row in inventoryRows(readInventory()))
          if ([
            'id',
            'action',
            'operation',
            'inputSchema',
            'outputSchema',
          ].any((field) => named.hasMatch('${row[field]}')))
            row,
      ];
      expect(rows, isNotEmpty, reason: 'No row covers $operation');
      return rows;
    }

    for (final MapEntry(key: operation, value: tools) in provided.entries) {
      test('$operation lists its tool, grant and evidence', () {
        final rows = rowsAbout(operation).where(
          (row) => names(row, 'tools').toSet().containsAll(tools),
        );
        expect(rows, isNotEmpty, reason: '$operation is not mapped to $tools');
        for (final row in rows) {
          expect(row['status'], isIn(['full', 'partial']));
          expect(row['testPath'], contains(suite));
          final grants = names(row, 'visibleUnder');
          expect(grants, contains('full'));
          final write = tools.any(writes.contains);
          expect(
            grants,
            contains(write ? 'people.write' : 'tentura.read'),
          );
          if (write) expect(grants, isNot(contains('tentura.read')));
        }
      });
    }

    for (final operation in ['statementDecide', 'statementPublish']) {
      test('$operation is excluded because consent is given in person', () {
        for (final row in rowsAbout(operation)) {
          expect(row['status'], 'excluded');
          expect(names(row, 'tools'), isEmpty);
          expect(
            row['exclusionReason'],
            isA<String>().having(
              (reason) => reason.toLowerCase(),
              'explanation of whose consent it is',
              matches('consent|approv|themsel|in person|first-party'),
            ),
          );
        }
        final paragraphs = coverageArtifact('md')
            .split(RegExp(r'\n\s*\n'))
            .where((text) => text.contains(operation))
            .join('\n')
            .toLowerCase();
        expect(
          paragraphs,
          matches('exclu'),
          reason: 'The coverage report must say that $operation is excluded',
        );
      });
    }

    test('the two exclusions do not share one generic reason', () {
      final reasons = {
        for (final operation in ['statementDecide', 'statementPublish'])
          for (final row in rowsAbout(operation)) row['exclusionReason'],
      };
      expect(
        reasons,
        everyElement(isA<String>().having((r) => r.trim(), 'text', isNotEmpty)),
      );
      expect(reasons, hasLength(greaterThan(1)));
    });

    test('the frozen schemas hold every new tool and no way to consent', () {
      final snapshot =
          jsonDecode(File('$plans/mcp-legacy-schemas.json').readAsStringSync())
              as InventoryJson;
      final registry = snapshot['tools']! as InventoryJson;
      final tools = {for (final names in provided.values) ...names};
      expect(registry.keys, containsAll(tools));
      expect(
        registry.keys.where(
          (name) => RegExp(
            'statement.*(decide|decision|approv|declin|publish)',
          ).hasMatch(name),
        ),
        isEmpty,
      );
    });
  });

  group('Recipient suggestions from statements', () {
    const tool = 'tentura_request_forward_candidates';

    test('forwardSuggestions lists its tool, grants and evidence', () {
      final named = RegExp(r'\bforwardSuggestions\b', caseSensitive: false);
      final rows = [
        for (final row in inventoryRows(readInventory()))
          if ([
            'id',
            'action',
            'operation',
            'inputSchema',
            'outputSchema',
          ].any((field) => named.hasMatch('${row[field]}')))
            row,
      ];
      expect(rows, isNotEmpty, reason: 'No row covers forwardSuggestions');
      for (final row in rows) {
        expect(names(row, 'tools'), contains(tool));
        expect(row['status'], isIn(['full', 'partial']));
        expect(
          names(row, 'visibleUnder'),
          containsAll(['full', 'tentura.read']),
        );
        expect(
          row['testPath'],
          contains(
            'packages/server/test/statement_search/m02_search_tools_pg_test.dart',
          ),
        );
      }
    });

    test('the frozen schema offers them as an option of the existing '
        'tool', () {
      final snapshot =
          jsonDecode(File('$plans/mcp-legacy-schemas.json').readAsStringSync())
              as InventoryJson;
      final frozen =
          (snapshot['tools']! as InventoryJson)[tool]! as InventoryJson;
      final input = frozen['inputSchema']! as InventoryJson;
      expect(input['required'], ['request_id']);
      final properties = input['properties']! as InventoryJson;
      expect(
        properties.keys,
        containsAll(['request_id', 'candidate_id', 'cursor', 'limit']),
      );
      expect(properties['suggest'], containsPair('type', 'boolean'));
      expect(properties['query'], containsPair('type', 'string'));
    });
  });

  group('Selected circle evidence', () {
    for (final operation in [
      'PhantomCreate',
      'PhantomCreateBatch',
      'MyEffectiveLimits',
    ]) {
      test(
        '$operation traces the authorized import tool to its resolution checks',
        () {
          final row = inventoryRows(readInventory()).singleWhere(
            (entry) => entry['id'] == 'gql.$operation',
          );
          expect(names(row, 'tools'), contains('tentura_people_add'));
          expect(names(row, 'visibleUnder'), contains('people.write'));
          expect(row['testPath'], endsWith('/mcp_circle_resolve_pg_test.dart'));
        },
      );
    }
  });

  test(
    'each action traces UI, transport, live handler, rights, schemas and test evidence',
    () {
      final rows = inventoryRows(readInventory());
      final ids = <String>{};
      for (final row in rows) {
        final label = '${row['id']}: ${row['action']}';
        final status = row['status'];
        for (final field in requiredTextFields(row)) {
          expect(
            row[field],
            isA<String>().having((s) => s.trim(), field, isNotEmpty),
            reason: '$label lacks $field',
          );
        }
        expect(
          ids.add(row['id']! as String),
          isTrue,
          reason: 'Duplicate $label',
        );
        expect(row['surface'], isIn(surfaces), reason: label);
        expect(status, isIn(statuses), reason: label);
        for (final field in requiredListFields) {
          expect(row[field], isA<List<Object?>>(), reason: '$label $field');
          expect(
            names(row, field),
            everyElement(isNotEmpty),
            reason: '$label $field',
          );
        }
        if (row['surface'] == 'REST/media') {
          expect(
            row['route'],
            matches(RegExp('^(GET|POST|PATCH|PUT|DELETE|HEAD|OPTIONS) /')),
            reason: '$label route is not "METHOD /path"',
          );
        }
        if (status == 'full' || status == 'partial') {
          expect(names(row, 'tools'), isNotEmpty, reason: label);
          expect(names(row, 'visibleUnder'), contains('full'), reason: label);
        }
        final path = row['testPath']! as String;
        expect(
          File('$repoRoot/$path').existsSync(),
          isTrue,
          reason: '$label: $path',
        );
      }
    },
  );

  test('every live handler resolves to a declaration in its source file', () {
    final ref = RegExp(r'([\w./-]+\.dart)#([\w.]+)');
    for (final row in inventoryRows(readInventory())) {
      final label = '${row['id']}: ${row['liveHandler']}';
      final refs = ref.allMatches(row['liveHandler']! as String).toList();
      expect(refs, isNotEmpty, reason: '$label is not path#Symbol');
      for (final m in refs) {
        final file = File('$repoRoot/${m[1]}');
        expect(file.existsSync(), isTrue, reason: label);
        expect(
          _declares(_stripComments(file.readAsStringSync()), m[2]!),
          isTrue,
          reason: '$label: ${m[2]} is not declared in ${m[1]}',
        );
      }
    }
  });

  test(
    'every named client query, mutation and subscription has a row under its exact name',
    () {
      final operations = <String>{};
      for (final file in Directory(
        '$repoRoot/$_client',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.graphql')) continue;
        final source = file.readAsStringSync();
        if (!RegExp(
          r'\b(query|mutation|subscription)\s+\w+',
        ).hasMatch(source)) {
          continue;
        }
        final parser = gql.Parser(gql.scan(source));
        final doc = parser.parseDocument();
        expect(parser.errors, isEmpty, reason: file.path);
        for (final op
            in doc.definitions.whereType<gql.OperationDefinitionContext>()) {
          final name = op.name;
          expect(
            name,
            isNotNull,
            reason: 'Anonymous operation in ${file.path} cannot be inventoried',
          );
          operations.add(name!);
        }
      }
      expect(operations, isNotEmpty);
      final listed = _surface(
        'GraphQL',
      ).map((row) => row['operation']).whereType<String>().toSet();
      expect(operations.difference(listed), isEmpty);
    },
  );

  test(
    'every non-GraphQL router registration has a row under its method and path',
    () {
      final routes = _registeredRoutes(File(_router).readAsStringSync());
      expect(routes, isNotEmpty);
      final listed = _surface(
        'REST/media',
      ).map((row) => row['route']).whereType<String>().toSet();
      expect(routes.difference(listed), isEmpty);
    },
  );

  for (final (name, path) in [
    ('published inventory', '$plans/mcp-coverage.json'),
    ('negative fixture', 'tool/mcp_coverage/negative_manifest.json'),
  ]) {
    for (final (route, handler) in [
      ('GET /api/auth/telegram/start', 'start'),
      ('POST /api/auth/telegram/link/intent', 'linkIntent'),
      ('GET /api/auth/telegram/link/start', 'linkStart'),
      ('GET /api/auth/telegram/callback', 'callback'),
      ('POST /api/auth/telegram/confirm', null),
    ]) {
      test('the $name keeps $route with the person as a credential', () {
        final inventory =
            jsonDecode(File(path).readAsStringSync()) as InventoryJson;
        final rows = inventoryRows(
          inventory,
        ).where((row) => row['route'] == route).toList();
        expect(rows, hasLength(1), reason: 'rows for $route');
        final row = rows.single;
        expect(row['status'], 'excluded');
        expect(row['exclusion'], 'credentials');
        expect(row['tools'], isEmpty);
        expect(
          row['exclusionReason'],
          allOf(
            contains('Telegram'),
            contains('($route)'),
            contains('Credentials stay with the person'),
            isNot(contains('Google')),
          ),
        );
        expect(
          row['liveHandler'],
          handler == null
              ? isNotEmpty
              : 'packages/server/lib/api/controllers/auth_oidc_controller.dart'
                    '#AuthOidcController.$handler',
        );
        final testPath = row['testPath'];
        expect(testPath, isA<String>());
        expect(
          File('$repoRoot/$testPath').existsSync(),
          isTrue,
          reason: '$testPath',
        );
      });
    }
  }

  test('every routed client screen has exactly one navigation row', () {
    final local = _surface('non-GQL').toList();
    final screens = _clientScreens();
    expect(screens, isNotEmpty);
    for (final (:path, :screen) in screens) {
      final rows = local.where((r) => r['screen'] == screen).toList();
      expect(
        rows,
        hasLength(1),
        reason: 'Screen $screen ($path) needs exactly one non-GQL row',
      );
      if (rows.length == 1) {
        expect(_entryFile(rows.single), path, reason: screen);
      }
    }
    final known = screens.map((s) => s.screen).toSet();
    for (final row in _withKey(local, 'screen')) {
      expect(known, contains(row['screen']), reason: '${row['id']}');
    }
  });

  test(
    'every device or local-storage call site has its own non-GQL row',
    () {
      final local = _surface('non-GQL').toList();
      for (final row in local) {
        final entry = _entryFile(row);
        expect(entry, startsWith('$_client/'), reason: '${row['id']}');
        expect(entry, endsWith('.dart'), reason: '${row['id']}');
        expect(File('$repoRoot/$entry').existsSync(), isTrue, reason: entry);
      }
      for (final row in inventoryRows(readInventory())) {
        if (row['exclusion'] == 'device-only') {
          expect(
            row['deviceCall'],
            isA<String>(),
            reason: '${row['id']} is device-only but names no single call',
          );
        }
        if (row.containsKey('deviceCall')) {
          expect(row['surface'], 'non-GQL', reason: '${row['id']}');
          expect(row['deviceCall'], isA<String>(), reason: '${row['id']}');
        }
      }
      final sites = _deviceCallSites();
      expect(sites, isNotEmpty);
      final recorded = <String, int>{};
      for (final row in _withKey(local, 'deviceCall')) {
        final key = '${_entryFile(row)} ${row['deviceCall']}';
        recorded[key] = (recorded[key] ?? 0) + 1;
      }
      expect(
        recorded,
        equals(sites),
        reason:
            'Rows per "file call" must equal the call sites in that file: '
            'one row per device action, never grouped',
      );
    },
  );

  test(
    'gaps belong to delivery steps and exclusions never count developer tools as parity',
    () {
      final delivery = File(
        '$plans/mcp-community-parity.md',
      ).readAsStringSync().split('## Delivery order').last.split('\n## ').first;
      final ids = RegExp(
        r'^\|\s*([A-Z]\d\d)\s*\|',
        multiLine: true,
      ).allMatches(delivery).map((m) => m[1]!).toSet()..remove('A01');
      expect(ids, isNotEmpty);
      final rows = inventoryRows(readInventory());
      for (final row in rows) {
        final status = row['status'];
        if (status == 'missing' || status == 'partial') {
          expect(row['owner'], isIn(ids), reason: '${row['id']}');
        }
        if (status == 'excluded') {
          expect(
            row['exclusion'],
            isIn([
              'credentials',
              'sessions',
              'account deletion',
              'grant management',
              'complaints',
              'internal/dev',
              'dormant feature',
              'device-only',
            ]),
            reason: '${row['id']}',
          );
        }
        if (row['exclusion'] == 'device-only') {
          expect(row['surface'], 'non-GQL');
        }
        for (final name in names(
          row,
          'tools',
        ).where(RegExp('^(mcp_)?dev_').hasMatch)) {
          expect(status, 'excluded', reason: name);
          expect(row['exclusion'], 'internal/dev', reason: name);
          expect(names(row, 'visibleUnder'), isEmpty, reason: name);
        }
      }
      final registered = _developerToolNames();
      expect(registered, isNotEmpty);
      expect(
        registered.difference(rows.expand((r) => names(r, 'tools')).toSet()),
        isEmpty,
        reason: 'Developer tools registered in code but not inventoried',
      );
    },
  );

  test(
    'the Field activity read is excluded from MCP with its reason and counted',
    () {
      const id = 'gql.ConstellationActivityFetch';
      const operation = 'ConstellationActivityFetch';
      const reason =
          'Timing feed for a decorative Field animation. Polled by an agent '
          'it becomes a per-person activity log; the underlying facts stay '
          'available through the per-Request tools.';
      const document =
          '$_client/features/constellation/data/gql/'
          'constellation_activity_fetch.graphql';
      const repository =
          '$_client/features/constellation/data/repository/'
          'constellation_activity_repository.dart';
      final rows = inventoryRows(readInventory());
      final matching = rows.where((r) => r['id'] == id).toList();
      expect(matching, hasLength(1), reason: 'Missing $id in the inventory');
      final row = matching.single;
      final sibling = rows.singleWhere(
        (r) => r['id'] == 'gql.ConstellationMutualTrustFetch',
      );

      expect(row['operation'], operation);
      expect(row['surface'], sibling['surface']);
      expect(row['transport'], sibling['transport']);
      expect(
        row['authorization'],
        'user session JWT; V2 resolver checks credentials',
      );
      expect(row['uiEntry'], repository);
      expect(
        row['liveHandler'],
        'packages/server/lib/api/controllers/graphql/query/'
        'query_constellation_activity.dart'
        '#QueryConstellationActivity.constellationActivity',
      );
      expect(
        row['inputSchema'],
        allOf(contains('variables'), contains(operation), contains(document)),
      );
      expect(
        row['outputSchema'],
        allOf(
          contains('selection set'),
          contains(operation),
          contains(document),
        ),
      );
      expect(row['inputSchema'], isNot(contains('tools/list')));
      expect(row['outputSchema'], isNot(contains('tools/list')));
      expect(row['tools'], isEmpty);
      expect(row['visibleUnder'], isEmpty);
      expect(row['status'], 'excluded');
      expect(row['exclusion'], 'internal/dev');
      expect(row['exclusionReason'], reason);
      expect(
        row['testPath'],
        'packages/server/test/api/controllers/graphql/'
        'constellation_activity_graphql_pg_test.dart',
      );
      for (final path in [document, repository]) {
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: path);
      }

      final report = coverageArtifact('md');
      expect(report, contains('- `$id` excluded: $reason'));
      expect(report, contains('Total rows: ${rows.length}.'));
      expect(
        report,
        contains('| excluded | ${statusCounts(rows)['excluded']} |'),
      );
      final graphQl = rows.where(
        (r) => r['surface'] == 'GraphQL' && r['status'] == 'excluded',
      );
      expect(
        report,
        matches(
          RegExp('- GraphQL: [^\\n]*excluded ${graphQl.length}(?!\\d)'),
        ),
      );
      final internal = rows.where((r) => r['exclusion'] == 'internal/dev');
      expect(report, contains('- internal/dev: ${internal.length} rows'));
    },
  );

  test(
    'report totals and missing work by owner reconcile with the action rows',
    () {
      final report = coverageArtifact('md');
      final rows = inventoryRows(readInventory());
      final counts = RegExp(
        r'^\|\s*(full|partial|missing|excluded)\s*\|\s*(\d+)\s*\|',
        multiLine: true,
      ).allMatches(report);
      expect(counts, hasLength(statuses.length));
      expect({
        for (final m in counts) m[1]!: int.parse(m[2]!),
      }, statusCounts(rows));
      expect(report, contains('## Missing work'));
      final section = report.split('## Missing work').last.split('\n## ').first;
      final listed = <String>[];
      String? owner;
      for (final line in section.split('\n')) {
        if (line.startsWith('### ')) {
          owner = RegExp(r'^### ([A-Z]\d\d)\b').firstMatch(line)?[1];
        }
        if (line.startsWith('- ')) {
          final id = RegExp('^- `([^`]+)`').firstMatch(line)?[1];
          listed.add('$owner:$id');
        }
      }
      final gaps = rows.where(
        (r) => r['status'] == 'missing' || r['status'] == 'partial',
      );
      expect(
        listed,
        unorderedEquals(gaps.map((r) => '${r['owner']}:${r['id']}')),
      );
    },
  );

  test(
    'the inventory change itself left feature code, CI and the registry and parity baselines untouched',
    () {
      expect(
        _inventoryChange(['docs/plans']),
        containsAll([
          'docs/plans/mcp-coverage.json',
          'docs/plans/mcp-coverage.md',
        ]),
      );
      expect(
        _inventoryChange([
          'packages/server/lib',
          'packages/client/lib',
          '.github',
          'packages/server/test/agent/mcp/mcp_tool_registry_test.dart',
          'packages/server/test/agent/mcp/mcp_tools_list_pg_test.dart',
          'packages/server/test/agent/mcp/agent_parity_scaffold_pg_test.dart',
        ]),
        isEmpty,
      );
    },
    skip: shallowCiHistorySkip,
  );

  group('Invitee journey evidence', () {
    const b13 = 'packages/server/test/agent/parity/b13_pg_test.dart';
    const browser =
        'packages/client/integration_test/invitee_journey_web_test.dart';
    const routes = [
      'route.get.api-v2-invite-code-preview',
      'route.post.api-v2-invite-code-preview',
      'route.post.api-v2-invite-code-accept-as-existing',
    ];
    const screen = 'screen.AcceptInviteScreen';
    const landing = 'packages/landing/test/invitee_journey_test.mjs';
    const previewSchema =
        'packages/server/lib/domain/entity/invite_preview_result.dart';
    const acceptSchema =
        'packages/server/lib/api/controllers/invite_accept_existing_controller.dart';

    test(
      'the invite preview, accept and Accept Invite rows record a status and cite the invitee journey evidence',
      () {
        final rows = {
          for (final row in inventoryRows(readInventory())) row['id']: row,
        };
        for (final id in [...routes, screen]) {
          final row = rows[id];
          expect(row, isNotNull, reason: 'Missing $id in the action inventory');
          expect(row!['owner'], 'B13', reason: id);
          expect(
            row['status'],
            isIn(['full', 'partial', 'excluded']),
            reason: '$id must leave missing',
          );
          if (row['status'] == 'excluded') {
            expect(
              row['exclusionReason'],
              isA<String>().having((t) => t.trim(), 'reason', isNotEmpty),
              reason: '$id needs a specific exclusion',
            );
          }
          // A row cites one evidence file: the routes are proven over HTTP
          // and Postgres, the screen in the browser.
          expect(
            row['testPath'],
            id == screen ? browser : b13,
            reason: id == screen
                ? 'The Accept Invite screen is proven in the browser'
                : id,
          );
        }
      },
    );

    test('every evidence path the invitee journey rows cite exists', () {
      final rows = {
        for (final row in inventoryRows(readInventory())) row['id']: row,
      };
      for (final id in [...routes, screen]) {
        final cited = RegExp(
          r'packages/[\w./-]+\.(?:dart|mjs)',
        ).allMatches('${rows[id]?['testPath'] ?? ''}').map((m) => m[0]!);
        expect(cited, isNotEmpty, reason: id);
        for (final path in cited) {
          expect(
            File('$repoRoot/$path').existsSync(),
            isTrue,
            reason: '$id cites $path, which does not exist',
          );
        }
      }
      for (final path in [b13, browser, landing]) {
        expect(File('$repoRoot/$path').existsSync(), isTrue, reason: path);
      }
    });

    test('the invite preview and accept rows name their response schema', () {
      final rows = {
        for (final row in inventoryRows(readInventory())) row['id']: row,
      };
      for (final (id, schema) in [
        (routes[0], previewSchema),
        (routes[1], previewSchema),
        (routes[2], acceptSchema),
      ]) {
        expect(
          rows[id]?['outputSchema'],
          contains(schema),
          reason: '$id must cite the response type the invitee receives',
        );
        expect(File('$repoRoot/$schema').existsSync(), isTrue, reason: schema);
      }
    });

    for (final (lang, noAdmission, noAssistant) in [
      (
        'en',
        RegExp(
          r'\b(?:not|never|no)\b[^.]*\b(?:admit\w*|admission|offer\w* help)',
          caseSensitive: false,
        ),
        RegExp(
          r'\b(?:without|no|not need)\b[^.]*\b(?:assistant|AI)\b',
          caseSensitive: false,
        ),
      ),
      (
        'ru',
        RegExp(r'(?:^|\s)(?:не|никого)\s[^.]*(?:допус|предлож\S* помощ)'),
        RegExp(r'(?:^|\s)(?:без|не нужен|не нужно)\s[^.]*(?:ассистент|ИИ)'),
      ),
    ]) {
      test(
        'the $lang agent guide explains what the recipient sees on redemption',
        () {
          final guide = File(
            '$repoRoot/packages/server/assets/agent_guide/$lang/'
            'people-not-on-tentura.md',
          ).readAsStringSync();
          expect(
            guide,
            matches(noAdmission),
            reason:
                'Accepting an invitation never admits the person to a '
                'Request or offers help for them',
          );
          expect(
            guide,
            matches(noAssistant),
            reason: 'The recipient accepts without any AI assistant',
          );
        },
      );
    }

    test('the B13 section publishes the invitee journey evidence', () {
      final section = RegExp(
        r'^### B13[^\n]*\n([\s\S]*?)(?=^#{1,3} |(?![\s\S]))',
        multiLine: true,
      ).firstMatch(coverageArtifact('md'))?.group(1);
      expect(section, isNotNull, reason: 'No B13 section');
      expect(section, matches(RegExp('Evidence:[^\\n]*${RegExp.escape(b13)}')));
      expect(section, contains(browser));
      for (final id in [...routes, screen]) {
        expect(section, isNot(contains('`$id` missing')), reason: id);
      }
    });
  });

  group('First circle evidence', () {
    const b14 = 'packages/server/test/agent/parity/b14_pg_test.dart';
    const browser =
        'packages/client/integration_test/first_circle_web_test.dart';

    String? b14Section() => RegExp(
      r'^### B14[^\n]*\n([\s\S]*?)(?=^#{1,3} |(?![\s\S]))',
      multiLine: true,
    ).firstMatch(coverageArtifact('md'))?.group(1);

    test('the B14 section cites the first-circle evidence, which exists', () {
      final section = b14Section();
      expect(section, isNotNull, reason: 'No B14 section');
      expect(section, contains(b14));
      expect(section, contains(browser));
      final cited = RegExp(
        r'packages/[\w./-]+\.(?:dart|mjs|json|jsonl)',
      ).allMatches(section!).map((m) => m[0]!).toSet();
      expect(cited, containsAll([b14, browser]));
      for (final path in cited) {
        expect(
          File('$repoRoot/$path').existsSync(),
          isTrue,
          reason: 'B14 cites $path, which does not exist',
        );
      }
    });

    test(
      'the B14 section records measured active minutes, runtime, waiting, tool calls and failures for the manual and assistant paths',
      () {
        final section = b14Section();
        expect(section, isNotNull, reason: 'No B14 section');
        const number = r'\d+(?:[.,]\d+)?';
        for (final (label, pattern) in [
          (
            'active organizer minutes',
            RegExp(
              'active[^\\n]*minutes?[^\\n]*$number|$number[^\\n]*active[^\\n]*minutes?',
              caseSensitive: false,
            ),
          ),
          (
            'assistant runtime',
            RegExp('runtime[^\\n]*$number', caseSensitive: false),
          ),
          (
            'waiting time',
            RegExp('wait\\w*[^\\n]*$number', caseSensitive: false),
          ),
          (
            'tool calls',
            RegExp(
              'tool calls?[^\\n]*$number|$number[^\\n]*tool calls?',
              caseSensitive: false,
            ),
          ),
          (
            // A count or an explicit "none" next to the failures label, like
            // the other measured values; prose mentioning failure is not one.
            'observed failures',
            RegExp(
              'failures?\\b[^\\n]*?(?::|\\||=|-)\\s*(?:$number\\b|none\\b)|'
              '\\b$number\\s+(?:observed\\s+)?failures?\\b',
              caseSensitive: false,
            ),
          ),
        ]) {
          expect(section, matches(pattern), reason: 'B14 records $label');
        }
        // Each measure is recorded for each path: either on a line naming
        // the path and the measure with a value, or in a Markdown table whose
        // row names the path and whose column names the measure.
        final value = RegExp(
          '^\\s*(?:~|≈)?\\s*(?:$number\\b|none\\b|0\\b)',
          caseSensitive: false,
        );
        final rows = [
          for (final line in section!.split('\n'))
            if (line.trim().startsWith('|'))
              [
                for (final cell in line.trim().split('|')) cell.trim(),
              ].sublist(1),
        ];
        bool tableHas(String path, RegExp measure) {
          for (var h = 0; h < rows.length; h++) {
            final header = rows[h];
            final column = header.indexWhere(measure.hasMatch);
            if (column < 0) continue;
            for (final row in rows.skip(h + 1)) {
              if (row.isEmpty || !row.first.toLowerCase().contains(path)) {
                continue;
              }
              if (column < row.length && value.hasMatch(row[column])) {
                return true;
              }
            }
          }
          // Transposed: the measure names the row, the path the column.
          for (var h = 0; h < rows.length; h++) {
            final column = rows[h].indexWhere(
              (c) => c.toLowerCase().contains(path),
            );
            if (column < 0) continue;
            for (final row in rows.skip(h + 1)) {
              if (row.isNotEmpty &&
                  measure.hasMatch(row.first) &&
                  column < row.length &&
                  value.hasMatch(row[column])) {
                return true;
              }
            }
          }
          return false;
        }

        bool lineHas(String path, RegExp measure) => section
            .split('\n')
            .any(
              (line) =>
                  line.toLowerCase().contains(path) &&
                  measure.hasMatch(line) &&
                  RegExp(
                    '(?:$number|\\bnone\\b)',
                    caseSensitive: false,
                  ).hasMatch(line.replaceAll(measure, '')),
            );

        for (final path in ['manual', 'assistant']) {
          for (final (label, measure) in [
            (
              'active organizer minutes',
              RegExp(r'\bactive\b', caseSensitive: false),
            ),
            ('runtime', RegExp(r'\bruntime\b', caseSensitive: false)),
            ('waiting time', RegExp(r'\bwait\w*', caseSensitive: false)),
            ('tool calls', RegExp(r'\btool calls?\b', caseSensitive: false)),
            ('failures', RegExp(r'\bfailures?\b', caseSensitive: false)),
          ]) {
            expect(
              tableHas(path, measure) || lineHas(path, measure),
              isTrue,
              reason: 'B14 records $label for the $path path',
            );
          }
        }
      },
    );

    test('the B14 section makes no day-7 or day-30 outcome claim', () {
      final section = b14Section();
      expect(section, isNotNull, reason: 'No B14 section');
      // The windows may be named only as measurement proposals: a line that
      // mentions the day-7 or day-30 window carries no other figure (rate,
      // count or ratio such as "4 of 5") and says it is a proposal or not
      // yet observed.
      final window = RegExp(
        r'\b(?:day|дн\w*|ден\w*)[- ]?(?:7|30)\b|\b(?:7|30)[- ]?(?:days?|дн\w*|ден\w*)\b|\bd(?:7|30)\b',
        caseSensitive: false,
      );
      final proposal = RegExp(
        'propos|not (?:yet )?(?:measured|observed)|no (?:real )?observations?|'
        'unmeasured|pending|предлож|не измер',
        caseSensitive: false,
      );
      final claimWord = RegExp(
        r'\b(?:achieved|reached|retained|observed (?:\d|that)|'
        r'converted|out of|of \d)\b',
        caseSensitive: false,
      );
      final offending = <String>[];
      for (final line in section!.split('\n')) {
        if (!window.hasMatch(line)) continue;
        final rest = line.replaceAll(window, ' ');
        if (RegExp(r'\d').hasMatch(rest) ||
            claimWord.hasMatch(line) ||
            !proposal.hasMatch(line)) {
          offending.add(line.trim());
        }
      }
      expect(offending, isEmpty, reason: 'retention outcome claimed');
    });
  });

  group('Coverage audit diagnostics', () {
    for (final (field, pick) in <(String, bool Function(InventoryJson))>[
      for (final f in [
        'id',
        'action',
        'surface',
        'status',
        'uiEntry',
        'transport',
        'liveHandler',
        'authorization',
        'inputSchema',
        'outputSchema',
        'testPath',
        ...requiredListFields,
      ])
        (f, (_) => true),
      ('operation', (r) => r['surface'] == 'GraphQL'),
      ('route', (r) => r['surface'] == 'REST/media'),
      ('exclusion', (r) => r['status'] == 'excluded'),
      ('owner', (r) => r['status'] == 'missing' || r['status'] == 'partial'),
    ]) {
      test('rejects a row without $field and identifies the action', () async {
        final manifest = readInventory();
        final row = inventoryRows(manifest).firstWhere(
          // A row without an id is identified by its action instead.
          (r) => pick(r) && r['id'] != null,
        );
        final id = row['id']! as String;
        final action = row['action']! as String;
        row.remove(field);
        final result = await checkCoverage(
          staticOnly: true,
          manifest: manifest,
        );
        expectRejected(result, field == 'id' ? action : id);
        expect('${result.stdout}${result.stderr}', contains(field));
      });
    }
    test('names an unlisted operation in a client GraphQL document', () async {
      final file = scratchFile('events.graphql')
        ..writeAsStringSync('subscription InventoryEvents { __typename }');
      final result = await checkCoverage(
        staticOnly: true,
        clientLib: file.parent.path,
      );
      expectRejected(result, 'InventoryEvents');
    });

    test('names an unlisted method and path in a router copy', () async {
      final source = File(_router).readAsStringSync();
      const anchor = 'Router().plus';
      expect(source, contains(anchor), reason: 'Router fixture anchor moved');
      final patched = source.replaceFirst(
        anchor,
        "$anchor\n      ..post('/audit/example', _healthController.handler)",
      );
      expect(patched, contains("..post('/audit/example'"));
      final copy = scratchFile('root_router.dart')..writeAsStringSync(patched);
      final result = await checkCoverage(staticOnly: true, router: copy.path);
      expectRejected(result, 'POST /audit/example');
    });
  });
}

/// Files under [paths] that the inventory change touched: the diff of its own
/// landing commit, so later deliveries (A02 wires CI) do not count. Before it
/// lands there is no such commit, and the change is everything since the
/// baseline commit recorded in the report.
List<String> _inventoryChange(List<String> paths) {
  final landing = Process.runSync('git', [
    'log',
    '--grep',
    r'^tentura-6jzj3\.1:',
    '-1',
    '--format=%H',
  ], workingDirectory: repoRoot);
  expect(landing.exitCode, 0, reason: '${landing.stderr}');
  final commit = '${landing.stdout}'.trim();
  if (commit.isEmpty) return changedSinceBaseline(paths);
  final diff = Process.runSync('git', [
    'diff-tree',
    '--no-commit-id',
    '--name-only',
    '-r',
    commit,
    '--',
    ...paths,
  ], workingDirectory: repoRoot);
  expect(diff.exitCode, 0, reason: '${diff.stderr}');
  return '${diff.stdout}'
      .split('\n')
      .where((line) => line.trim().isNotEmpty)
      .toList();
}

Iterable<InventoryJson> _surface(String surface) =>
    inventoryRows(readInventory()).where((r) => r['surface'] == surface);

// Tool names the developer registry builds, read from its source.
Set<String> _developerToolNames() => {
  for (final file
      in Directory('lib/api/controllers/mcp')
          .listSync()
          .whereType<File>()
          .where((f) => RegExp(r'mcp_dev_\w+\.dart$').hasMatch(f.path)))
    for (final m in RegExp(
      r"'((?:mcp_)?dev_\w+)'\s*:",
    ).allMatches(file.readAsStringSync()))
      m[1]!,
};

Iterable<InventoryJson> _withKey(Iterable<InventoryJson> rows, String key) =>
    rows.where((r) => r.containsKey(key));

/// Client file named by a row's UI entry (`path` or `path#Symbol`).
String _entryFile(InventoryJson row) =>
    (row['uiEntry']! as String).split('#').first;

Iterable<(String, String)> _clientSources() sync* {
  for (final file in Directory(
    '$repoRoot/$_client',
  ).listSync(recursive: true).whereType<File>()) {
    final path = file.path.substring('$repoRoot/'.length);
    if (!path.endsWith('.dart') ||
        RegExp(r'\.(g|freezed|gr|config)\.dart$').hasMatch(path)) {
      continue;
    }
    yield (path, _stripComments(file.readAsStringSync()));
  }
}

/// Routed screens: each class annotated with `@RoutePage`.
List<({String path, String screen})> _clientScreens() => [
  for (final (path, source) in _clientSources())
    for (final m in RegExp(
      r'@RoutePage\b(?:\([^)]*\))?\s*(?:@\w+(?:\([^)]*\))?\s*)*'
      r'(?:final\s+|base\s+|sealed\s+|abstract\s+)*class\s+(\w+)',
    ).allMatches(source))
      (path: path, screen: m[1]!),
];

const _helpers =
    'copyTextToClipboard|copyShareLink|shareLink|copyShareLinkWithOutcome|'
    'shareLinkWithOutcome|getStringFromClipboard|launchUri|launchUserLink';

// A file that declares one of the wrappers is the wrapper, not an action.
final _helperDeclaration = RegExp(
  '^\\s*(static\\s+)?(Future<[^>]*>|void|bool|String)\\s+($_helpers)\\(',
  multiLine: true,
);

// Each invocation is one device action: clipboard, share, URL launch and
// file/image pickers, through the platform API or the in-repo wrappers.
final _deviceInvocation = RegExp(
  '(?<![\\w\$])($_helpers)\\(|(Clipboard)\\.(?:set|get)Data\\('
  r'|(SharePlus)\.instance\.share\(|(FilePicker)\.(?:platform\.)?pick\w*\('
  r'|\.(pick(?:Image|MultiImage|Video|Media|MultipleMedia))\(',
);

// A local-storage store is one action per file that opens it.
final _storage = RegExp(
  r'\b(SharedPreferences(?:Async)?|FlutterSecureStorage)\b',
);

/// "file call" -> number of call sites in that file.
Map<String, int> _deviceCallSites() {
  final sites = <String, int>{};
  for (final (path, source) in _clientSources()) {
    if (_helperDeclaration.hasMatch(source)) continue;
    for (final m in _deviceInvocation.allMatches(source)) {
      final call = [
        for (var i = 1; i <= m.groupCount; i++) m[i],
      ].whereType<String>().first;
      final key = '$path $call';
      sites[key] = (sites[key] ?? 0) + 1;
    }
    final store = _storage.firstMatch(source);
    if (store != null) {
      sites['$path ${store[1]!.replaceAll('Async', '')}'] = 1;
    }
  }
  return sites;
}

String _stripComments(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'(?<![:\x27"])//[^\n]*'), '');

const _notDeclarations = {
  'await',
  'return',
  'yield',
  'throw',
  'new',
  'else',
  'case',
  'in',
  'is',
  'as',
};

/// Whether [symbol] (`Type`, `Type.member` or `function`) is declared in
/// [source], not merely mentioned or called.
bool _declares(String source, String symbol) {
  final parts = symbol.split('.');
  final head = RegExp.escape(parts.first);
  final typeDecl = RegExp(
    r'^\s*(?:abstract\s+|final\s+|base\s+|sealed\s+|interface\s+|mixin\s+)*'
    '(?:class|mixin|enum|extension|extension type|typedef)\\s+$head\\b',
    multiLine: true,
  ).firstMatch(source);
  if (parts.length == 1) {
    return typeDecl != null || _declaresMember(source, parts.first);
  }
  if (typeDecl == null) return false;
  var body = source.substring(typeDecl.end);
  final next = RegExp(
    r'^(?:abstract\s+|final\s+|base\s+|sealed\s+|interface\s+|mixin\s+)*'
    r'(?:class|mixin|enum|extension)\s+\w+',
    multiLine: true,
  ).firstMatch(body);
  if (next != null) body = body.substring(0, next.start);
  for (final member in parts.skip(1)) {
    if (!_declaresMember(body, member)) return false;
  }
  return true;
}

// A method, getter, constructor, field or top-level function declaration:
// preceded by a return/field type or `get`/`set`, never by `.` or a keyword.
bool _declaresMember(String source, String name) {
  final decl = RegExp(
    '(?:^|[\\s;{}])([\\w\$<>?,\\]\\[]+)\\s+${RegExp.escape(name)}'
    r'\b\s*(?:[(<]|=>|=|;)',
    multiLine: true,
  );
  return decl
      .allMatches(source)
      .any((m) => !_notDeclarations.contains(m[1]) && !m[1]!.endsWith('.'));
}

// Resolve the router's public path constants independently of the checker.
// Unknown expressions must fail rather than silently lower coverage.
Set<String> _registeredRoutes(String source) {
  final paths = {
    'kPathFirebaseSwJs': kPathFirebaseSwJs,
    'kPathWebSocketEndpoint': kPathWebSocketEndpoint,
    'kPathRoomAttachmentDownload': kPathRoomAttachmentDownload,
    'kPathImageDownload': kPathImageDownload,
    'PrivateAvatarDownloadController.path':
        PrivateAvatarDownloadController.path,
    'PushActionController.path': PushActionController.path,
    'AgentClientRegistrationController.path':
        AgentClientRegistrationController.path,
    'oauthEmailStartPath': oauthEmailStartPath,
    'oauthEmailCodePath': oauthEmailCodePath,
    'oauthProfilePath': oauthProfilePath,
    'devLoginPath': devLoginPath,
    'protectedResource': OAuthDiscoveryController.protectedResourcePath,
    'OAuthDiscoveryController.authorizationServerPath':
        OAuthDiscoveryController.authorizationServerPath,
    'OAuthDiscoveryController.authorizePath':
        OAuthDiscoveryController.authorizePath,
    'OAuthDiscoveryController.tokenPath': OAuthDiscoveryController.tokenPath,
    'OAuthDiscoveryController.revokePath': OAuthDiscoveryController.revokePath,
    for (final m in RegExp(
      r"static const (\w+) = '(/[^']*)';",
    ).allMatches(source))
      m[1]!: m[2]!,
  };
  final routes = <String>{};
  final registrations = RegExp(
    r'\.\.(get|post|patch|put|delete|head|options)\(\s*([^,]+),',
  );
  for (final match in registrations.allMatches(source)) {
    final expression = match[2]!.trim();
    if (expression == 'kPathGraphQLEndpointV2') continue;
    final path =
        paths[expression] ??
        expression
            .replaceAll("'", '')
            .replaceAllMapped(RegExp(r'\$\{?([\w.]+)\}?'), (m) => paths[m[1]]!);
    expect(path, startsWith('/'), reason: expression);
    routes.add('${match[1]!.toUpperCase()} $path');
  }
  return routes;
}
