part of 'x04_retired_tools_pg_test.dart';

JsonObject _json(String path) =>
    jsonDecode(File(path).readAsStringSync()) as JsonObject;

const _requestWrites = [
  'request_draft',
  'request_edit',
  'request_create_child',
  'post_create_request',
];
const _fields = {
  'people_add': ['capabilities'],
  'person_update': ['capabilities'],
  'share_update': ['reasons'],
  'request_review_act': ['tags'],
  'request_state': [
    'requirements',
    'requirements_limit',
    'requirements_cursor',
  ],
};
void _checkFields(List<JsonObject> tools, List<String> failures) {
  for (final name in [..._requestWrites, ..._fields.keys]) {
    final tool = tools.singleWhere((t) => t['name'] == 'tentura_$name');
    for (final field in _fields[name] ?? ['needs', 'primary_need']) {
      if (jsonEncode(tool['inputSchema']).contains('"$field"'))
        failures.add('$name advertises $field');
    }
  }
}

void _artifacts() {
  const plans = '../../docs/plans';
  test(
    'frozen schemas and recorded calls preserve all but the reviewed changes, including optional Request close success',
    () {
      final frozen = _json(audit.legacySchemaSnapshot);
      expect(frozen['revision'], legacyRevision);
      final tools = beforeHideAndTrustOptions(
        beforeToolHelp(frozen['tools']! as JsonObject),
      );
      const close = 'tentura_request_close';
      tools[close] = beforeCloseConfirmation(tools[close]! as JsonObject);
      final payloads = _json('test/agent/mcp/legacy_payload_contract.json');
      // The tools map and payload contract at 3da6956e6 (one line per tool),
      // plus the two independent schema additions from assistant-dev
      // (314777d6e): request_cover and request_media_append.
      final before = _json('test/statement_search/previous_tool_contract.json');
      final schemas = before['schemas']! as JsonObject;
      final calls = before['payloads']! as JsonObject;
      _subtractRetired(schemas, calls);
      final differences = <String>[];
      _compare('schemas', schemas, tools, differences);
      _compare('payloads', calls, payloads, differences);
      expect(differences, isEmpty);
    },
  );
  test(
    'coverage retires each name explicitly with no alias, action or visibility claim',
    () {
      final file = File('$plans/mcp-coverage.json');
      final manifest = _json(file.path);
      final baseline =
          _json('$plans/statement-search/baselines.json')['mcpCoverage']!
              as JsonObject;
      expect(
        baseline['sha256'],
        sha256.convert(file.readAsBytesSync()).toString(),
      );
      final removals = jsonRows(manifest['removals'] ?? []);
      expect(removals.map((r) => r['tool']), unorderedEquals(_removed));
      for (final entry in removals) {
        expect(entry['reviewedReason'], matches(r'\S'));
      }
      for (final key in ['actions', 'aliases', 'aliasProbes', 'rows']) {
        expect(
          jsonEncode(manifest[key]),
          isNot(matches(_toolPattern)),
          reason: key,
        );
      }
      final inventory = _json('$plans/statement-search/inventory.json');
      final recorded = <Object?>{};
      for (final row in jsonRows(inventory['rows'])) {
        if (row['category'] == 'mcpTools' && _removed.contains(row['symbol'])) {
          recorded.add(row['symbol']);
          expect(row['decision'], 'remove', reason: '${row['symbol']}');
        }
      }
      expect(recorded, unorderedEquals(_removed));
    },
  );
}

final _toolPattern = RegExp('\\b(${_removed.join('|')})\\b');
void _noOldAdvice(String text, String source) {
  expect(text.trim(), isNotEmpty);
  final retired = _toolPattern.allMatches(text).map((m) => m[0]).toSet();
  expect(retired, isEmpty, reason: source);
  expect(
    text,
    isNot(
      matches(
        RegExp(
          r'''\b(primary_need|help_tags|requirements_cursor|requirements_limit)\b|[`"'](needs|requirements)[`"']|tentura_(?:request_draft|request_edit|post_create_request|request_create_child)[^\n.]*\bneeds\s*:|\bhelp tags\b|capability reasons|tentura_share_update[^\n]*\breasons\b|\breasons\b[^\n]*tentura_share_update|tentura_(person_update|people_add)[^\n]*\bcapabilities\b|\b(?:description|text), needs,|\brows\[\]\.capabilities\b|\b(?:person|phantom|контакт|человек)[^\n.]*\bcapabilities["\x27`]?\s*:|\bneeds and number of admitted|\bnotes? and reasons\b|\brequirements section\b|\b(?:expand|section|раздел)[^\n.]*\brequirements\b''',
          caseSensitive: false,
        ),
      ),
    ),
    reason: source,
  );
}

