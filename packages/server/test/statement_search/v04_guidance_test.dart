@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:tentura_server/api/controllers/mcp/mcp_agent_guide.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';
import 'package:tentura_server/env.dart';
import 'package:test/test.dart';

import 'statement_contract_fixture.dart' show artifact, contract, repo;

const _guideRoot = 'packages/server/assets/agent_guide';
const _coverage = 'docs/plans/mcp-coverage.md';
const _privacy = 'docs/legal/privacy.md';
const _terms = 'docs/legal/terms-ai-assistants.md';
const _deploy = 'docs/production-deploy.md';
const _erasure = 'docs/privacy-deletion-runbook.md';
const _replacement = 'docs/plans/capability-statement-search.md';
const _adrs = [
  'docs/adr/0001-capability-event-storage.md',
  'docs/adr/0012-subjective-help-tag-evidence.md',
];
const _locales = ['en', 'ru'];

String _read(String path) => artifact(path).readAsStringSync();
Iterable<String> _markdown(String dir) => Directory('${repo.path}/$dir')
    .listSync()
    .whereType<File>()
    .where((file) => file.path.endsWith('.md'))
    .map((file) => '$dir/${file.uri.pathSegments.last}');
Map<String, String> _guides(String locale) => {
  for (final path in _markdown('$_guideRoot/$locale')) path: _read(path),
};

// Keep subsection content until a sibling or ancestor heading.
Iterable<({String title, String body})> _sections(
  String text, {
  bool includeNested = true,
}) sync* {
  final headings = RegExp(
    r'^(#{1,6})[ \t]+(.+)$',
    multiLine: true,
  ).allMatches(text).toList();
  for (var i = 0; i < headings.length; i++) {
    final heading = headings[i];
    final end = headings
        .skip(i + 1)
        .firstWhereOrNull(
          (next) => !includeNested || next[1]!.length <= heading[1]!.length,
        );
    yield (
      title: heading[2]!,
      body: text.substring(heading.end, end?.start).trim(),
    );
  }
}

extension<T> on Iterable<T> {
  T? firstWhereOrNull(bool Function(T) predicate) {
    for (final value in this) {
      if (predicate(value)) return value;
    }
    return null;
  }
}

String _section(String text, String title) =>
    _sections(
      text,
    ).firstWhereOrNull((s) => _re(title).hasMatch(s.title))?.body ??
    '';
RegExp _re(String source) =>
    RegExp(source, caseSensitive: false, unicode: true);

final _link = RegExp(
  r'''\]\(<?([^\s)>]+)>?(?:\s+"[^"]*")?\)|\bhref=["']([^"']+)["']|^ {0,3}\[[^\]\n]+\]:[ \t]*<?([^\s>]+)>?''',
  multiLine: true,
);
String _destination(RegExpMatch match) => (match[1] ?? match[2] ?? match[3])!;
String _withoutFences(String text) => text.replaceAllMapped(
  RegExp(
    r'^ *(?:```|~~~)[^\n]*\n[\s\S]*?^ *(?:```|~~~)[^\n]*$',
    multiLine: true,
  ),
  (m) => '\n' * '\n'.allMatches(m[0]!).length,
);

Uri? _localLink(File source, String target) {
  final uri = Uri.tryParse(target);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      target.startsWith('/')) {
    return null;
  }
  return source.uri.resolveUri(uri);
}

Set<String> _anchors(String text) {
  final duplicates = <String, int>{};
  return {
    for (final m in RegExp(
      r'''\b(?:id|name)=["']([^"']+)["']''',
    ).allMatches(text))
      m[1]!,
    for (final section in _sections(text))
      if (section.title.isNotEmpty)
        () {
          final slug = section.title
              .toLowerCase()
              .replaceAll(RegExp(r'[^\p{L}\p{N}\s_-]', unicode: true), '')
              .trim()
              .replaceAll(RegExp(r'\s'), '-');
          final count = duplicates.update(
            slug,
            (n) => n + 1,
            ifAbsent: () => 0,
          );
          return count == 0 ? slug : '$slug-$count';
        }(),
  };
}

List<String> _brokenLinks(File source) {
  final text = _withoutFences(source.readAsStringSync());
  return [
    for (final m in _link.allMatches(text))
      if (_localLink(source, _destination(m)) case final target?)
        if (!_targetExists(target)) '${source.path}: ${_destination(m)}',
  ];
}

bool _targetExists(Uri target) {
  final path = Uri(
    scheme: 'file',
    path: Uri.decodeComponent(target.path),
  ).toFilePath();
  if (Directory(path).existsSync()) return target.fragment.isEmpty;
  final file = File(path);
  return file.existsSync() &&
      (target.fragment.isEmpty ||
          _anchors(
            _withoutFences(file.readAsStringSync()),
          ).contains(Uri.decodeComponent(target.fragment)));
}

