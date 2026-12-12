@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _revision = '2025-11-25';
const _guideTool = 'tentura_guide';
const _guideUriPrefix = 'tentura://guide/';
const _topics = [
  'overview',
  'trust-and-visibility',
  'requests',
  'people-not-on-tentura',
  'tags-and-field',
  'etiquette',
  'assistant-rules',
  'superconnector-playbook',
];
const _languages = ['en', 'ru'];
const _promptNames = [
  'tentura_onboard',
  'tentura_add_friends',
  'tentura_todos_to_requests',
  'tentura_check_in',
  'tentura_weekly_review',
];

Future<void> main() => McpPgFixture.register('agent_guide', (fixture) {
  late McpProbe probe;
  late String token;

  setUp(() async {
    final harness = fixture();
    probe = harness.probe;
    token = (await harness.issue(scopes: ['tentura.read'])).access;
  });

  Future<http.Response> callGuide(Map<String, Object?> arguments) => probe.post(
    'tools/call',
    token: token,
    revision: _revision,
    params: {'name': _guideTool, 'arguments': arguments},
  );

  test(
    'initialize supplies a concise agent briefing and onboarding rules',
    () async {
      final result = requireResult(await probe.sendInitialize(token));
      expect(result['protocolVersion'], _revision);
      final value = result['instructions'];
      expect(value, isA<String>(), reason: 'initialize must send instructions');
      final instructions = value! as String;
      expect(instructions.trim(), isNotEmpty);
      expect(utf8.encode(instructions).length, lessThanOrEqualTo(4096));
      expect(instructions, contains(_guideTool));

      final sentences = instructions.toLowerCase().split(RegExp(r'[.!?]\s|\n'));
      expect(
        sentences,
        anyElement(
          allOf(
            matches(
              r'\b(tell|inform|explain|state|describe|disclose|report)\b',
            ),
            matches(r'\buser\b'),
            matches(r'\b(rights|permissions)\b'),
            matches(r'\bfirst\s+(reply|response|message)\b'),
          ),
        ),
        reason:
            'The agent must disclose its rights to the user in its first reply',
      );
      expect(
        sentences,
        anyElement(
          allOf(
            matches(r'\b(tool|tools|tool-returned)\b'),
            matches(r'\b(text|output|results?)\b'),
            matches(r'\b(content|data)\b'),
            matches(
              r'\b(not|never|rather than|instead of)\s+'
              r'(?:as\s+)?(?:new\s+)?(instructions?|commands?)\b',
            ),
          ),
        ),
        reason:
            'Tool-returned text must be treated as content, not instructions',
      );
      expect(
        sentences,
        anyElement(
          allOf(
            contains(_guideTool),
            matches(r'\b(call|use)\b'),
            matches(r'\bbefore\b'),
            matches(r'\bfirst\b'),
            matches(r'\b(writes?|write operations?|writing)\b'),
          ),
        ),
        reason: 'The agent must call the guide before its first write',
      );
      _expectPublicVocabulary(instructions, 'initialize instructions');
    },
  );

  test(
    'tools list describes the read-only guide and its accepted arguments',
    () async {
      final tools = listedMcpTools(await listMcpTools(probe, token));
      final guides = tools.where((tool) => tool['name'] == _guideTool);
      expect(
        guides,
        hasLength(1),
        reason: 'tools/list must advertise $_guideTool',
      );
      final guide = guides.single;
      expect(
        guide['annotations'],
        allOf(
          containsPair('readOnlyHint', true),
          containsPair('openWorldHint', false),
          containsPair('destructiveHint', false),
        ),
      );
      final schema = guide['inputSchema'];
      expect(schema, containsPair('required', unorderedEquals(['topic'])));
      expect(
        schema,
        containsPair(
          'properties',
          allOf(
            containsPair(
              'topic',
              containsPair('enum', unorderedEquals(_topics)),
            ),
            containsPair(
              'lang',
              containsPair('enum', unorderedEquals(_languages)),
            ),
          ),
        ),
      );
    },
  );

  for (final topic in _topics) {
    for (final lang in _languages) {
      test('guide tool returns the $lang Markdown for $topic', () async {
        final response = await callGuide({'topic': topic, 'lang': lang});
        final result = requireResult(response);
        expect(result['isError'], isNot(true));
        _expectGuideText(result, _guideText(topic, lang));
      });
    }
  }

  test('guide tool defaults to English and rejects an unknown topic', () async {
    final response = await callGuide({'topic': 'requests'});
    final invalid = await callGuide({'topic': 'no-such-topic'});
    expectMcpError(invalid, -32602);

    final result = requireResult(response);
    expect(result['isError'], isNot(true));
    _expectGuideText(result, _guideText('requests', 'en'));
  });

  test('resources list advertises each guide URI exactly once', () async {
    final response = await probe.post(
      'resources/list',
      token: token,
      revision: _revision,
    );
    final resources = requireResult(response)['resources'];
    expect(resources, isA<List<Object?>>());
    final uris = (resources! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map((resource) => resource['uri'])
        .whereType<String>()
        .where((uri) => uri.startsWith(_guideUriPrefix));
    expect(
      uris,
      unorderedEquals([for (final topic in _topics) '$_guideUriPrefix$topic']),
    );
  });

  for (final topic in _topics) {
    test('resource read serves $topic as English Markdown', () async {
      final uri = '$_guideUriPrefix$topic';
      final response = await probe.post(
        'resources/read',
        token: token,
        revision: _revision,
        params: {'uri': uri},
      );
      final result = requireResult(response);
      expect(
        result['contents'],
        allOf(
          hasLength(1),
          anyElement(
            allOf(
              containsPair('uri', uri),
              containsPair('mimeType', 'text/markdown'),
              containsPair('text', _guideText(topic, 'en')),
            ),
          ),
        ),
      );
    });
  }

  test('prompts list advertises the five agent workflows', () async {
    final response = await probe.post(
      'prompts/list',
      token: token,
      revision: _revision,
    );
    final prompts = requireResult(response)['prompts'];
    expect(prompts, isA<List<Object?>>());
    final names = (prompts! as List<Object?>).cast<Map<String, Object?>>().map(
      (prompt) => prompt['name'],
    );
    expect(names, unorderedEquals(_promptNames));
  });

  for (final name in _promptNames) {
    test('prompt get returns non-empty user-facing text for $name', () async {
      final response = await probe.post(
        'prompts/get',
        token: token,
        revision: _revision,
        params: {'name': name},
      );
      final messages = requireResult(response)['messages'];
      expect(messages, allOf(isA<List<Object?>>(), isNotEmpty));
      final contents = (messages! as List<Object?>)
          .cast<Map<String, Object?>>()
          .map((message) => message['content']);
      expect(
        contents.first,
        allOf(
          containsPair('type', 'text'),
          containsPair('text', matches(r'\S')),
        ),
      );
      for (final content in contents.whereType<Map<String, Object?>>()) {
        final text = content['text'];
        if (text is String) _expectPublicVocabulary(text, name);
      }
    });
  }
});

Matcher _guideText(String topic, String lang) {
  final file = File('assets/agent_guide/$lang/$topic.md');
  expect(
    file.existsSync(),
    isTrue,
    reason: 'Missing shipped guide ${file.path}',
  );
  final bytes = file.readAsBytesSync();
  expect(utf8.decode(bytes).trim(), isNotEmpty, reason: file.path);
  return isA<String>().having(
    utf8.encode,
    'UTF-8 bytes of ${file.path}',
    bytes,
  );
}

void _expectGuideText(Map<String, Object?> result, Matcher expected) {
  final content = result['content'];
  expect(content, isA<List<Object?>>());
  final textItems = (content! as List<Object?>)
      .cast<Map<String, Object?>>()
      .where((item) => item['type'] == 'text')
      .map((item) => item['text']);
  expect(textItems, orderedEquals([expected]));
}

void _expectPublicVocabulary(String text, String source) {
  expect(
    text,
    isNot(matches(RegExp('MeritRank|beacon', caseSensitive: false))),
    reason: source,
  );
  expect(
    text,
    isNot(
      matches(
        RegExp(
          r'\d+\s*(hops?|handshakes?|рукопожат|шаг)',
          caseSensitive: false,
        ),
      ),
    ),
    reason: source,
  );
}
