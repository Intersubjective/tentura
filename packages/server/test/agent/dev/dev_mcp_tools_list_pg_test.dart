@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../authorize/oauth_authorize_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import '../mcp/mcp_people_read_pg_fixture.dart' show overviewTool;
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'blocked_participant_source_guard.dart';
import 'dev_closure_expire_test_support.dart' show devClosureExpireTool;
import 'dev_evidence_test_support.dart';
import 'dev_mcp_pg_fixture.dart';

Future<void> main() => McpPgFixture.register('dev_discovery', (fixture) {
  // Discovery is read-only. Reuse the default router instead of cold-starting
  // a Dart subprocess inside each test's timeout.
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test('every listed tool and nested input has guidance', () async {
    final token = (await fixture().issue(scopes: authorizeScopes)).access;
    for (final revision in ['2025-11-25', '2026-07-28']) {
      final tools = listedMcpTools(
        await listMcpTools(router.production, token, revision: revision),
      );
      _expectDescriptions(tools);
    }
    _expectDescriptions(listedMcpTools(await router.post('tools/list')));
  });

  test(
    'only QA discovery advertises a dedicated Blocked participant fixture',
    () async {
      expectNoProductionParticipantBlockedWriter();
      const name = 'dev_participant_blocked';
      final token = (await fixture().issue(scopes: authorizeScopes)).access;
      expect(
        listedMcpToolNames(await listMcpTools(router.production, token)),
        allOf(contains(overviewTool), isNot(contains(name))),
      );

      final tools = listedMcpTools(await router.post('tools/list'));
      for (final other in tools.where((tool) => tool['name'] != name)) {
        expect(
          jsonEncode(other['inputSchema']),
          isNot(matches(RegExp('"blocked"', caseSensitive: false))),
          reason: '${other['name']} must not advertise a Blocked input',
        );
      }
      final fixtures = tools.where((tool) => tool['name'] == name);
      expect(
        fixtures,
        hasLength(1),
        reason: 'Blocked is available only through its dedicated QA fixture',
      );
      final schema = requireJsonMap(fixtures.single['inputSchema']);
      const ids = ['act_as', 'request_id', 'user_id'];
      expect(schema['type'], 'object');
      expect(schema['additionalProperties'], isFalse);
      expect(schema['required'], unorderedEquals(ids));
      final properties = requireJsonMap(schema['properties']);
      expect(properties.keys, unorderedEquals(ids));
      for (final id in ids) {
        expect(properties[id], containsPair('type', 'string'), reason: id);
      }
    },
  );
  test(
    'developer schemas require a puppet and public discovery omits dev tools',
    () async {
      final token = (await fixture().issue(scopes: authorizeScopes)).access;
      final publicTools = listedMcpTools(
        await listMcpTools(router.production, token),
      );
      final publicNames = publicTools.map((tool) => tool['name']! as String);
      expect(publicNames, contains(overviewTool));
      expect(publicNames.where((name) => name.startsWith('dev_')), isEmpty);

      final developerTools = listedMcpTools(await router.post('tools/list'));
      final agentTools = developerTools.where(
        (tool) => !(tool['name']! as String).startsWith('dev_'),
      );
      expect(
        agentTools.map((tool) => tool['name']),
        unorderedEquals(publicNames),
      );
      for (final tool in agentTools) {
        final schema = requireJsonMap(tool['inputSchema']);
        expect(
          schema['required'],
          contains('act_as'),
          reason: '${tool['name']}',
        );
        expect(
          schema['properties'],
          containsPair('act_as', containsPair('type', 'string')),
          reason: '${tool['name']} must describe the puppet id in its schema',
        );
      }
    },
  );
  test(
    'only QA discovery advertises closure expiry and requires actor and Request',
    () async {
      final token = (await fixture().issue(scopes: authorizeScopes)).access;
      expect(
        listedMcpToolNames(await listMcpTools(router.production, token)),
        allOf(contains(overviewTool), isNot(contains(devClosureExpireTool))),
      );

      final tools = listedMcpTools(await router.post('tools/list'));
      final expiry = tools.where(
        (tool) => tool['name'] == devClosureExpireTool,
      );
      expect(
        expiry,
        hasLength(1),
        reason: 'QA clients can discover closure expiry',
      );
      final schema = requireJsonMap(expiry.single['inputSchema']);
      expect(schema['required'], containsAll(['act_as', 'request_id']));
      final properties = requireJsonMap(schema['properties']);
      for (final name in ['act_as', 'request_id']) {
        expect(properties[name], containsPair('type', 'string'), reason: name);
      }
    },
  );
  test(
    'QA closure mode discovery advertises lapse and early close as optional choices',
    () async {
      final tools = listedMcpTools(await router.post('tools/list'));
      final expiry = tools.singleWhere(
        (tool) => tool['name'] == devClosureExpireTool,
      );
      final schema = requireJsonMap(expiry['inputSchema']);
      expect(schema['required'], unorderedEquals(['act_as', 'request_id']));
      final properties = requireJsonMap(schema['properties']);
      expect(properties, contains('mode'));
      final mode = requireJsonMap(properties['mode']);
      expect(mode['type'], 'string');
      expect(mode['enum'], unorderedEquals(['lapse', 'early_close']));
    },
  );
  test(
    'QA discovery describes the Request deadline advancement arguments',
    () async {
      final tools = listedMcpTools(await router.post('tools/list'));
      final deadline = tools.where(
        (tool) => tool['name'] == 'dev_request_deadline_advance',
      );
      expect(
        deadline,
        hasLength(1),
        reason: 'QA clients can discover the tool',
      );

      final schema = requireJsonMap(deadline.single['inputSchema']);
      expect(schema['type'], 'object');
      expect(schema['additionalProperties'], isFalse);
      expect(
        schema['required'],
        unorderedEquals(['act_as', 'request_id', 'phase']),
      );
      final properties = requireJsonMap(schema['properties']);
      for (final name in ['act_as', 'request_id']) {
        expect(properties[name], containsPair('type', 'string'), reason: name);
      }
      expect(properties['phase'], containsPair('type', 'string'));
      expect(
        requireJsonMap(properties['phase'])['enum'],
        unorderedEquals(['before_due', 'after_due']),
      );
    },
  );
  test(
    'only developer discovery advertises read-only evidence tools',
    () async {
      final evidenceRouter = await DevMcpRouterFixture.start(
        qaAuthToken: evidenceQaToken,
      );
      final token = (await fixture().issue(scopes: authorizeScopes)).access;
      final names = [devEmailLatestTool, devNotificationsRenderedTool];
      final public = listedMcpToolNames(
        await listMcpTools(evidenceRouter.production, token),
      );
      expect(public, contains(overviewTool));
      for (final name in names) {
        expect(public, isNot(contains(name)));
      }
      final developer = listedMcpTools(await evidenceRouter.post('tools/list'));
      _expectDescriptions(developer);
      expect(
        developer
            .where((tool) => names.contains(tool['name']))
            .map((tool) => tool['name']),
        unorderedEquals(names),
      );
      for (final tool in developer.where(
        (tool) => names.contains(tool['name']),
      )) {
        expect(
          tool['annotations'],
          allOf(
            containsPair('readOnlyHint', true),
            containsPair('destructiveHint', false),
          ),
          reason: '${tool['name']}',
        );
      }
    },
  );
  test('QA Post expiry discovery requires only actor and Post IDs', () async {
    final tools = listedMcpTools(await router.post('tools/list'));
    final expiry = tools.where((tool) => tool['name'] == 'dev_post_expire');
    expect(expiry, hasLength(1), reason: 'QA clients can discover Post expiry');

    final schema = requireJsonMap(expiry.single['inputSchema']);
    expect(schema['type'], 'object');
    expect(schema['additionalProperties'], isFalse);
    expect(schema['required'], unorderedEquals(['act_as', 'post_id']));
    final properties = requireJsonMap(schema['properties']);
    expect(properties.keys, unorderedEquals(['act_as', 'post_id']));
    for (final name in ['act_as', 'post_id']) {
      expect(properties[name], containsPair('type', 'string'), reason: name);
    }
  });
  test(
    'QA discovery describes account erasure as destructive and ID-only',
    () async {
      final tools = listedMcpTools(await router.post('tools/list'));
      final erase = tools.where((tool) => tool['name'] == 'dev_user_erase');
      expect(
        erase,
        hasLength(1),
        reason: 'QA clients can discover account erasure',
      );

      final hints = requireJsonMap(erase.single['annotations']);
      expect(hints['destructiveHint'], isTrue);
      expect(hints['readOnlyHint'], isFalse);

      final input = requireJsonMap(erase.single['inputSchema']);
      expect(input['type'], 'object');
      expect(input['additionalProperties'], isFalse);
      expect(input['required'], ['user_id']);
      final inputProperties = requireJsonMap(input['properties']);
      expect(inputProperties.keys, ['user_id']);
      final inputId = requireJsonMap(inputProperties['user_id']);
      expect(inputId['type'], 'string');
      expect(inputId['minLength'], 1);

      final output = requireJsonMap(erase.single['outputSchema']);
      expect(output['type'], 'object');
      expect(output['required'], ['user_id']);
      final outputProperties = requireJsonMap(output['properties']);
      expect(outputProperties.keys, ['user_id']);
      expect(outputProperties['user_id'], containsPair('type', 'string'));
    },
  );
});