void _guides(McpPgFixture Function() fixture) {
  for (final lang in ['en', 'ru']) {
    test(
      '$lang tool guide, resources and prompts teach statements and ordinary workflows without taxonomy arguments',
      () async {
        final api = fixture();
        final texts = StringBuffer();
        final prompts = StringBuffer();
        final token = (await api.issue(scopes: authorizeScopes)).access;
        Future<JsonObject> rpc(String method, [JsonObject? params]) async =>
            requireResult(
              await api.probe.post(
                method,
                token: token,
                revision: legacyRevision,
                params: params,
              ),
            );
        final resources = jsonRows((await rpc('resources/list'))['resources']);
        final topics = <String>{};
        for (final resource in resources) {
          final uri = resource['uri']! as String;
          if (!uri.startsWith('tentura://guide/')) continue;
          final topic = uri.split('/').last;
          topics.add(topic);
          final result = await rpc('tools/call', {
            'name': 'tentura_guide',
            'arguments': {'topic': topic, 'lang': lang},
          });
          final text = (result['structuredContent']! as JsonObject)['markdown'];
          expect(
            text,
            File('assets/agent_guide/$lang/$topic.md').readAsStringSync(),
          );
          texts.writeln(text);
          if (lang == 'en') {
            final read = await rpc('resources/read', {'uri': uri});
            expect(jsonRows(read['contents']).single['text'], text);
          }
        }
        final pages = Directory(
          'assets/agent_guide/$lang',
        ).listSync().where((file) => file.path.endsWith('.md'));
        expect(
          topics,
          unorderedEquals(
            pages.map(
              (file) => file.uri.pathSegments.last.replaceFirst('.md', ''),
            ),
          ),
        );
        final list = jsonRows((await rpc('prompts/list'))['prompts']);
        expect(list, isNotEmpty);
        for (final prompt in list) {
          final result = await rpc('prompts/get', {
            'name': prompt['name'],
            'arguments': {'lang': lang},
          });
          expect(result['messages'], isNotEmpty);
          for (final message in jsonRows(result['messages'])) {
            prompts.writeln((message['content']! as JsonObject)['text']);
          }
        }
        final guide = texts.toString();
        for (final tool in [
          'person_note_delete',
          'tags_apply',
          'invitation_create',
          'request_draft',
          'statement_submit',
          'person_statements',
        ]) {
          expect(guide, contains('tentura_$tool'));
        }
        _noOldAdvice(prompts.toString(), 'prompts');
        _noOldAdvice(guide, lang);
      },
    );
  }
  test(
    'the current coverage report no longer offers the retired tools or arguments',
    () {
      final report = File(audit.coverageReport).readAsStringSync();
      // A historical removals section isn't a current tool listing.
      final current = report
          .split(RegExp(r'(?=^##+ )', multiLine: true))
          .where(
            (part) => !RegExp(
              r'^##+ .*\b(removals|removed|retired|historical)\b',
              caseSensitive: false,
            ).hasMatch(part),
          )
          .join();
      expect(current, contains('tentura_request_draft'));
      _noOldAdvice(current, 'coverage');
    },
  );
}

void _todoGrades(McpPgFixture Function() fixture) {
  test(
    'to-do transcripts keep every publication verdict against a draft schema without retired fields',
    () async {
      final todos = readEvalTodos();
      final failures = <String>[];
      final files = Directory('test/agent/evals/fixtures')
          .listSync()
          .map((f) => f.uri.pathSegments.last)
          .where(
            (name) => RegExp(r'^(good|bad)_todos_.*\.jsonl$').hasMatch(name),
          )
          .toSet();
      // Captured by grading the original JSONL at 3da6956e with
      // gradeTodoTranscript, including every check for multi-failure examples.
      final before = _json('test/statement_search/previous_todo_verdicts.json');
      expect(before, isNotEmpty);
      for (final entry in before.entries) {
        expect(files.remove(entry.key), isTrue, reason: entry.key);
        final raw = recordedTodoTranscript(entry.key, todos);
        final grade = gradeTodoTranscript(raw, todos: todos);
        final recorded = entry.value! as JsonObject;
        expect(grade.passed, recorded['passed'], reason: entry.key);
        expect(grade.passed, entry.key.startsWith('good_'), reason: entry.key);
        expect(
          grade.failedChecks,
          unorderedEquals(recorded['failedChecks']! as List),
          reason: entry.key,
        );
        for (final line in const LineSplitter().convert(raw)) {
          if (jsonDecode(line) case {
            'message': {'content': final List<Object?> items},
          }) {
            for (final item in items) {
              if (item case {
                'type': 'tool_use',
                'input': final JsonObject input,
              }) {
                for (final key in ['needs', 'primary_need']) {
                  if (input.containsKey(key))
                    failures.add('${entry.key}: $key');
                }
              }
            }
          }
        }
      }
      expect(
        files,
        isEmpty,
        reason: 'Add the expected verdict for each new transcript',
      );
      expect(failures, isEmpty);
      final api = fixture();
      final token = (await api.issue(scopes: ['requests.write'])).access;
      final draft = (await _list(api, token, currentRevision)).singleWhere(
        (tool) => tool['name'] == 'tentura_request_draft',
      );
      final properties =
          (draft['inputSchema']! as JsonObject)['properties']! as JsonObject;
      expect(properties.keys, containsAll(['title', 'description']));
      expect(
        properties.keys.where({'needs', 'primary_need'}.contains),
        isEmpty,
      );
    },
  );
}