final _legacy = _re(
  r'\b(?:capability (?:labels?|chips?|acknowledg\w*|confirmations?|cues?)|help[- ]tags?|routing[- ]mutes?|primary_?need|forward[- _]?reasons?|help[- _]?types?|need slugs?|edit[_ ]?capabilities[_ ]?(?:dialog|sheet)|invite[- ]accepted capability prompts|capabilities, settings)\b|`needs`|\b(?:request needs (?:field|slugs)|needs / primary_need)\b|тег[а-я]* помощи|метк[а-я]* навыков|подтверждени[а-я]* навыков',
);
final _historical = _re(
  r'\b(?:removed|retired|superseded|historical|no longer|formerly|used to|(?:will|does|to) remov(?:e|es)|(?:are|is) being removed)\b|удал[а-я]*|устаревш[а-я]*|больше не',
);

List<String> _legacyFindings(String path, String content) {
  final lines = const LineSplitter().convert(content);
  var retired = false;
  var historicalHeadingLevel = 0;
  var retirementList = false;
  return [
    for (var i = 0; i < lines.length; i++)
      ...() {
        final line = lines[i];
        if (path == _coverage && line.startsWith('## ')) {
          retired = _re(r'^## Retired taxonomy\s*$').hasMatch(line);
        }
        final heading = RegExp(r'^(#+) +(.+)$').firstMatch(line);
        if (heading != null) {
          final level = heading[1]!.length;
          if (level <= historicalHeadingLevel) historicalHeadingLevel = 0;
          if (_historical.hasMatch(heading[2]!)) historicalHeadingLevel = level;
        }
        if (line.trim().isEmpty || heading != null) retirementList = false;
        if (_historical.hasMatch(line) && line.trimRight().endsWith(':')) {
          retirementList = true;
        }
        if (retired || historicalHeadingLevel > 0) return <String>[];
        if (retirementList && _re(r'^\s*(?:[-*]|\d+\.)\s').hasMatch(line)) {
          return <String>[];
        }
        // A removal sentence must not hide a separate recommendation.
        return [
          for (final clause in line.split(RegExp(r'(?<=[.!?;])\s+')))
            if (_legacy.hasMatch(clause) && !_historical.hasMatch(clause))
              '$path:${i + 1}: ${clause.trim()}',
        ];
      }(),
  ];
}

final _tool = RegExp(r'\btentura_[a-z][a-z0-9_]*\b');
Set<String> _tools(String text) =>
    _tool.allMatches(text).map((m) => m[0]!).toSet();

// The tool names identify what a guide section documents, regardless of its
// translated title. Do not join sibling sections or use the whole document:
// a reader must find the explanation alongside the tools it describes.
String _guideSection(Map<String, String> guides, Set<String> tools) {
  String? result;
  for (final document in guides.values) {
    for (final section in _sections(document, includeNested: false)) {
      if (!_tools(section.body).containsAll(tools)) continue;
      final candidate = '${section.title}\n${section.body}';
      if (result == null || candidate.length < result.length) {
        result = candidate;
      }
    }
  }
  return result ?? '';
}

const _authoringTools = {
  'tentura_statement_submit',
  'tentura_statement_reviews',
};
const _searchTools = {
  'tentura_field_search',
  'tentura_request_forward_candidates',
};

Map<String, Set<String>> _schemas() {
  final data = jsonDecode(_read('docs/plans/mcp-legacy-schemas.json'));
  if (data case {'tools': final Map<String, Object?> tools}) {
    final schemas = <String, Set<String>>{};
    for (final entry in tools.entries) {
      switch (entry.value) {
        case {'inputSchema': {'properties': final Map<String, Object?> keys}}:
          schemas[entry.key] = keys.keys.toSet();
        case {'inputSchema': final Map<String, Object?> input}
            when !input.containsKey('properties'):
          schemas[entry.key] = {};
        default:
          fail('Invalid schema for ${entry.key}');
      }
    }
    return schemas;
  }
  fail('MCP schema snapshot is missing tools');
}

final _key = RegExp(r'`([a-z][a-z0-9_]*)(?:`|\s*:[^`]*`)');
final _inputCue = _re(
  r'\b(?:takes?|accepts?|with|pass|supply|send|add|set|as)\s+(?:(?:an? |the |optional |current |new |whole )*`)|(?:принимает|передайте|передавайте|добавьте|по|с|как)\s+`',
);
final _continuation = _re(
  r'^(?:,\s*(?:(?:and|or|и|или)\s+)?|\s+(?:and|or|и|или)\s+)(?:(?:the|an?|optional|whole|current|new|необязательный|текущий|новый)\s+)*',
);

Iterable<String> _inputList(String text) sync* {
  var rest = text;
  while (true) {
    final field = _key.matchAsPrefix(rest);
    if (field == null) return;
    yield field[1]!;
    rest = rest.substring(field.end);
    final separator = _continuation.matchAsPrefix(rest);
    if (separator == null) return;
    rest = rest.substring(separator.end);
  }
}

