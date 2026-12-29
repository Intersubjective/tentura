@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;

const _postAttach = 'tentura_post_attachment_add';
const _postDetach = 'tentura_post_attachment_remove';
const _messageAttach = 'tentura_discussion_attach';
const _attachmentRead = 'tentura_attachment_read';
const _scopes = {
  _postAttach: 'requests.write',
  _postDetach: 'requests.write',
  _messageAttach: 'discussions.write',
  _attachmentRead: 'tentura.read',
};

// The arguments each media tool must require, and the attachment fields its
// result carries (the names tentura_discussion_read uses).
const _requiredInput = {
  _postAttach: ['operation_id', 'post_id', 'file'],
  _postDetach: ['operation_id', 'post_id', 'attachment_id'],
  _messageAttach: ['operation_id', 'request_id', 'message_id', 'file'],
  _attachmentRead: ['attachment_id'],
};
const _fileFields = ['name', 'mime_type', 'base64'];
const _attachmentFields = ['id', 'mime', 'sizeBytes', 'fileName'];

// Per language, words that show a guide passage is about the media action
// of each tool, not merely naming it.
const _guideTerms = {
  'en': {
    _postAttach: 'attach|upload',
    _postDetach: 'remov|delet|detach',
    _messageAttach: 'attach|upload',
    _attachmentRead: 'download|content|bytes|base64',
  },
  'ru': {
    _postAttach: 'прикреп|загруз|влож',
    _postDetach: 'удал|убра|открепл',
    _messageAttach: 'прикреп|загруз|влож',
    _attachmentRead: 'скача|содержим|байт|base64',
  },
};