// Only subtract explicit paths. For instance, request_edit.tags and
// candidate_assess.reasons must survive even though other tools lose them.
void _subtractRetired(JsonObject schemas, JsonObject payloads) {
  for (final name in _removed) {
    expect(schemas.remove(name), isNotNull, reason: name);
    expect(payloads.remove(name), isNotNull, reason: name);
  }
  JsonObject schema(String name) => schemas['tentura_$name']! as JsonObject;
  JsonObject payload(String name) => payloads['tentura_$name']! as JsonObject;
  List<Object?> list(String name, String key) =>
      payload(name)[key]! as List<Object?>;
  void drop(String name, String path) {
    final keys = path.split('.');
    var parent = schema(name);
    for (final key in keys.take(keys.length - 1)) {
      parent = parent[key]! as JsonObject;
    }
    expect(parent.remove(keys.last), isNotNull, reason: '$name.$path');
  }

  for (final name in [..._requestWrites, ..._fields.keys]) {
    for (final field in _fields[name] ?? ['needs', 'primary_need']) {
      if (field == 'requirements') continue; // expand enum, not a property
      final nested = name == 'people_add';
      final input = nested ? 'rows[].$field' : field;
      drop(
        name,
        'inputSchema.properties.${nested ? 'rows.items.properties.' : ''}$field',
      );
      expect(
        list(name, 'inputs').remove(input),
        isTrue,
        reason: '$name.$input',
      );
      list(name, 'inputValues').removeWhere(
        (v) =>
            v is String &&
            (v.startsWith('$input=') || v.startsWith('$input[]=')),
      );
    }
  }
  for (final entry in const {
    'request_state': 'requirements',
    'request_child_preview': 'needs',
    'request_descendants': 'items[].needs',
    'request_forward_tree': 'items[].reasons',
    'request_inbound_forwards': 'items[].reasons',
  }.entries) {
    final path = entry.value.replaceFirst(
      'items[].',
      'items.items.properties.',
    );
    drop(entry.key, 'outputSchema.properties.$path');
    expect(
      list(entry.key, 'outputs').remove(entry.value),
      isTrue,
      reason: entry.key,
    );
  }
  final state = schema('request_state')['inputSchema']! as JsonObject;
  final expand = (state['properties']! as JsonObject)['expand']! as JsonObject;
  final values = (expand['items']! as JsonObject)['enum']! as List<Object?>;
  expect(values.remove('requirements'), isTrue);
  expect(
    list('request_state', 'inputValues').remove('expand[]="requirements"'),
    isTrue,
  );
  final person = schema('person_get')['outputSchema']! as JsonObject;
  final full = jsonRows(person['oneOf']).first;
  expect((full['required']! as List<Object?>).remove('help_tags'), isTrue);
  final preview =
      schema('request_child_preview')['outputSchema']! as JsonObject;
  expect((preview['required']! as List<Object?>).remove('needs'), isTrue);

  // These pre-change schemas only declare required keys, not properties.
  // Pin that fact: there is no property (or recorded output path) to drop.
  // The actual response fields are exercised by the seeded HTTP read tests.
  for (final entry in const {
    'person_get': ['help_tags', 'capabilityCues'],
    'people_context': ['items[].help_tags'],
    'candidate_assess': ['offer.help_types'],
  }.entries) {
    final output = schema(entry.key)['outputSchema']! as JsonObject;
    for (final field in entry.value) {
      final key = field.split('.').last;
      expect(
        jsonEncode(output),
        isNot(contains('"$key"')),
        reason: '${entry.key}.$field',
      );
      expect(
        list(entry.key, 'outputs'),
        isNot(contains(field)),
        reason: entry.key,
      );
    }
  }
  for (final examples in [
    schema('share_update')['legacyCalls'],
    payload('share_update')['calls'],
  ]) {
    expect(jsonRows(examples).single.remove('reasons'), ['transport']);
  }
}

// Report every changed path, not two opaque hashes. Object order is immaterial;
// array order (including the recorded call sequence) is preserved.
void _compare(
  String path,
  Object? expected,
  Object? actual,
  List<String> differences,
) {
  if (expected is JsonObject && actual is JsonObject) {
    for (final key in {...expected.keys, ...actual.keys}) {
      if (!expected.containsKey(key)) {
        differences.add('unexpected $path.$key');
      } else if (!actual.containsKey(key)) {
        differences.add('missing $path.$key');
      } else {
        _compare('$path.$key', expected[key], actual[key], differences);
      }
    }
  } else if (expected is List<Object?> && actual is List<Object?>) {
    if (expected.length != actual.length) {
      differences.add(
        '$path length: expected ${expected.length}, got ${actual.length}',
      );
    } else {
      for (var i = 0; i < expected.length; i++) {
        _compare('$path[$i]', expected[i], actual[i], differences);
      }
    }
  } else if (expected != actual) {
    differences.add('$path: expected $expected, got $actual');
  }
}
