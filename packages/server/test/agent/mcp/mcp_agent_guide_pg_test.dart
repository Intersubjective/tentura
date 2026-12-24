@Tags(['pg'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../evals/community_onboarding_test_support.dart';
import 'mcp_people_read_pg_fixture.dart' show JsonObject;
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
// Frozen public payloads, not values read from the live registry.
const _legacyPrompts = {
  'tentura_onboard': (
    title: 'Get started with Tentura',
    text:
        'Read the Tentura guide and my overview. Tell me what you can do with '
        'the rights I granted and help me review my profile. Suggest a first '
        'task that could benefit from a Request.',
  ),
  'tentura_add_friends': (
    title: 'Add friends to my Field',
    text:
        'Collect contacts from the sources I choose, remove duplicates, and '
        'show me the list by source. Add only the people I confirm. Suggest '
        'tags and prepare personal invitations for me to send if I ask.',
  ),
  'tentura_todos_to_requests': (
    title: 'Turn to-dos into Requests',
    text:
        'Review my to-dos and propose which ones need other people. Draft '
        'Requests with a clear outcome and the help needed. Show me the '
        'wording before publishing and confirm the recipients before sharing.',
  ),
  'tentura_check_in': (
    title: 'Check what needs my attention',
    text:
        'Check what needs my attention and what changed since the previous '
        'check-in. Tell me only about items that need me. To repeat this, '
        'set up a Claude scheduled task or a Claude Code routine on cron '
        'to run tentura_check_in on the schedule I choose.',
  ),
  'tentura_weekly_review': (
    title: 'Review my week on Tentura',
    text:
        'Summarize what changed in my Requests over the past week, the '
        'outcomes and contributions worth noting, and what still needs '
        'my attention. Suggest priorities for next week.',
  ),
};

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
    'Community onboarding: initialize supplies a concise rights-first briefing',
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
      expect(
        instructions,
        allOf(
          contains(bringNetworkPrompt),
          contains('superconnector-playbook'),
          contains('Ask the user before sending invitations.'),
        ),
      );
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

  test(
    'a client with tools only reads every advertised topic, with the English text of the resource',
    () async {
      final tools = listedMcpTools(await listMcpTools(probe, token));
      final guide = tools.singleWhere((tool) => tool['name'] == _guideTool);
      final fields =
          (guide['inputSchema']! as JsonObject)['properties']! as JsonObject;
      List<String> allowed(String field) =>
          ((fields[field]! as JsonObject)['enum']! as List<Object?>)
              .cast<String>();
      expect(allowed('topic'), unorderedEquals(_topics));
      Future<Object?> read(String topic, String lang) async {
        final result = requireResult(
          await callGuide({'topic': topic, 'lang': lang}),
        );
        expect(result['isError'], isNot(true));
        return (result['structuredContent']! as JsonObject)['markdown'];
      }

      for (final topic in allowed('topic')) {
        final resource = requireResult(
          await probe.post(
            'resources/read',
            token: token,
            revision: _revision,
            params: {'uri': '$_guideUriPrefix$topic'},
          ),
        );
        final english = (resource['contents']! as List<Object?>)
            .cast<JsonObject>()
            .single['text'];
        expect(await read(topic, 'en'), english, reason: topic);
        final russian = await read(topic, 'ru');
        expect(russian, matches('[а-яё]{4,}'), reason: topic);
        expect(russian, isNot(english), reason: topic);
      }
    },
  );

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

  Future<http.Response> prompt(String name, {String? lang}) => probe.post(
    'prompts/get',
    token: token,
    revision: _revision,
    params: {
      'name': name,
      if (lang != null) 'arguments': {'lang': lang},
    },
  );

  group('Community onboarding', () {
    test(
      'adds a workflow without changing existing prompt titles or text',
      () async {
        final response = await probe.post(
          'prompts/list',
          token: token,
          revision: _revision,
        );
        final prompts = requireResult(response)['prompts'];
        expectMcpError(await prompt('tentura_nonexistent_workflow'), -32602);
        for (final entry in _legacyPrompts.entries) {
          expect(
            requireResult(await prompt(entry.key))['messages'],
            _userMessage(entry.value.text),
          );
        }
        expect(
          prompts,
          unorderedEquals([
            for (final entry in _legacyPrompts.entries)
              allOf(
                containsPair('name', entry.key),
                containsPair('title', entry.value.title),
              ),
            allOf(
              containsPair('name', bringNetworkPrompt),
              containsPair('title', 'Bring your network to Tentura'),
            ),
          ]),
        );
      },
    );

    for (final (language, text) in [
      (null, bringNetworkEnglish),
      ('ru', bringNetworkRussian),
    ]) {
      test(
        'returns one user message for ${language ?? 'default English'}',
        () async {
          final response = await prompt(bringNetworkPrompt, lang: language);
          expect(requireResult(response)['messages'], _userMessage(text));
        },
      );
    }

    test(
      'resource and tool-only clients receive the same onboarding playbook',
      () async {
        const topic = 'superconnector-playbook';
        const uri = '$_guideUriPrefix$topic';
        final resource = requireResult(
          await probe.post(
            'resources/read',
            token: token,
            revision: _revision,
            params: {'uri': uri},
          ),
        );
        expect(resource['contents'], [
          allOf(
            containsPair('uri', uri),
            containsPair('mimeType', 'text/markdown'),
          ),
        ]);
        final text = (resource['contents']! as List<Object?>)
            .cast<JsonObject>()
            .single['text'];
        final en = requireResult(await callGuide({'topic': topic}));
        final ru = requireResult(
          await callGuide({'topic': topic, 'lang': 'ru'}),
        );
        for (final result in [en, ru]) {
          expect(result['isError'], isNot(true));
        }
        expect(en['structuredContent'], containsPair('markdown', text));
        _expectGuideText(en, equals(text));
        expect(
          ru['structuredContent'],
          containsPair('markdown', _guideText(topic, 'ru')),
        );
        _expectGuideText(ru, _guideText(topic, 'ru'));
        expect(text, contains('Ask the user before sending invitations.'));
      },
    );
  });

  for (final name in _legacyPrompts.keys) {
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

List<JsonObject> _userMessage(String text) => [
  {
    'role': 'user',
    'content': {'type': 'text', 'text': text},
  },
];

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