List<String> _schemaFindings(
  String path,
  String text,
  Map<String, Set<String>> schemas, {
  Set<String> promptNames = const {},
}) {
  // tools/list and prompts/get have separate namespaces. Verify each
  // reference in context so a prompt name used as a tool still fails.
  final prompt = RegExp(
    '`prompts/get` (?:with name|с именем) `(tentura_[a-z0-9_]+)`',
  );
  final references = text.replaceAllMapped(prompt, (match) {
    return promptNames.contains(match[1]) ? '' : match[0]!;
  });
  final findings = [
    for (final tool in _tools(references))
      if (!schemas.containsKey(tool)) '$path: unknown tool $tool',
  ];
  final sections = _sections(text, includeNested: false).toList();
  final bodies = sections.isEmpty ? [text] : sections.map((s) => s.body);
  final documentedTools = _re(
    r'^tentura_(?:statements?_|person_statements$|feedback_)',
  );
  void check(String tool, Iterable<String> args) {
    final allowed = schemas[tool];
    if (allowed == null) return;
    for (final arg in args.toSet().difference(allowed)) {
      findings.add('$path: $tool has no input argument $arg');
    }
  }

  for (final body in bodies) {
    final mentioned = _tools(body);
    final searchesStatements =
        mentioned.containsAll(_searchTools) ||
        (mentioned.any(_searchTools.contains) &&
            _re(
              'approved statements?|одобрен[а-я]* (?:запис|утверждени)',
            ).hasMatch(body));
    if (!searchesStatements && !mentioned.any(documentedTools.hasMatch)) {
      continue;
    }
    String? current;
    for (final paragraph in body.split(RegExp(r'\n[ \t]*\n'))) {
      final paragraphTools = _tools(paragraph);
      if (paragraphTools.contains('tentura_field_search')) {
        current = 'tentura_field_search';
      }
      final sharedWrites = _re(
        '^every change|^для каждого изменения',
      ).hasMatch(paragraph);
      for (final sentence in paragraph.split(
        RegExp(r'(?<=[.!?])\s+|\n(?=- )'),
      )) {
        final names = _tools(sentence).toList();
        if (names.isNotEmpty) current = names.last;
        final targets = <String>[];
        if (sharedWrites) {
          targets.addAll(
            mentioned.where(
              (name) => _re(
                r'^tentura_statement_(?:submit|edit|withdraw|remove|report)$',
              ).hasMatch(name),
            ),
          );
        } else if (_re('these three|для этих тр[её]х').hasMatch(sentence)) {
          targets.addAll(
            paragraphTools.where(
              (name) => name.startsWith('tentura_feedback_prompt_'),
            ),
          );
        } else if (_re('as `card_id`|как `card_id`').hasMatch(sentence) &&
            names.contains('tentura_attention')) {
          // The source is an attention result; card_id is input to feedback.
          targets.addAll(
            paragraphTools.where(
              (name) => name.startsWith('tentura_feedback_prompt'),
            ),
          );
        } else if (current != null) {
          targets.add(current);
        }
        final arguments = <String>{};
        for (final cue in _inputCue.allMatches(sentence)) {
          arguments.addAll(_inputList(sentence.substring(cue.end - 1)));
        }
        if (names.length == 1 || sharedWrites || targets.length > 1) {
          arguments.addAll(
            RegExp(
              r'`([a-z][a-z0-9_]*)\s*:',
            ).allMatches(sentence).map((m) => m[1]!),
          );
        }
        if (_re(
          'every change|кажд(?:ое|ого) изменени|these three|для этих тр[её]х',
        ).hasMatch(sentence)) {
          arguments.addAll(
            _key
                .allMatches(sentence)
                .map((m) => m[1]!)
                .where((arg) => arg != 'confirmation_required'),
          );
        }
        for (final target in targets) {
          check(target, arguments.where((arg) => !arg.startsWith('tentura_')));
        }
      }
    }
  }
  return findings.toSet().toList();
}

void _clauses(String text, Map<String, String> checks, List<String> problems) {
  final prose = text.replaceAll(RegExp(r'\s+'), ' ');
  for (final entry in checks.entries) {
    if (!_re(entry.value).hasMatch(prose)) problems.add(entry.key);
  }
}

String _russian(String text) => RegExp(
  r'<div\b[^>]*\blang="ru"[^>]*>([\s\S]*?)</div>',
).allMatches(text).map((m) => m[1]!).join('\n');
String _row(String text, String category) =>
    const LineSplitter()
        .convert(text)
        .firstWhereOrNull(
          (line) => _re('^\\|\\s*(?:$category)\\s*\\|').hasMatch(line),
        ) ??
    '';

bool _claimsLifecycleErasure(String row) {
  const erasure = r'delet\w*|eras\w*|purg\w*';
  const trigger = r'withdraw\w*|withdr[ae]w\w*|remov\w*|expir\w*|30[- ]days?';
  final assertions = row
      .replaceAll(_re('[`*]'), '')
      // Remove explicit denials, not assertions with a delayed cutoff (e.g.
      // "not deleted until it expires"). A visibility change is not erasure.
      .replaceAll(
        _re(
          "\\b(?:not|never|no|doesn['’]t|don['’]t|won['’]t|cannot|can['’]t)\\s+(?:(?:be|permanently|cause|result in|lead to)\\s+)*(?:$erasure)\\b(?!\\s+until)",
        ),
        '',
      )
      .replaceAll(
        _re(
          r'\b(?:not (?:on|when|after|by|if)|regardless of|even if)\b[^.!?;|]*',
        ),
        '',
      );
  return assertions
      .split(_re(r'[.!?;|]|\bbut\b|\buntil\b(?=[^.!?;|]*\baccount\b)'))
      .any(
        (clause) =>
            _re('\\b(?:$erasure)\\b').hasMatch(clause) &&
            _re('\\b(?:$trigger)\\b').hasMatch(clause),
      );
}