void _expectDescriptions(List<Map<String, Object?>> tools) {
  void check(Map<String, Object?> entry, String path) {
    expect(
      entry['description'],
      isA<String>().having((s) => s.trim(), 'text', isNotEmpty),
      reason: path,
    );
  }

  void visit(Map<String, Object?> schema, String path) {
    if (schema['properties'] case final Map<String, Object?> properties) {
      for (final MapEntry(key: key, value: value) in properties.entries) {
        final parameter = requireJsonMap(value);
        check(parameter, '$path.$key');
        final items = parameter['items'];
        final choices =
            parameter['enum'] ??
            (items is Map<String, Object?> ? items['enum'] : null);
        if (choices is List<Object?>) {
          for (final choice in choices) {
            expect(
              parameter['description'],
              contains('$choice'),
              reason: '$path.$key must explain $choice',
            );
          }
        }
        visit(parameter, '$path.$key');
      }
    }
    for (final key in ['items', 'additionalProperties']) {
      if (schema[key] case final Map<String, Object?> nested) {
        visit(nested, '$path.$key');
      }
    }
  }

  expect(tools, isNotEmpty);
  for (final tool in tools) {
    final name = tool['name']! as String;
    check(tool, name);
    visit(requireJsonMap(tool['inputSchema']), name);
  }
}
