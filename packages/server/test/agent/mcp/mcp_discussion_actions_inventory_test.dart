@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;

const _post = 'tentura_discussion_post';
const _delete = 'tentura_discussion_delete';
const _act = 'tentura_discussion_act';
const _watermarks = 'tentura_discussion_watermarks';
const _evidence = 'packages/server/test/agent/parity/m03_pg_test.dart';

// The app's conversation actions and the MCP tool that must carry each.
const _covered = {
  'gql.BeaconRoomReadWatermarks': _watermarks,
  'gql.MarkThreadSeen': _act,
  'gql.RoomMessageCreate': _post,
  'gql.RoomMessageEdit': _post,
  'gql.RoomMessageMarkSemanticDone': _act,
  'gql.RoomMessageReactionToggle': _act,
  'gql.RoomNowLineUpdate': _act,
};

// The arguments every existing caller already sends: still the only
// required ones, so old payloads keep working.
const _legacyRequired = {
  _post: ['request_id', 'scope', 'body'],
  _delete: ['request_id', 'message_id'],
  _act: ['request_id', 'action'],
};

// Each conversation action as the guide must describe it: its wire names
// and every listed piece of its behaviour, together in one paragraph of the
// Requests guide (where conversations are described), per language. Russian
// patterns avoid \b and \w, which only know ASCII word characters.
const _guideActions =
    <String, ({List<String> names, Map<String, List<String>> does})>{
      'reply': (
        names: [_post, 'reply_to_message_id'],
        does: {
          'en': [r'\brepl(y|ies|ying)\b', r'\bmessage'],
          'ru': ['ответ', 'сообщени'],
        },
      ),
      'explicit mentions': (
        names: [_post, 'mentions', 'user_id', 'offset', 'length'],
        does: {
          'en': [r'\bmention', r'\bmember|\beligible'],
          'ru': ['упомина|упомян', 'участник'],
        },
      ),
      'react': (
        names: [_act, 'react', 'emoji'],
        does: {
          'en': [r'\breaction', r'\bremov|\btoggl|\bagain\b'],
          'ru': ['реакци', 'сним|убира|повторн'],
        },
      ),
      'now line': (
        names: [_act, 'now_line', 'text', 'base_revision'],
        does: {
          'en': [r'\bnext step', r'\brevision', r'\bconflict|\bstale'],
          'ru': ['следующ[а-яё]* шаг', 'ревизи|верси', 'конфликт|устар'],
        },
      ),
      'semantic done': (
        names: [_act, 'semantic_done', 'message_id'],
        does: {
          'en': [r'\bdone\b', r'\bDiscussion\b', r'\bQuestions\b'],
          'ru': ['выполн|сделан|готов', 'Обсуждени', 'Вопрос'],
        },
      ),
      'mark_read': (
        names: [_act, 'mark_read'],
        does: {
          'en': [r'\bseen\b', r'\bread(ing)?\b', r'\b(never|only|alone)\b'],
          'ru': ['просмотр|прочитан', 'чтени|прочт', 'только|никогда'],
        },
      ),
      'watermarks': (
        names: [_watermarks, 'request_id'],
        does: {
          'en': [
            r'\bwatermark',
            r'\bmembers?\b',
            r'\b(seen|read up to|read through|how far)\b',
          ],
          'ru': ['отметк|границ|маркер', 'участник', 'прочит|просмотр'],
        },
      ),
    };

void main() {
  Map<String, InventoryJson> rows() => {
    for (final row in inventoryRows(readInventory())) row['id']! as String: row,
  };

  for (final MapEntry(key: id, value: tool) in _covered.entries) {
    test('$id is full, cites a real test under m03 and names $tool', () {
      final row = rows()[id];
      expect(row, isNotNull, reason: '$id left the inventory');
      if (row!['status'] == 'excluded') {
        expect(
          row['exclusionReason'],
          allOf(isA<String>(), isNot(isEmpty)),
          reason: '$id is excluded without a specific reason',
        );
        return;
      }
      expect(row['status'], 'full', reason: id);
      expect(names(row, 'tools'), contains(tool), reason: id);
      expect(row['testPath'], _evidence, reason: id);
      expect(
        File('$repoRoot/$_evidence').existsSync(),
        isTrue,
        reason: 'The cited evidence must exist',
      );
    });
  }

  test('existing conversation tools keep their required arguments', () {
    final tools = _snapshotTools();
    for (final MapEntry(key: tool, value: required)
        in _legacyRequired.entries) {
      final input = _input(tools, tool);
      expect(input['required'], unorderedEquals(required), reason: tool);
    }
  });

  test('the post schema takes a reply target and explicit mentions', () {
    final input = _input(_snapshotTools(), _post);
    final properties = input['properties']! as InventoryJson;
    expect(properties.keys, containsAll(['reply_to_message_id', 'mentions']));
    final mentions = properties['mentions']! as InventoryJson;
    expect(mentions['type'], 'array');
    final item = mentions['items']! as InventoryJson;
    expect(
      item['required'],
      unorderedEquals(['user_id', 'offset', 'length']),
    );
    expect(item['additionalProperties'], isFalse);
  });

  test('the act schema offers now line and semantic done', () {
    final input = _input(_snapshotTools(), _act);
    final properties = input['properties']! as InventoryJson;
    final actions = (properties['action']! as InventoryJson)['enum'];
    expect(
      actions,
      containsAll([
        'react',
        'poll_vote',
        'baton_respond',
        'baton_partner_respond',
        'baton_select',
        'mark_read',
        'now_line',
        'semantic_done',
      ]),
    );
    expect(properties.keys, containsAll(['text', 'base_revision']));
  });

  test('the watermark read is frozen as a read of one Request', () {
    final tools = _snapshotTools();
    expect(tools, contains(_watermarks));
    final input = _input(tools, _watermarks);
    expect(input['required'], ['request_id']);
    expect(input['additionalProperties'], isFalse);
  });

  for (final language in ['en', 'ru']) {
    for (final MapEntry(key: action, value: spec) in _guideActions.entries) {
      test('the $language Requests guide describes $action', () {
        final paragraphs = File(
          'assets/agent_guide/$language/requests.md',
        ).readAsStringSync().split(RegExp(r'\n\s*\n'));
        final does = [
          for (final pattern in spec.does[language]!)
            RegExp(pattern, caseSensitive: false),
        ];
        expect(
          paragraphs.where(
            (p) =>
                spec.names.every((name) => p.contains('`$name`')) &&
                does.every((d) => d.hasMatch(p)),
          ),
          isNotEmpty,
          reason:
              'No paragraph of the $language Requests guide names '
              '${spec.names.map((n) => '`$n`').join(', ')} and says what '
              '$action does (${does.map((d) => '/${d.pattern}/').join(' and ')})',
        );
      });
    }
  }
}

InventoryJson _snapshotTools() =>
    (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
            as InventoryJson)['tools']!
        as InventoryJson;

InventoryJson _input(InventoryJson tools, String tool) {
  expect(tools, contains(tool), reason: '$tool is not frozen');
  return (tools[tool]! as InventoryJson)['inputSchema']! as InventoryJson;
}
