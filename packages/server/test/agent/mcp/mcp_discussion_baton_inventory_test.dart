@Tags(['pg', 'repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'mcp_coverage_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _act = 'tentura_discussion_act';
const _entry = 'c02_pg_test.dart';
const _evidence = 'packages/server/test/agent/parity/$_entry';
const _actions = {
  'baton_create': ['body', 'candidates', 'reply_to_message_id'],
  'baton_update': ['baton_id', 'body', 'candidates'],
  'baton_cancel': ['baton_id'],
  'baton_respond': ['baton_id', 'can_help', 'partner_user_id'],
  'baton_partner_respond': ['baton_id', 'inviter_user_id', 'accept'],
  'baton_select': ['baton_id', 'user_id'],
};

Future<void> main() async {
  await McpPgFixture.register('baton_discovery', (fixture) {
    test(
      'discussion writers discover all Baton actions, typed candidates and creation IDs',
      () async {
        final api = fixture();
        final token = (await api.issue(scopes: ['discussions.write'])).access;
        final tools = listedMcpTools(await listMcpTools(api.probe, token));
        final act = tools.singleWhere((t) => t['name'] == _act);
        final schema = requireJsonMap(act['inputSchema']);
        expect(schema['required'], containsAll(['request_id', 'action']));
        final props = requireJsonMap(schema['properties']);
        expect(
          requireJsonMap(props['action'])['enum'],
          containsAll(_actions.keys),
        );
        for (final field in _actions.values.expand((names) => names).toSet()) {
          final type = switch (field) {
            'candidates' => 'array',
            'can_help' || 'accept' => 'boolean',
            _ => 'string',
          };
          expect(props[field], containsPair('type', type), reason: field);
        }
        // A top-level user_id is the optional named selection, not a
        // candidate. Only candidate items have a tier.
        expect(schema['required'], isNot(contains('user_id')));
        expect(props, isNot(contains('tier')));
        final item = requireJsonMap(
          requireJsonMap(props['candidates'])['items'],
        );
        expect(item['type'], 'object');
        expect(item['required'], contains('user_id'));
        expect(item['required'], isNot(contains('tier')));
        final candidate = requireJsonMap(item['properties']);
        expect(candidate['user_id'], containsPair('type', 'string'));
        expect(candidate['tier'], containsPair('type', 'integer'));
        final output = requireJsonMap(
          requireJsonMap(act['outputSchema'])['properties'],
        );
        for (final id in ['baton_id', 'message_id']) {
          expect(output[id], containsPair('type', 'string'));
        }
      },
    );
  });

  for (final suffix in [
    'Create',
    'Update',
    'Cancel',
    'Respond',
    'PartnerRespond',
    'Select',
  ]) {
    final id = 'gql.RoomBaton$suffix';
    test('$id has full discussion action coverage in both inventories', () {
      final row = inventoryRows(
        readInventory(),
      ).singleWhere((r) => r['id'] == id);
      expect(row['status'], 'full');
      expect(names(row, 'tools'), contains(_act));
      expect(row['testPath'], _evidence);
      expect(File('$repoRoot/$_evidence').existsSync(), isTrue);
      final lines = coverageArtifact(
        'md',
      ).split('\n').where((line) => line.contains('`$id`'));
      expect(lines, contains(allOf(matches(r'\bfull\b'), contains(_act))));
      expect(lines, isNot(contains(matches(r'\b(missing|partial)\b'))));
    });
  }

  test(
    'the coverage report links the runnable Baton regression entrypoint',
    () {
      final report = coverageArtifact('md');
      final section = RegExp(
        '^### Agent parity regression tests.*?(?=^#)',
        multiLine: true,
        dotAll: true,
      ).firstMatch(report);
      expect(section?[0], contains(_entry));
      expect(report, contains('test/agent/parity/$_entry'));
    },
  );

  for (final locale in ['en', 'ru']) {
    test(
      'the $locale guide explains Baton fields, eligibility, automatic selection and finality',
      () {
        final guide = File(
          'assets/agent_guide/$locale/requests.md',
        ).readAsStringSync();
        // Accept prose, lists, tables and action subheadings. Use the guide's
        // topic sections, not blank lines, to associate fields with actions.
        final topics = guide.split(RegExp(r'^##\s+', multiLine: true));
        String instructions(String action) => topics
            .where((topic) => topic.contains(action))
            .join(' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase();
        expect(guide, contains(_act));
        expect(guide, contains('request_id'));
        for (final MapEntry(key: action, value: fields) in _actions.entries) {
          final topic = instructions(action);
          expect(topic, contains(action), reason: locale);
          for (final field in [
            ...fields,
            if (action == 'baton_create') ...['user_id', 'tier'],
          ]) {
            expect(
              topic,
              matches(RegExp('\\b$field\\b')),
              reason: '$locale $action: $field',
            );
          }
        }
        final en = locale == 'en';
        final selection = instructions('baton_select');
        expect(
          instructions('baton_create'),
          matches(
            en
                ? 'admitted|(?:room|discussion) (?:member|participant)|access to (?:the )?(?:room|discussion)'
                : 'допущ|принят|(?:участник|доступ).{0,32}(?:обсужд|комнат|запрос)',
          ),
          reason: '$locale: explain who is eligible to be asked',
        );
        // Only count omission language near the standalone selection field,
        // never near partner_user_id or an unrelated optional argument.
        final userIdContext = RegExp(
          r'.{0,60}\buser_id\b.{0,60}',
        ).allMatches(selection).map((match) => match[0]!).join(' ');
        expect(
          userIdContext,
          matches(
            en
                ? 'omit|without|leave out|optional|absent|missing|unset|no `?user_id|not (?:set|specif|provid|pass|sen|giv)'
                : 'без|опуст|пропуст|необязател|отсутств|опущ|не (?:указ|переда|зада|отправ)',
          ),
          reason: '$locale: explain that user_id may be omitted',
        );
        expect(
          selection,
          matches(
            en
                ? 'automat|pick for me|(?:system|tentura|server) (?:will )?(?:pick|choose|select)'
                : 'автомат|выбр.{0,12}за меня|сам[ао]? выбер|выбер.{0,12}сам|(?:система|сервер|tentura) выбер',
          ),
          reason: '$locale: explain how the taker is chosen without user_id',
        );
        expect(
          selection,
          matches(
            en
                ? r'\bfinal\b|irreversible|permanent|(?:cannot|can.t|no ).{0,22}(?:undo|undone|chang|revers|cancel|reselect)'
                : 'окончател|необратим|нельзя.{0,22}(?:отмен|измен|переигр|перевыбр)|не (?:отменить|изменить)',
          ),
          reason: '$locale: warn that a selection is final',
        );
      },
    );
  }
}