// sha256 of jsonEncode(snapshot.tools[name]) for every tool that existed
// before the media tools. Adding media tools must leave these unchanged. The
// discussion_act (polls), discussion_read (file name envelope),
// discussion_post (Fact quotes) and field_restore (skipped) digests
// include those reviewed changes.
const _legacyDigests = {
  'tentura_attention':
      '9bd5ec927b28b4e37f41052ce52ca9407c20acce38a79b64f8e4122b7197dc79',
  'tentura_attention_ack':
      '26a55a08683aa4ca98616f6b791eb337a71731285ae3dedfdf39d1148a20df85',
  'tentura_block':
      '42cb351be316b1547866177d34267692f092c0a3194164188e7bd80091695755',
  'tentura_candidate_assess':
      '84199e2e40c087312737527b0d6b375179c36d59500cc71d47d6d8c1c7eb57be',
  'tentura_cant_help':
      '3f9f00b90f041eb040443db79e0ebb790c3ca4047f8c01753e87ae9114362716',
  'tentura_connect':
      'e8ca317209ef64e72e8ee115d64ffcfa8493a980b19e8ab1cb38b5d05f945f12',
  'tentura_contacts_check':
      '240f595a3c0725831d618ce146c2b1f9e4c2ddf8b33b1399211583e65a885185',
  'tentura_disconnect':
      '13f01fa8d82a4cef2d75c8c6a11487b7ac77c0a3b0bbef1ce17246900de89a59',
  'tentura_discussion_act':
      'a5bdc613408f888ceb4475f78ef84d7691cf4b99a1adabcf012610d1fb1c86c8',
  'tentura_discussion_delete':
      'f71d427a00f4dea3044a60ed6fc76ee0ccb5be2c221e64627c6e4e186ac3534f',
  'tentura_discussion_post':
      '98fdf84a1e9cc8add3b60b8647bb52d0e76a5378ebf15174667350f895752592',
  'tentura_discussion_read':
      '59d39fa2b36551ecfcbc957e0958b03f1e0a5d77cb156473780cd6c410ea5e3e',
  'tentura_field_arrange':
      '40fdca65117489947519029106cd45ae2bd509df83c57ea1da4741b7e79655ef',
  'tentura_field_get':
      '32cca2c77d9c12f4ed9441391ec4299a7f27b624d42216d74f8d8a037ba6d5ce',
  'tentura_field_pin':
      '1d523445d314437f82a8afba389f4a1ccd26e0665e981bb1f5293d3adaa07b22',
  'tentura_field_restore':
      '3eb6c7a7b8a8e1423cc6ff442a58ffcdaca5f9c1e360d15a62ee53fb13881732',
  'tentura_field_unpin':
      '299225ead236b90a24e39dd64617cf306ede0a7924d4453325faed71075ae432',
  'tentura_guide':
      '579368faca5da6454783e521cb77df142af906eefba8bbc4b90a2d5ca51d49cc',
  'tentura_invites_prepare':
      'b8c177e28c51b3b406e7b3e09cab185233c3566dbb159fed40fac63ea8d38acc',
  'tentura_member_remove':
      '242b661d3dde85feae06581408307871f01406e217cc60c9853dea018e3d0075',
  'tentura_offer_accept':
      '07cc996a4249dce9f6de4a98a9f83528758ce9b58956116bc107f29ce085dcfd',
  'tentura_offer_decline':
      '242b661d3dde85feae06581408307871f01406e217cc60c9853dea018e3d0075',
  'tentura_offer_help':
      'b0601c116a1144ad2d2faea3b0c9d6dbd4171eb2cffdc5b4fde7e51916bac9c1',
  'tentura_offer_withdraw':
      '1787a89df3632862a14ca52885fc1e87a877c2bacaf60dfc8ddca92a5e74897a',
  'tentura_onboarding_resume':
      '13a714334ec50e4eb4a67c26a5f0480790154eed75515d9bbdb9e64695994842',
  'tentura_overview':
      'a66ee548d76049248b7c68d367bee3d596c878517ffcaff27d9a7ebe9ea4c39c',
  'tentura_people_add':
      'bcca02d1a5dd11c65e4fa1231da0a3823fa64ed6462fa1944fb36bef65faf6a8',
  'tentura_people_context':
      'd51620b5c05cf16979e0b35196844d8d766bd80d8911d66f3b6bdd5b09147822',
  'tentura_people_list':
      '0d0c04848e19bdab791fa668178403d9cb45103fca76ec40a52d02341b60234a',
  'tentura_person_explain_reachability':
      'b13e19c8ce5554d2eaaa6b9e2bf1e851031241869474be4a3d0b9a8ac86951e3',
  'tentura_person_get':
      '2d26e99385505c8e8eb389d30470e851697ecd18d4e82803aeb5bbf1f8a18e80',
  'tentura_person_remove':
      '22706a1aa0aeb3f0b6d6cc0be0cf4f45cb9f949e2e2a426d2d13bc52558219d4',
  'tentura_person_tag_evidence':
      '28b7e82ebd715725700f9f72132911e9d102b5ca3b6763ce4efa05066efcbb73',
  'tentura_person_update':
      'e6a7a26ca769d0f72b8137c533ca64840c486774d667d807dd95c347f0979cbe',
  'tentura_post_draft':
      '3e2636f6792b0a626fcedeb183ea1eaebd6b3caaa6fb52309479094ce0f85397',
  'tentura_post_get':
      '60f9d0c5316c2925a8847b142bc52c17c13d9116eae36d88f0cb21e976df699a',
  'tentura_post_list':
      '4b16b330a369c8fb5289f0a057ed820d19406b709756c408ba6c53ac2619d445',
  'tentura_post_publish':
      '94835f10ea2284390c8193adb59283fb8ee7304209dc6d750e02da6345fbcb46',
  'tentura_post_recipients':
      'aae4b8f6787412068d49f663274fd3a83786200dbba09583b215b56264bc8189',
  'tentura_profile_update':
      '0b4ac829899d1387c816e03a1642c9b3da856f1d94cea230eb2e29130de096dc',
  'tentura_request_close':
      'f1d393fb8a083020bf904c3f13c0b7d6943971cb00a6676fc92196bec0d8d587',
  'tentura_request_discard':
      '0531fc7fda0fb34903f4e3745f70eec77794251e4deec7eb5c48b16f1d12e7c2',
  'tentura_request_draft':
      '1afcf05b2be028c937066d98c398ba4b46d8e89fa236158fbd49bf6ca77a7d97',
  'tentura_request_forward_candidates':
      'bd44a2fd1c18df13c0bd660a53e2fdf41cd8d23620a0dad92d1251fb0d269f8b',
  'tentura_request_get':
      '0c0550ad0411ee0be135b96eb5ba76c0dc4dc0215f2f726df570cd50736f2a2f',
  'tentura_request_publish':
      '3f9f00b90f041eb040443db79e0ebb790c3ca4047f8c01753e87ae9114362716',
  'tentura_request_reopen':
      'f1d393fb8a083020bf904c3f13c0b7d6943971cb00a6676fc92196bec0d8d587',
  'tentura_request_search':
      '8653e5628106c39f5b9d4c6954a8114ed670e57a449bbf04d63a8e55945dfacd',
  'tentura_request_share':
      'cb80e85b2b01414585aad2ac478851c7f4e2fc9cfc8a83870326c7e853fdcec0',
  'tentura_request_state':
      '6d9c3c34a23bf771ac78be5b0fca67a0ee58a28da434c1f8e9b9ca208da1f68f',
  'tentura_request_update':
      'e3149729ebc449aa48e18e20b0e8e3f9c257b7179b21efc992740eb2e3b99b52',
  'tentura_requests_list':
      '812d8dccc3f976ab1572cd86784b03a43a5271d330c581d4f2d614e62fac431a',
  'tentura_share_cancel':
      'ae29616496347309ae7733bf6699b788847f97c1ed41c3208a19b13b68e06ed4',
  'tentura_tags_apply':
      'a436e5402f4f6cd65e25628b91d89d13a4054eb752ea8bc55c07e167877a1bcc',
  'tentura_tags_list':
      '9269f95c1802de03db76e48e10d215d60172b23d2db9a1594dfe754046e462e1',
  'tentura_ties_set':
      '86fe43ccc4e0ffa83ecdcbf2053425882e7d304baad6111cb22edd360bc02771',
  'tentura_unblock':
      '92025cb96596d486847f9165d135c20941844a4b70b09a0fd761de3aa717867d',
};

