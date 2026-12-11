@Tags(['pg'])
library;

import 'dart:convert';

import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../mcp/mcp_pg_fixture.dart';
import '../mcp/mcp_transport_fixture.dart';
import 'dev_mcp_pg_fixture.dart';

const _uiRule =
    'prepare data through dev tools; perform and check the '
    'behaviour under test through the UI';

Future<void> main() => McpPgFixture.register('developer_instructions', (
  fixture,
) {
  late DevMcpRouterFixture router;
  setUpAll(() async {
    router = await DevMcpRouterFixture.start();
  });

  test(
    'the dedicated Blocked fixture is discoverable without adding a normal QA state',
    () async {
      final briefing = requireResult(await router.initialize())['instructions'];
      _expectDeveloperBriefing(briefing, 'initialize');
      for (final section in _qaStateLists(briefing! as String)) {
        expect(
          section,
          isNot(matches(RegExp(r'\bBlocked\b', caseSensitive: false))),
        );
      }
      expect(
        listedMcpToolNames(await router.post('tools/list')),
        contains('dev_participant_blocked'),
      );
    },
  );

  test(
    'initialize briefs QA clients without exposing dev tools on public MCP',
    () async {
      final token = (await fixture().issue()).access;
      final public = requireResult(
        await router.production.sendInitialize(token),
      );
      expect(public['protocolVersion'], legacyRevision);
      final value = public['instructions'];
      expect(value, isA<String>());
      final instructions = value! as String;
      expect(instructions.trim(), isNotEmpty);
      _expectNoDeveloperGuidance(instructions);

      final dev = requireResult(await router.initialize());
      expect(dev['protocolVersion'], legacyRevision);
      _expectDeveloperBriefing(dev['instructions'], 'initialize');
    },
  );

  test(
    'server discovery briefs modern QA clients on puppets and UI testing',
    () async {
      const params = {
        '_meta': {
          'io.modelcontextprotocol/protocolVersion': currentRevision,
          'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
        },
      };
      final token = (await fixture().issue()).access;
      final public = requireResult(
        await router.production.post(
          'server/discover',
          token: token,
          revision: currentRevision,
          params: params,
        ),
      );
      expect(public['resultType'], 'complete');
      expect(public['supportedVersions'], contains(currentRevision));
      // Public discovery currently has no briefing. Check the whole wire
      // result so any future public briefing, including metadata, stays clean.
      _expectNoDeveloperGuidance(jsonEncode(public));

      final dev = requireResult(
        await router.post(
          'server/discover',
          revision: currentRevision,
          params: params,
        ),
      );
      expect(dev['resultType'], 'complete');
      expect(dev['supportedVersions'], contains(currentRevision));
      _expectDeveloperBriefing(dev['instructions'], 'server/discover');
    },
  );
});

void _expectNoDeveloperGuidance(String text) {
  expect(
    text,
    allOf(
      isNot(contains('dev_')),
      isNot(contains('act_as')),
      isNot(matches(RegExp(r'\bdev(?:eloper)? tools\b', caseSensitive: false))),
    ),
  );
}

void _expectDeveloperBriefing(Object? value, String method) {
  expect(value, isA<String>(), reason: '$method must send QA instructions');
  final text = value! as String;
  expect(utf8.encode(text).length, lessThanOrEqualTo(4096));
  expect(
    text,
    allOf(
      matches(RegExp(r'\bpuppets?\b', caseSensitive: false)),
      matches(r'\brun_id\b'),
      matches(r'\bkey\b'),
      matches(r'\bact_as\b'),
      matches(r'\bdev_login_link\b'),
      contains(_uiRule),
    ),
    reason: '$method must explain the developer workflow in English',
  );
}

// The briefing need not contain a state list at all. If it does, inspect the
// list, not prose elsewhere explaining how to use the dedicated fixture.
Iterable<String> _qaStateLists(String briefing) sync* {
  final heading = RegExp(
    r'^[ \t]*(#{1,6}[ \t]+)?(?:normal[ \t]+)?QA[ \t]+states[ \t]*:?([^\n]*)$',
    caseSensitive: false,
    multiLine: true,
  );
  for (final match in heading.allMatches(briefing)) {
    final rest = briefing.substring(match.end).trimLeft();
    final boundary = match[1] == null
        ? RegExp(r'\n[ \t]*\n')
        : RegExp(r'^#{1,6}[ \t]+', multiLine: true);
    yield match[2]!;
    final block = rest.split(boundary).first;
    for (final line in block.split('\n')) {
      final entry = RegExp(r'^\s*(?:[-*+] |\d+[.)] )(.+)$').firstMatch(line);
      if (entry != null) yield entry[1]!;
    }
  }
  // Also recognize standalone Markdown tables whose first column is State.
  final table = RegExp(
    r'^[ \t]*\|[ \t]*(?:QA[ \t]+)?state[ \t]*\|[^\n]*\n(?:[ \t]*\|[^\n]*\n?)+',
    caseSensitive: false,
    multiLine: true,
  );
  for (final match in table.allMatches(briefing)) {
    // Only the state names count, not the descriptive columns.
    yield match[0]!
        .trim()
        .split('\n')
        .map((line) => line.split('|')[1])
        .join('\n');
  }
}