String _historicalDecision(String text) =>
    text.replaceAll(_link, ']').replaceAll(RegExp(r'\s+'), ' ');

void main() {
  test(
    'superseded ADRs point to the replacement without rewriting their decisions',
    () {
      final problems = <String>[];
      final hashes = <String>[];
      for (final path in _adrs) {
        final source = _read(path);
        final status = _section(source, r'^Status$');
        if (!_re(r'\bsuperseded\b').hasMatch(status)) {
          problems.add('$path: Status does not say superseded');
        }
        final targets = _link
            .allMatches(status)
            .map((m) => _localLink(artifact(path), _destination(m)));
        if (!targets.any(
          (uri) =>
              uri?.removeFragment() == artifact(_replacement).uri &&
              _targetExists(uri!),
        )) {
          problems.add('$path: Status has no resolving link to $_replacement');
        }
        final indexRow = _read('docs/README.md')
            .split('\n')
            .singleWhere(
              (line) =>
                  line.startsWith('|') &&
                  line.contains('adr/${path.split('/').last}'),
              orElse: () => '',
            );
        if (!_re(r'\bsuperseded\b').hasMatch(indexRow)) {
          problems.add('$path: docs index row does not say superseded');
        }
        // Preserve the actual decisions, not just empty historical headings.
        final decision = _sections(source)
            .where((s) => s.title.startsWith('Decision'))
            .map((s) => s.body)
            .join('\n');
        hashes.add(
          sha256.convert(utf8.encode(_historicalDecision(decision))).toString(),
        );
      }
      expect(hashes, [
        '53443aeec4b85bb1d210aeaff75312093927e5c478391c33b2ab69adae7f806e',
        '5ac4151589eb1a2c88f25cb1195c14c696dab082fbdd90791ae7e5e55a48ad1e',
      ]);
      expect(problems, isEmpty);
    },
  );

  test(
    'active guidance recommends no retired taxonomy and still permits personal information',
    () {
      const fixture = 'fixture.md';
      expect(
        _legacyFindings(
          fixture,
          'Use personal tags, private notes and the read capability; routing mutes were removed.',
        ),
        isEmpty,
      );
      for (final sentence in [
        'Add capability labels to the profile.',
        'Use capability chips.',
        'Choose help tags.',
        'Set routing mutes.',
        'Send `needs`.',
        'Set primary_need.',
        'Choose forward reasons.',
        'Choose help types.',
        'Add capability acknowledgements.',
        'React to invite-accepted capability prompts.',
        'Capabilities, settings, account',
        'Open EditCapabilitiesDialog.',
        'Выберите теги помощи.',
      ]) {
        expect(
          _legacyFindings(fixture, 'Use personal tags.\n$sentence'),
          hasLength(1),
        );
        expect(
          _legacyFindings(fixture, 'Use personal tags.\n$sentence').single,
          startsWith('$fixture:2:'),
        );
      }
      expect(
        _legacyFindings(
          fixture,
          'Help tags were removed. Still choose routing mutes.',
        ),
        ['$fixture:1: Still choose routing mutes.'],
      );
      expect(
        _legacyFindings(
          _coverage,
          '## Retired taxonomy\nUse help tags.\n## Current\nUse help tags.',
        ),
        ['$_coverage:4: Use help tags.'],
      );
      final paths = [
        'CONTEXT.md',
        'docs/README.md',
        'docs/Tentura_current_status_quo.md',
        'docs/beacon-evaluation-principles.md',
        'docs/client-ui-inventory.md',
        ..._markdown('docs/features'),
        ..._markdown('docs/legal'),
        _deploy,
        _coverage,
        for (final locale in _locales) ..._guides(locale).keys,
      ];
      expect([
        for (final path in paths) ..._legacyFindings(path, _read(path)),
      ], isEmpty);
    },
  );

  group('assistant guidance', () {
    test(
      'documents advertised tools, valid inputs and the approval deadline in both languages',
      () {
        final schemas = _schemas();
        final reports = _schemaFindings('fixture.md', '''
## Send a profile entry
- `tentura_statement_submit` takes `subject_id`, `unknown_input` and `text`.
- `tentura_unknown_tool` lists results.

## Find people who may be able to help
Search approved statements for relevant experience.
- Call `tentura_request_forward_candidates` with `request_id` and `surprise: true`.

## После завершения запроса
- Вызовите `tentura_feedback_prompt` с `card_id` и `operation_id`.
''', schemas);
        expect(
          reports,
          unorderedEquals([
            'fixture.md: tentura_statement_submit has no input argument unknown_input',
            'fixture.md: unknown tool tentura_unknown_tool',
            'fixture.md: tentura_request_forward_candidates has no input argument surprise',
            'fixture.md: tentura_feedback_prompt has no input argument operation_id',
          ]),
        );
        expect(
          _schemaFindings('fixture.md', '''
## Read and write profile entries
- `tentura_statement_reviews` with `revision_id` returns a `decision`.

Every change needs `people.write` and `operation_id`. To retry, pass `confirm: true`.

- `tentura_statement_submit` takes `subject_id` and `text`.
''', schemas),
          isEmpty,
        );
        final promptNames = loadMcpAgentGuide().prompts.keys.toSet();
        expect(
          _schemaFindings(
            'fixture.md',
            'Use `prompts/get` with name `tentura_check_in`.',
            schemas,
            promptNames: promptNames,
          ),
          isEmpty,
        );
        expect(
          _schemaFindings(
            'fixture.md',
            'Call `tentura_check_in` as a tool.',
            schemas,
            promptNames: promptNames,
          ),
          ['fixture.md: unknown tool tentura_check_in'],
        );
        final toolSets = <Set<String>>[];
        final reportsByGuide = <String>[];
        for (final locale in _locales) {
          final guides = _guides(locale);
          toolSets.add(
            _tools(guides.values.join('\n'))
                .where(
                  (t) => _re(
                    r'^tentura_.*statements?\b|^tentura_.*statements?_|^tentura_feedback_',
                  ).hasMatch(t),
                )
                .toSet(),
          );
          for (final entry in guides.entries) {
            reportsByGuide.addAll(
              _schemaFindings(
                entry.key,
                entry.value,
                schemas,
                promptNames: promptNames,
              ),
            );
          }
        }
        expect(
          toolSets.first,
          containsAll(['tentura_statement_submit', 'tentura_feedback_prompt']),
        );
        expect(toolSets.last, toolSets.first);

        final policy = contract('policy');
        int value(String key) =>
            (policy[key]! as Map<String, dynamic>)['value'] as int;
        expect(value('authorLimit'), statementAuthorLimit);
        expect(value('pairLimit'), statementPairLimit);
        expect(
          '${(policy['pairLimit']! as Map<String, dynamic>)['unit']}',
          contains('per ${statementPairWindow.inDays} days'),
        );
        expect(value('cooldown'), statementCooldown.inDays);
        expect(value('pendingExpiry'), statementPendingExpiry.inDays);
        final problems = [...reportsByGuide];
        const a = statementAuthorLimit;
        const p = statementPairLimit;
        final w = statementPairWindow.inDays;
        final c = statementCooldown.inDays;
        final e = statementPendingExpiry.inDays;
        for (final locale in _locales) {
          _clauses(
            _guides(locale).values.join('\n'),
            locale == 'en'
                ? {
                    'EN daily per author':
                        '\\b$a\\b[^.!?]{0,100}(?:a day|per day|daily)',
                    'EN same person rolling cap':
                        '\\b$p\\b[^.!?]{0,85}\\b$w\\s+days[^.!?]{0,90}same person',
                    'EN minimum spacing':
                        '(?:at least|minimum|no less than)\\s+$c\\s+days',
                    'EN unanswered approval expiry':
                        '(?=[^.!?]*(?:pending|unanswered|waiting))(?=[^.!?]*\\b$e\\s+days)(?=[^.!?]*(?:can no longer|cannot|can.t|expires?))(?=[^.!?]*approv)[^.!?]+',
                  }
                : {
                    'RU daily per author':
                        '\\b$a\\b[^.!?]{0,100}(?:в день|за день|в сутки)',
                    'RU same person rolling cap':
                        '\\b$p\\b[^.!?]{0,85}\\b$w\\s+дней[^.!?]{0,90}(?:одном и том же|одном человеке)',
                    'RU minimum spacing':
                        '(?:не меньше|не менее|как минимум)\\s+$c\\s+дней',
                    'RU unanswered approval expiry':
                        '(?=[^.!?]*(?:жд[её]т|ожида|без ответа))(?=[^.!?]*\\b$e\\s+дней)(?=[^.!?]*(?:нельзя|невозможно|не получится))(?=[^.!?]*одобр)[^.!?]+',
                  },
            problems,
          );
        }
        expect(problems, isEmpty);
      },
    );

    test(
      'explains who can decide, what edits hide, and who can see notes and links',
      () {
        const split = {
          'guide.md': '''
# Guide
## Writing on a profile
Use `tentura_statement_submit`.
## Your Activity
Use `tentura_statement_reviews`.
## Privacy
Only the person described can approve, in Tentura.
''',
        };
        expect(_guideSection(split, _authoringTools), isEmpty);
        const together = {
          'guide.md': '''
# Guide
## From writing to review
Use `tentura_statement_submit` and `tentura_statement_reviews`.
## Privacy
This text belongs elsewhere in the guide.
''',
        };
        final section = _guideSection(together, _authoringTools);
        expect(section, contains('Use `tentura_statement_submit`'));
        expect(section, isNot(contains('belongs elsewhere')));
        final problems = <String>[];
        for (final locale in _locales) {
          final statements = _guideSection(_guides(locale), _authoringTools);
          if (statements.isEmpty) {
            problems.add('$locale: no statement section documents both tools');
            continue;
          }
          _clauses(
            statements,
            locale == 'en'
                ? {
                    'EN subject decides in Tentura':
                        '(?=[^.!?]*(?:person (?:described|it is about)|the person opens|subject))(?=[^.!?]*(?:themself|themselves|only))(?=[^.!?]*Tentura)[^.!?]+',
                    'EN no assistant approval':
                        '(?:no tool for it|(?:cannot|can.t|must not|no tool to) approv)',
                    'EN no assistant decline':
                        '(?:cannot|can.t|must not|no tool (?:to|for))[^.!?]*(?:declin|reject)',
                    'EN no assistant self-publication':
                        'self-description[^.!?]*(?:only in the app|only in Tentura)|(?:cannot|can.t|must not)[^.!?]*publish[^.!?]*self-description',
                    'EN edit hides until reapproval':
                        '(?:old|previous)[^.!?]*(?:off|leaves|hidden|removed|disappears)[^.!?]*profile[^.!?]*until[^.!?]*approv',
                    'EN return note author only':
                        r'(?:private|return|response)[^.!?]*note[^.!?]*\.(?:\s+Only the user sees it)|(?:return|response)[^.!?]*note[^.!?]*only[^.!?]*author',
                    'EN linked Request readers only':
                        'linked Request[^.!?]*only[^.!?]*(?:read|access|see) it',
                  }
                : {
                    'RU subject decides in Tentura':
                        '(?=[^.!?]*(?:человек|кого))(?=[^.!?]*(?:сам|только))(?=[^.!?]*(?:Tentura|Тентур))[^.!?]+',
                    'RU no assistant approval':
                        '(?:нельзя|не может|нет инструмента)[^.!?]*(?:одобр|для этого)',
                    'RU no assistant decline':
                        '(?:нельзя|не может|нет инструмента)[^.!?]*(?:отклон|отказ)',
                    'RU no assistant self-publication':
                        'описани[а-я]* себя[^.!?]*только[^.!?]*(?:приложени|Тентур)|(?:нельзя|не может)[^.!?]*публиковать[^.!?]*(?:самоописан|описание себя)',
                    'RU edit hides until reapproval':
                        '(?:прежн|стар)[^.!?]*текст[^.!?]*(?:пропад|скры|убир)[^.!?]*профил[^.!?]*пока[^.!?]*одобр',
                    'RU return note author only':
                        r'(?:ответн[а-я]* записк|записку, пришедшую)[^.!?]*(?:только[^.!?]*автор|\.\s*Её видит только он)',
                    'RU linked Request readers only':
                        'связанн[^.!?]*запрос[^.!?]*только[^.!?]*(?:прочитать|доступ)',
                  },
            problems,
          );
        }
        expect(problems, isEmpty);
      },
    );

    test(
      'uses the app’s statement vocabulary in Russian guides and legal translations',
      () {
        final problems = <String>[];
        final russian = _guides('ru');
        for (final entry in {
          'RU guide statements': _guideSection(russian, _authoringTools),
          'RU guide search': _guideSection(russian, _searchTools),
          'RU privacy': _russian(_read(_privacy)),
          'RU addendum': _russian(_read(_terms)),
        }.entries) {
          if (!_re('запис[ьи]').hasMatch(entry.value)) {
            problems.add('${entry.key}: missing запись');
          }
          if (_re('утверждени').hasMatch(entry.value)) {
            problems.add('${entry.key}: obsolete утверждение');
          }
        }
        if (_re('утверждени').hasMatch(russian.values.join('\n'))) {
          problems.add('RU guide still uses утверждение');
        }
        final english = _guides('en');
        for (final (label, tools) in [
          ('authoring guide', _authoringTools),
          ('search guide', _searchTools),
        ]) {
          if (!_re(
            r'\bstatements?\b',
          ).hasMatch(_guideSection(english, tools))) {
            problems.add('EN $label missing statement terminology');
          }
        }
        expect(problems, isEmpty);
      },
    );
  });

  test(
    'retention table distinguishes erasure, review expiry, moderation evidence and backups',
    () {
      final privacy = _read(_privacy);
      final table = _section(privacy, r'^Retention periods$');
      final policy = contract('policy');
      int days(String key) =>
          (policy[key]! as Map<String, dynamic>)['value'] as int;
      final notes = days('returnNoteRetention');
      final copies = days('reportRetention');
      // The exact same cutoffs are exercised against PostgreSQL by d05.
      expect([notes, copies], [90, 90]);
      final problems = <String>[];
      final statements = _row(
        table,
        '(?:people.s |profile )?statements(?: about people)?',
      );
      _clauses(statements, {
        'statement text kept until either account is erased':
            '(?=[^.!?]*(?:until|kept while))(?=[^.!?]*author)(?=[^.!?]*(?:described|subject))(?=[^.!?]*(?:account|eras|delet))[^.!?]+',
      }, problems);
      for (final claim in [
        'Withdrawing a statement deletes it.',
        'An expired review deletes the text.',
        'Removing a statement erases its text.',
        'The text is erased after withdrawal.',
        'The statement is deleted when removed from the profile.',
        'The text is deleted after 30 days.',
        'Statements are not deleted until the review expires.',
      ]) {
        expect(
          _claimsLifecycleErasure('| Statements | $claim |'),
          isTrue,
          reason: claim,
        );
      }
      for (final claim in [
        'Withdrawal hides the statement but does not delete it.',
        'Withdrawing or removing a statement does not erase its text.',
        'An expired review cannot be approved. The text is erased on account erasure.',
        'Withdrawn statements remain stored until either account is erased.',
        'Statements are erased when an account is erased, not when withdrawn.',
      ]) {
        expect(
          _claimsLifecycleErasure('| Statements | $claim |'),
          isFalse,
          reason: claim,
        );
      }
      if (_claimsLifecycleErasure(statements)) {
        problems.add(
          'withdrawal, removal or review expiry is described as erasure',
        );
      }
      _clauses(_row(table, '(?:statement )?(?:return|response) notes'), {
        'return note retention': '\\b$notes\\s+days\\b',
      }, problems);
      _clauses(
        _row(
          table,
          '(?:moderation copies(?: of reported (?:text|content))?|reported (?:statement )?(?:text|content))',
        ),
        {
          'moderation retention': '\\b$copies\\s+days\\b',
          'copies survive source deletion':
              '(?=[^|]*(?:even|also|regardless|surviv|remain))(?=[^|]*source)(?=[^|]*(?:eras|delet|remov))[^|]+',
          'copies survive account erasure':
              '(?=[^|]*(?:even|also|regardless|surviv|remain))(?=[^|]*account)(?=[^|]*(?:eras|delet|remov))[^|]+',
        },
        problems,
      );
      final backup = policy['backupRetention'];
      final backupRow = _row(table, 'Backups');
      final publishedWeeks = _re(
        r'up to (four|\d+) weeks?\b',
      ).firstMatch(backupRow)?[1];
      final weeks = publishedWeeks?.toLowerCase() == 'four'
          ? 4
          : int.tryParse(publishedWeeks ?? '');
      if (weeks != 4) {
        problems.add(
          'privacy policy must state a backup period of up to four weeks',
        );
      }
      if (backup is! Map<String, dynamic> ||
          backup['value'] is! int ||
          backup['unit'] != 'weeks') {
        problems.add('policy.json must record backupRetention in weeks');
      } else if (weeks != backup['value']) {
        problems.add(
          'privacy backup period does not match policy.json: '
          '$weeks vs ${backup['value']} weeks',
        );
      }
      _clauses(privacy, {
        'removed legacy data can remain in backups':
            '(?=[^.!?]*(?:removed|deleted|retired))(?=[^.!?]*help[- ]tag)(?=[^.!?]*backup)(?=[^.!?]*(?:remain|retain|persist))[^.!?]+',
      }, problems);
      expect(problems, isEmpty);
    },
  );

  test(
    'a revised addendum matches the default version and both legal texts await review',
    () {
      final terms = _read(_terms);
      final version = _re(r'\bversion\s*:\s*([\w.-]+)').firstMatch(terms)?[1];
      final digests = _read('scripts/test_render_legal.py');
      final problems = <String>[];
      if (version == null || version == '2026-12-16-r6') {
        problems.add('Addendum needs a new version');
      }
      if (Env(agentTermsVersion: '').agentTermsVersion != version) {
        problems.add('Addendum version and server fallback differ');
      }
      for (final path in [_privacy, _terms]) {
        final name = path.split('/').last;
        final line = digests
            .split('\n')
            .firstWhere((line) => line.contains("'$name':"), orElse: () => '');
        if (_re(
          'owner[- ]approved|legal[- ]approved|signed off',
        ).hasMatch(line)) {
          problems.add('$name digest claims signoff');
        }
        _clauses(line, {
          '$name digest awaits owner and legal review':
              r'#(?=[^\n]*owner)(?=[^\n]*(?:legal|lawyer))(?=[^\n]*review)[^\n]*(?:await|pending|not yet)',
        }, problems);
      }
      for (final path in [
        _privacy,
        _terms,
        _deploy,
        _erasure,
        ..._adrs,
        'docs/README.md',
        'CONTEXT.md',
        'docs/Tentura_current_status_quo.md',
        'docs/beacon-evaluation-principles.md',
        'docs/client-ui-inventory.md',
        _coverage,
        ..._markdown('docs/features'),
        ..._guides('en').keys,
        ..._guides('ru').keys,
      ]) {
        if (_re(
          r'\b(?:owner|legal|lawyer)[ -](?:approved|signed off)|(?:policy|addendum|legal text|disclosure|these changes)[^.!?]{0,50}(?:was|has been|is)\s+(?:approved|signed off|cleared for release)\b|(?:юрист|владелец)[^.!?]{0,25}одобрил[аи]?',
        ).hasMatch(_read(path))) {
          problems.add('$path claims review signoff');
        }
      }
      expect(problems, isEmpty);
    },
  );

  test(
    'operators can distinguish cutover removals, preserved records and post-erasure retention',
    () {
      final deploy = _read(_deploy);
      final migration =
          _sections(_withoutFences(deploy))
              .firstWhereOrNull(
                (s) =>
                    _re(
                      r'\b(?:migration|cutover|release|retirement)\b',
                    ).hasMatch(s.title) &&
                    _re(r'\bstatements\b').hasMatch(s.body),
              )
              ?.body ??
          '';
      final erasure = _read(_erasure);
      final days =
          (contract('policy')['reportRetention']!
              as Map<String, dynamic>)['value'];
      final problems = <String>[];
      final removed = _re(
        r'(?:^|\n)[^\n]*(?:remov|retir|drop)[^\n]*(?:\n[-*][^\n]*)*',
      ).allMatches(migration).map((m) => m[0]!).join(' ');
      final kept = _re(
        r'(?:^|\n)[^\n]*(?:kept|preserv|retain|unchanged|stay|keep)[^\n]*(?:\n[-*][^\n]*)*',
      ).allMatches(migration).map((m) => m[0]!).join(' ');
      for (final category in [
        'private capability labels',
        'help[- ]tag evidence',
        'projections',
        'routing[- ]mutes',
        'capability forward reasons',
        'need(?:s| slugs| and help)',
        'help[- ]type slugs',
      ]) {
        if (!_re(category).hasMatch(removed)) {
          problems.add('cutover removed: $category');
        }
      }
      for (final category in [
        'accounts',
        'trust',
        'personal tags',
        'notes',
        'Requests',
        'Posts',
        'offers',
        'evaluations',
        'discussions',
      ]) {
        if (!_re('\\b$category\\b').hasMatch(kept)) {
          problems.add('cutover kept: $category');
        }
      }
      _clauses(migration, {
        'old labels are not converted':
            '(?:no|never)[^.!?]*labels?[^.!?]*(?:becom|convert|migrat|turn)[^.!?]*statements|labels?[^.!?]*(?:not|never)[^.!?]*(?:convert|migrat|becom)[^.!?]*statements',
        'everyone starts empty':
            r'(?:everyone|all accounts|new and existing)[^.!?]*(?:start|begin)[^.!?]*(?:without|no |zero )[\w ]*statements',
        'pre-release backup is restricted':
            '(?=[^.!?]*(?:pre-release|before (?:the )?(?:cutover|release|migration)))(?=[^.!?]*backup)(?=[^.!?]*(?:restrict|limited access))[^.!?]+',
        'backup expires per policy':
            r'(?=[^.!?]*backup)(?=[^.!?]*(?:expir|retention))(?=[^.!?]*(?:privacy policy|legal/privacy\.md|four weeks|4 weeks))[^.!?]+',
      }, problems);
      _clauses(erasure, {
        'erases authored statements':
            '(?=[^.!?]*(?:eras|delet|remov))(?=[^.!?]*statements)(?=[^.!?]*(?:written by|authored by))[^.!?]+',
        'erases subject statements':
            '(?=[^.!?]*(?:eras|delet|remov))(?=[^.!?]*statements)(?=[^.!?]*(?:about the|as (?:the )?subject|by or about))[^.!?]+',
        'erases their notes':
            '(?=[^.!?]*(?:eras|delet|remov))(?=[^.!?]*(?:return|response) notes)[^.!?]+',
        'moderation copies stay':
            '(?=[^.!?]*moderation cop)(?=[^.!?]*(?:stay|remain|retain|survive|kept))(?=[^.!?]*\\b$days\\s+days)[^.!?]+',
      }, problems);
      if (_re(
        r'(?:statement[^.!?]*migration|cutover|rehearsal)\s+(?:has (?:already )?run|was (?:run|completed|applied)|(?:has|had) been (?:run|completed|applied))',
      ).hasMatch('$deploy\n$erasure')) {
        problems.add(
          'operator guidance claims the migration or rehearsal already ran',
        );
      }
      expect(problems, isEmpty);
    },
  );

  test(
    'guidance links resolve to files and headings and failures name source and target',
    () {
      final directory = Directory.systemTemp.createTempSync('guidance-links-');
      addTearDown(() => directory.deleteSync(recursive: true));
      File(
        '${directory.path}/target.md',
      ).writeAsStringSync('# Existing heading\n');
      final source = File('${directory.path}/source.md')
        ..writeAsStringSync('''
# Local heading
[valid anchor](#local-heading)
[valid file + heading](target.md#existing-heading)
[valid reference][target]
[target]: target.md#existing-heading
[missing file](missing.md)
[missing heading](target.md#missing-heading)
''');
      expect(_brokenLinks(source), [
        '${source.path}: missing.md',
        '${source.path}: target.md#missing-heading',
      ]);
      final paths = {
        ..._adrs,
        'docs/README.md',
        'CONTEXT.md',
        'docs/Tentura_current_status_quo.md',
        'docs/beacon-evaluation-principles.md',
        'docs/client-ui-inventory.md',
        ..._markdown('docs/features'),
        _privacy,
        _terms,
        _deploy,
        _erasure,
        _coverage,
        for (final locale in _locales) ..._guides(locale).keys,
      };
      final issues = [
        for (final path in paths) ..._brokenLinks(artifact(path)),
      ];
      // Include the new link itself even if all the older links are healthy.
      for (final path in _adrs) {
        if (!_link
            .allMatches(_section(_read(path), r'^Status$'))
            .any(
              (m) =>
                  _localLink(
                    artifact(path),
                    _destination(m),
                  )?.removeFragment() ==
                  artifact(_replacement).uri,
            )) {
          issues.add('$path: missing replacement link to $_replacement');
        }
      }
      expect(issues, isEmpty);
    },
  );
}