// Rows whose app action the media tools now cover, with the tool that must
// carry each one. The image routes may instead be excluded with a reason.
const _covered = {
  'gql.PostDraftAttachmentAdd': _postAttach,
  'gql.PostDraftAttachmentRemove': _postDetach,
  'gql.RoomMessageAttachmentAdd': _messageAttach,
  'route.get.api-v2-room-attachments-attachmentid': _attachmentRead,
};
const _imageRoutes = [
  'route.get.api-v2-images-authorid-filename',
  'route.get.api-v2-images-placeholder-filename',
];

void main() {
  Map<String, InventoryJson> rows() => {
    for (final row in inventoryRows(readInventory())) row['id']! as String: row,
  };

  for (final MapEntry(key: id, value: tool) in _covered.entries) {
    test(
      '$id is served by $tool under ${_scopes[tool]} with media evidence',
      () {
        final row = rows()[id]!;
        expect(row['status'], isNot('missing'), reason: id);
        expect(names(row, 'tools'), contains(tool), reason: id);
        expect(names(row, 'visibleUnder'), contains(_scopes[tool]), reason: id);
        _expectEvidence(row, id);
        expect(
          row['authorization'],
          contains(_scopes[tool]),
          reason: '$id must name the MCP scope that admits $tool',
        );
        final schema = _snapshotTools()[tool];
        expect(schema, isA<InventoryJson>(), reason: '$tool is not frozen');
        final input =
            (schema! as InventoryJson)['inputSchema']! as InventoryJson;
        expect(
          input['required'],
          containsAll(_requiredInput[tool]!),
          reason: '$tool required arguments',
        );
      },
    );
  }

  for (final id in _imageRoutes) {
    test('$id names a media tool with evidence or a specific exclusion', () {
      final row = rows()[id]!;
      expect(row['status'], isNot('missing'), reason: id);
      if (row['status'] == 'excluded') {
        // The exclusion must say why: the route serves stored images by key
        // to a bearer session, which an agent never holds.
        final reason = row['exclusionReason'];
        expect(reason, isA<String>(), reason: id);
        expect(
          reason! as String,
          allOf(
            contains('/api/v2/images'),
            matches(RegExp('bearer', caseSensitive: false)),
          ),
          reason: '$id exclusion must name the bearer-only image route',
        );
      } else {
        expect(names(row, 'tools'), isNotEmpty, reason: id);
        _expectEvidence(row, id);
      }
    });
  }

  test('the frozen schema snapshot records every media tool', () {
    final tools = _snapshotTools();
    for (final tool in _scopes.keys) {
      expect(tools, contains(tool));
      final schema = tools[tool]! as InventoryJson;
      final input = schema['inputSchema']! as InventoryJson;
      final properties = input['properties']! as InventoryJson;
      expect(input['required'], containsAll(_requiredInput[tool]!));
      expect(properties.keys, containsAll(_requiredInput[tool]!));
      if (properties['file'] case final InventoryJson file) {
        expect(file['required'], containsAll(_fileFields), reason: tool);
        expect(file['additionalProperties'], isFalse, reason: tool);
        expect(
          (file['properties']! as InventoryJson).keys,
          unorderedEquals(_fileFields),
          reason: '$tool file takes inline content only',
        );
      }
      expect(input['additionalProperties'], isFalse, reason: tool);
      final output = schema['outputSchema']! as InventoryJson;
      final outputProperties = output['properties']! as InventoryJson;
      if (tool != _postDetach) {
        expect(output['required'], contains('attachment'), reason: tool);
        final attachment = outputProperties['attachment']! as InventoryJson;
        expect(
          (attachment['properties']! as InventoryJson).keys,
          containsAll(_attachmentFields),
          reason: tool,
        );
      }
      if (tool == _attachmentRead) {
        expect(output['required'], contains('base64'));
      }
      expect(
        jsonEncode(schema),
        isNot(
          matches(RegExp('url|storage_?key|file_?url', caseSensitive: false)),
        ),
        reason: '$tool takes content or an attachment id, never a reference',
      );
    }
  });

  test('the schemas of every pre-existing tool are unchanged', () {
    final tools = beforeTaxonomyRetirement(_snapshotTools());
    for (final MapEntry(key: tool, value: digest) in _legacyDigests.entries) {
      expect(tools, contains(tool), reason: 'the snapshot lost $tool');
      final original = beforeBatonActions(tool, tools[tool]);
      expect(
        sha256.convert(utf8.encode(jsonEncode(original))).toString(),
        digest,
        reason: '$tool schema changed',
      );
    }
  });

  for (final language in ['en', 'ru']) {
    test('the $language guide describes each media action', () {
      final guide = [
        for (final file in Directory(
          'assets/agent_guide/$language',
        ).listSync().whereType<File>())
          if (file.path.endsWith('.md')) file.readAsStringSync(),
      ].join('\n');
      final passages = guide.split(RegExp(r'\n\s*\n'));
      for (final tool in _scopes.keys) {
        final about = passages.where((p) => p.contains('`$tool`')).toList();
        expect(about, isNotEmpty, reason: '$language guide omits `$tool`');
        expect(
          about,
          contains(
            matches(
              RegExp(_guideTerms[language]![tool]!, caseSensitive: false),
            ),
          ),
          reason: '$language guide must describe what `$tool` does with media',
        );
      }
      expect(
        guide,
        matches(RegExp(r'10\s*(MiB|MB|МиБ|МБ|Мб)')),
        reason: '$language guide must state the 10 MiB file limit',
      );
    });
  }
}

InventoryJson _snapshotTools() =>
    (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
            as InventoryJson)['tools']!
        as InventoryJson;

/// The row names a test file that exists in the repository.
void _expectEvidence(InventoryJson row, String id) {
  final path = row['testPath'];
  expect(path, allOf(isA<String>(), endsWith('_test.dart')), reason: id);
  expect(
    File('$repoRoot/$path').existsSync(),
    isTrue,
    reason: '$id names a missing test file $path',
  );
}
