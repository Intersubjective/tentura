@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart' show InventoryJson, inventoryRows, names;
import 'mcp_phantom_lifecycle_tools.dart';

const _guidePath = 'packages/server/assets/agent_guide';
const _scriptPath = 'scripts/check-user-facing-terminology.sh';

void main() {
  fieldAndTagsGuideTests();
  personalKnowledgeGuideTests();
  invitationLifecycleGuideTests();
  final repoRoot = Directory.current.parent.parent;
  final languages = ['en', 'ru'];

  group('Request recipient selection', () {
    for (final lang in languages) {
      test(
        '$lang explains reach, restrictions and sharing only with approved recipients',
        () {
          final page = File(
            'assets/agent_guide/$lang/requests.md',
          ).readAsStringSync();
          expect(page, contains('tentura_request_forward_candidates'));
          for (final code in [
            'direct',
            'via_connection',
            'shared_request',
            'wider',
            'already_shared',
            'dismissed',
          ]) {
            expect(
              page,
              matches(RegExp('\\b$code\\b')),
              reason: '$lang: explain $code',
            );
          }
          final paragraphs = page.toLowerCase().split(RegExp(r'\n\s*\n'));
          expect(
            paragraphs,
            anyElement(
              lang == 'en'
                  ? allOf(
                      matches(RegExp(r'\b(only|exact|exactly)\b')),
                      matches(RegExp('approv|confirm|authoriz')),
                      matches(RegExp('recipient|people|person|user id')),
                      matches(RegExp('shar|forward|send')),
                    )
                  : allOf(
                      matches(RegExp('только|ровно|исключительно')),
                      matches(
                        RegExp('одобр|подтвер|подтверж|согласова|разреш'),
                      ),
                      matches(
                        RegExp('получател|адресат|люд|человек|тем, кого'),
                      ),
                      matches(
                        RegExp(
                          'перешл|пересыл|пересл|отправ|делит|поделит|tentura_request_share',
                        ),
                      ),
                    ),
            ),
            reason: '$lang: limit sharing to the recipients the user approved',
          );
        },
      );
    }
  });

  for (final lang in languages) {
    test('Request state guidance in $lang names the tool and its sections', () {
      final pages = Directory('assets/agent_guide/$lang')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.md'))
          .map((file) => file.readAsStringSync())
          .where((page) => page.contains('tentura_request_state'));
      expect(pages, isNotEmpty, reason: 'No $lang page documents the tool');
      // The page documenting the read names the selectable sections.
      expect(
        pages,
        contains(
          anyOf([
            for (final section in [
              'requirements',
              'media',
              'timing',
              'obligations',
              'permissions',
              'links',
            ])
              contains('`$section`'),
          ]),
        ),
      );
    });
  }

  for (final lang in languages) {
    test(
      'Request guidance in $lang searches existing work before drafting',
      () {
        final page = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync();
        expect(page, contains('tentura_request_search'));
        // The paragraph naming the search tells the assistant to use it first.
        final paragraphs = page
            .split(RegExp(r'\n\s*\n'))
            .where((text) => text.contains('tentura_request_search'))
            .map((text) => text.toLowerCase());
        expect(
          paragraphs,
          anyElement(
            lang == 'en'
                ? allOf(contains('before'), contains('draft'))
                : allOf(
                    anyOf(
                      contains('прежде'),
                      contains('перед'),
                      contains('до '),
                    ),
                    contains('черновик'),
                  ),
          ),
          reason: 'Tell the assistant to search before drafting in $lang',
        );
      },
    );
  }

  group('Reachability and batch people guidance', () {
    for (final lang in languages) {
      test(
        '$lang documents reachability explanations and batch people context',
        () {
          final pages = Directory('assets/agent_guide/$lang')
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.md'))
              .map((file) => file.readAsStringSync())
              .toList();
          for (final tool in [
            'tentura_person_explain_reachability',
            'tentura_people_context',
          ]) {
            final paragraphs = [
              for (final page in pages)
                ...page
                    .split(RegExp(r'\n\s*\n'))
                    .where((text) => text.contains(tool)),
            ];
            expect(
              paragraphs,
              isNotEmpty,
              reason: 'No $lang guide paragraph documents $tool',
            );
            if (lang == 'ru') {
              // The Russian guide explains the tool in Russian, not only by
              // its English identifier (code examples may stay in English).
              expect(
                paragraphs,
                contains(matches(RegExp('[а-яА-ЯёЁ]{4,}'))),
                reason: 'RU text for $tool must be in Russian',
              );
            } else {
              // The English guide describes what the tool returns, not only
              // its name.
              final behaviour = tool == 'tentura_people_context'
                  ? RegExp(r'\bstatus\b')
                  : RegExp(r'\b(reachable|unavailable)\b');
              expect(
                paragraphs,
                contains(matches(behaviour)),
                reason: 'EN guide must describe what $tool returns',
              );
            }
          }
        },
      );
    }
  });

  group('Selected circle guidance', () {
    for (final lang in languages) {
      test(
        '$lang explains keyed checks, previews and how to handle conflicts and limits',
        () {
          final pages = Directory('assets/agent_guide/$lang')
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.md'))
              .map((file) => file.readAsStringSync())
              .toList();
          // Look for instructions in the paragraphs that mention each field.
          // Tool names, JSON keys and a bare list of outcomes aren't prose.
          void explain(String tool, String field, String en, String ru) {
            final paragraphs = pages
                .where((page) => page.contains(tool))
                .expand((page) => page.split(RegExp(r'\n\s*\n')))
                .where((text) => RegExp('\\b$field\\b').hasMatch(text))
                .map(
                  (text) => text
                      .toLowerCase()
                      .replaceAll(RegExp(r'\b[a-z]+(?:_[a-z]+)+\b|[`*]'), '')
                      .replaceAll(RegExp(r'\s+'), ' '),
                );
            expect(
              paragraphs,
              contains(matches(lang == 'en' ? en : ru)),
              reason: 'Explain $field for $tool in $lang',
            );
          }

          const check = 'tentura_contacts_check';
          const add = 'tentura_people_add';
          explain(
            check,
            'contacts',
            r'\b(send|pass|supply|provide|use|check|select)\b',
            'отправ|переда|укаж|использ|провер|выбра',
          );
          explain(
            check,
            'client_key',
            'echo|return|match|pair|map|correlate|associate|same key',
            'верн|возвращ|сопостав|связ|соотнес|соответств|тот же ключ',
          );
          explain(
            check,
            'unknown',
            'quota|budget|limit|retry|later|unanswered|inconclusive|no answer|no evidence|does not mean|no proof',
            'квот|лимит|позже|повтор|нет ответа|ответа нет|неизвест|не означает|не доказыва',
          );
          explain(
            check,
            'not_found',
            "opted out|opt.out|privacy|hidden|no (visible |discoverable )?match|(not |never |no |cannot |n't ).{0,55}(absen|account|exist|proof|evidence|registered|conclude|infer|assume|mean)",
            'скры|отключ|приватн|совпадени|не .{0,55}(отсутств|аккаунт|учётн|учетн|доказ|означа|говорит|счита|делайте вывод)|нельзя .{0,45}(судить|счита|утверж|вывод)',
          );
          explain(
            add,
            'client_key',
            'stable|reuse|same (key|person)|keep|consistent',
            'стабильн|постоянн|повтор|сохран|тот же|один и тот же',
          );
          explain(
            add,
            'dry_run',
            "(without|no |not |n't |nothing ).{0,35}(writ|creat|sav|chang|add|stored|written|persist)",
            'без .{0,30}(запис|создан|сохран|измен|добав)|не .{0,20}(запис|созда|сохран|измен|меня|добав)',
          );
          for (final conflict in ['changed_email', 'shared_address']) {
            explain(
              add,
              conflict,
              "skip|review|verify|ask|clarify|resolve|check with|(not |never |n't ).{0,20}(merge|overwrite|replace)",
              'пропуст|пропуск|проверь|спрос|уточн|разбер|не .{0,20}(объедин|слива|перезапис|замен)',
            );
          }
          explain(
            add,
            'cap_reached',
            'stop|pause|defer|wait|later|retry|free|reduce|smaller|skip|refus|not added',
            'останов|отлож|подожд|позже|повтор|освобод|уменьш|сократ|пропуст|отказ|не добав',
          );
          explain(
            add,
            'limits',
            'remain|left|available|slots|room for',
            'оста[вл]|оста[её]|доступн|свободн|мест',
          );
          explain(
            add,
            'active_phantom_cap',
            'active|maximum|limit|how many|capacity|private people',
            'активн|максим|лимит|сколько|личн|частн',
          );
          explain(
            add,
            'contact_check_daily',
            'daily|per day|each day|a day|today',
            'день|сутки|суточн|ежеднев|дневн|сегодня',
          );
        },
      );
    }
  });

  group('Reading person tag evidence', () {
    const tool = 'tentura_person_tag_evidence';
    for (final lang in languages) {
      test('$lang explains who, when, Request access and both fallbacks', () {
        final guide = File(
          'assets/agent_guide/$lang/trust-and-visibility.md',
        ).readAsStringSync();
        expect(guide, contains(tool));
        final prose = guide
            .split(RegExp('^#{1,6} ', multiLine: true))
            .where((section) => section.contains(tool))
            .join(' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .toLowerCase();
        if (lang == 'en') {
          expect(prose, matches(r'\bwho\b'));
          expect(prose, matches(r'\bwhen\b'));
          expect(prose, matches('(which|what|on (the|a)|related) request'));
          expect(
            prose,
            matches('access|visibility|can (see|view|read)|visible to'),
          );
          expect(prose, contains('someone in your network'));
          expect(prose, contains('a request you cannot see'));
        } else {
          expect(prose, matches('(^|[^а-яё])кто(?![-а-яё])'));
          expect(prose, contains('когда'));
          expect(prose, matches('(како[а-яё]*|по|для|с) запрос[а-яё]*'));
          expect(prose, matches('доступ|видим|видите|можете (видеть|читать)'));
          expect(prose, matches('кто[-‑]то из (вашей|своей) сети'));
          expect(
            prose,
            matches(
              'запрос[^.]{0,50}(не видите|не можете (увидеть|видеть|прочитать)|нет доступа|недоступен|не виден)|недоступный (вам )?запрос',
            ),
          );
        }
      });
    }

    test('the tool matrix lists one read with person, tag and cursor', () {
      final plan = File(
        '${repoRoot.path}/docs/plans/superconnector-agent-mcp-plan.md',
      );
      final rows = plan.readAsLinesSync().where(
        (line) => line.startsWith('| `$tool` |'),
      );
      expect(rows, hasLength(1));
      expect(rows.single, startsWith('| `$tool` | read |'));
      expect(rows.single, contains('person_id'));
      expect(rows.single, matches(r'\btag\b'));
      expect(rows.single, contains('cursor'));
    });
  });

  group('Person dossier help_tags documentation', () {
    for (final lang in languages) {
      test(
        '$lang explains each tier as a personal view, not a public rating',
        () {
          final text = File(
            'assets/agent_guide/$lang/trust-and-visibility.md',
          ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
          expect(text, contains('help_tags'));
          final english = lang == 'en';
          final prose = text.toLowerCase();
          if (english) {
            expect(
              prose,
              matches(r'personal (view|perspective)|your own view'),
            );
            expect(prose, contains('not a public rating'));
          } else {
            expect(
              prose,
              matches(
                r'(личн|персональн|ваш)\S* (взгляд|видение|представление|картина|оценка)',
              ),
            );
            expect(
              prose,
              matches('не (публичный|общий|общедоступный) рейтинг'),
            );
          }

          // Look for prose, not just the enum and machine-readable keys.
          final outcome = english
              ? 'experience|result|outcome|help|confirm'
              : 'опыт|результат|итог|помо|подтвер';
          final meanings = {
            'ownOutcome': outcome,
            'networkOutcome': outcome,
            'ownRouting': english
                ? 'forward|sent|routed'
                : 'пересыл|пересла|направ|отправ',
            'networkSeed': english
                ? 'pick|chose|select|forward|recommend'
                : 'выб|пересыл|пересла|рекоменд',
          };
          final tiers = RegExp(meanings.keys.join('|'));
          final withoutKeys = text.replaceAll(RegExp(r'\b[a-z]+_[a-z]+\b'), '');
          for (final entry in meanings.entries) {
            expect(text, contains(entry.key));
            final descriptions = withoutKeys
                .split(entry.key)
                .skip(1)
                .map(
                  (part) => part.split(tiers).first.toLowerCase(),
                );
            expect(
              descriptions,
              contains(matches(entry.value)),
              reason: 'Explain ${entry.key} in $lang',
            );
          }
        },
      );
    }

    test('the tool matrix lists help_tags for tentura_person_get', () {
      final plan = File(
        '${repoRoot.path}/docs/plans/superconnector-agent-mcp-plan.md',
      );
      final rows = plan.readAsLinesSync().where(
        (line) => line.startsWith('| `tentura_person_get` |'),
      );
      expect(rows, [contains('help_tags')]);
    });
  });

  group('Field pin tool documentation', () {
    for (final tool in ['tentura_field_pin', 'tentura_field_unpin']) {
      for (final lang in languages) {
        test('$lang tags-and-field guide names $tool', () {
          final topic = File('assets/agent_guide/$lang/tags-and-field.md');
          expect(topic.readAsStringSync(), contains(tool));
        });
      }

      test('the tool matrix lists $tool with field.write', () {
        final plan = File(
          '${repoRoot.path}/docs/plans/superconnector-agent-mcp-plan.md',
        );
        final row = RegExp('^\\| `$tool` \\| field\\.write \\|');
        expect(plan.readAsLinesSync().where(row.hasMatch), hasLength(1));
      });
    }
  });

  test(
    'the terminology checker accepts the shipped English and Russian guides',
    () async {
      final result = await _checkTerminology(repoRoot);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      for (final lang in languages) {
        expect(
          _guideFiles(lang),
          isNotEmpty,
          reason: 'Ship the $lang Markdown guide',
        );
      }
    },
  );

  test(
    'the terminology checker reads each shipped guide in both languages',
    () async {
      final checkout = await Directory.systemTemp.createTemp(
        'guide-terminology-',
      );
      addTearDown(() => checkout.delete(recursive: true));
      for (final path in [
        _scriptPath,
        'AGENTS.md',
        'CONTEXT.md',
        'packages/client/l10n/app_en.arb',
        'packages/client/l10n/app_ru.arb',
      ]) {
        final target = File('${checkout.path}/$path');
        await target.parent.create(recursive: true);
        await File('${repoRoot.path}/$path').copy(target.path);
      }

      final guides = <({String path, File copy, String bannedTerm})>[];
      for (final lang in languages) {
        final shipped = _guideFiles(lang).toList();
        final paths = shipped.isEmpty
            // Exercise the language directory even before its assets ship.
            ? ['$_guidePath/$lang/overview.md']
            : shipped.map((file) => 'packages/server/${file.path}');
        for (final path in paths) {
          final copy = File('${checkout.path}/$path');
          await copy.parent.create(recursive: true);
          if (shipped.isEmpty) {
            await copy.writeAsString('# Tentura\n');
          } else {
            await File('${repoRoot.path}/$path').copy(copy.path);
          }
          guides.add((
            path: path,
            copy: copy,
            bannedTerm: lang == 'en' ? 'Beacon' : 'маяк',
          ));
        }
      }

      final clean = await _checkTerminology(checkout);
      expect(clean.exitCode, 0, reason: '${clean.stdout}\n${clean.stderr}');

      for (final guide in guides) {
        final original = await guide.copy.readAsBytes();
        await guide.copy.writeAsString(
          '\n${guide.bannedTerm}\n',
          mode: FileMode.append,
        );
        final rejected = await _checkTerminology(checkout);
        final output = '${rejected.stdout}\n${rejected.stderr}';
        expect(rejected.exitCode, 1, reason: '${guide.path}\n$output');
        expect(output, contains(guide.path));
        await guide.copy.writeAsBytes(original);
      }
    },
  );

  for (final lang in languages) {
    test(
      '$lang guide Markdown uses public vocabulary without fixed hop counts',
      () {
        final guides = _guideFiles(lang);
        expect(guides, isNotEmpty, reason: 'Ship the $lang Markdown guide');
        for (final guide in guides) {
          final text = guide.readAsStringSync();
          expect(
            text,
            isNot(
              matches(
                RegExp(
                  'MeritRank|beacon',
                  caseSensitive: false,
                ),
              ),
            ),
            reason: guide.path,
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
            reason: guide.path,
          );
        }
      },
    );

    test(
      '$lang playbook names each familiarity level and the scheduled check-in prompt',
      () {
        final file = File(
          'assets/agent_guide/$lang/superconnector-playbook.md',
        );
        expect(
          file.existsSync(),
          isTrue,
          reason: 'Missing shipped playbook ${file.path}',
        );
        expect(
          file.readAsStringSync(),
          allOf(
            matches(r'\bknown\b'),
            matches(r'\blikely_known\b'),
            matches(r'\bunknown\b'),
            matches(r'\btentura_check_in\b'),
          ),
        );
      },
    );
  }
}

Iterable<File> _guideFiles(String lang) {
  final directory = Directory('assets/agent_guide/$lang');
  return directory.existsSync()
      ? directory.listSync().whereType<File>().where(
          (file) => file.path.endsWith('.md'),
        )
      : const [];
}

Future<ProcessResult> _checkTerminology(Directory root) => Process.run(
  'bash',
  [_scriptPath],
  workingDirectory: root.path,
  environment: {'TERMINOLOGY_STRICT': '1'},
);

void personalKnowledgeGuideTests() {
  final repoRoot = Directory(_guidePath).existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  for (final lang in ['en', 'ru']) {
    test(
      '$lang agent guide names every personal knowledge tool in the inventory',
      () {
        final manifest =
            jsonDecode(
                  File(
                    '${repoRoot.path}/docs/plans/mcp-coverage.json',
                  ).readAsStringSync(),
                )
                as InventoryJson;
        final tools = {
          'tentura_person_update',
          for (final row in inventoryRows(manifest))
            if (row['owner'] == 'N01' && row['status'] != 'excluded')
              ...names(row, 'tools'),
        };
        final guide = Directory('${repoRoot.path}/$_guidePath/$lang')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.md'))
            .map((file) => file.readAsStringSync())
            .join('\n');
        final documented = RegExp(
          r'\btentura_\w+\b',
        ).allMatches(guide).map((m) => m[0]!).toSet();
        expect(
          tools.difference(documented),
          isEmpty,
          reason: 'Missing names in the $lang guide',
        );
      },
    );
  }
}

void invitationLifecycleGuideTests() {
  final root = Directory(_guidePath).existsSync()
      ? Directory.current
      : Directory.current.parent.parent;
  group('Invitation and placeholder lifecycle documentation', () {
    for (final lang in ['en', 'ru']) {
      test('$lang documents lifecycle tools and actionable refusal codes', () {
        final manifest =
            jsonDecode(
                  File(
                    '${root.path}/docs/plans/mcp-coverage.json',
                  ).readAsStringSync(),
                )
                as InventoryJson;
        final requiredNames = {
          ...lifecycleReads,
          ...lifecycleWrites,
          for (final row in inventoryRows(manifest))
            if (row['owner'] == 'N02' && row['status'] != 'excluded')
              ...names(row, 'tools'),
          'phantom_unavailable',
          'phantom_joining',
          'tie_unavailable',
          'conflict',
          'confirmation_required',
        };
        final lines = Directory('${root.path}/$_guidePath/$lang')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .expand((f) => f.readAsLinesSync())
            .map((line) => line.trim())
            .toList();
        // Accept a dedicated heading, table entry, or glossary definition.
        // A mention in a paragraph or a list of unrelated identifiers is
        // not an explanation of how to use a tool or handle a refusal.
        final documented = <String>{};
        for (final line in lines) {
          final heading = RegExp(r'^#{1,6}\s+').hasMatch(line);
          final table = line.contains('|');
          final definition = line
              .replaceFirst(RegExp(r'^[-*+]\s+'), '')
              .replaceAll(RegExp('[`*]'), '');
          for (final name in requiredNames) {
            final token = RegExp('\\b${RegExp.escape(name)}\\b');
            if (!token.hasMatch(definition)) continue;
            if (heading ||
                (table &&
                    definition.split('|').any((cell) => cell.trim() == name)) ||
                RegExp(
                  '^${RegExp.escape(name)}\\s*[:—–-]',
                ).hasMatch(definition)) {
              final explanation = definition.replaceAll(token, '');
              if (heading ||
                  RegExp('[A-Za-zА-Яа-яЁё]{3,}').hasMatch(explanation)) {
                documented.add(name);
              }
            }
          }
        }
        expect(
          requiredNames.difference(documented),
          isEmpty,
          reason: 'Missing from the $lang guide',
        );
      });
    }
  });
}

void fieldAndTagsGuideTests() {
  for (final language in ['en', 'ru']) {
    test('$language tags and Field guide names every supported action', () {
      final page = File(
        'assets/agent_guide/$language/tags-and-field.md',
      ).readAsStringSync();
      final inventory =
          jsonDecode(
                File('../../docs/plans/mcp-coverage.json').readAsStringSync(),
              )
              as InventoryJson;
      final rows = inventoryRows(
        inventory,
      ).where((row) => row['owner'] == 'N03' && row['status'] != 'excluded');
      final expected = <String>{for (final row in rows) ...names(row, 'tools')};
      expect(expected, isNotEmpty);
      final documented = RegExp(
        r'\btentura_[a-z0-9_]+\b',
      ).allMatches(page).map((match) => match[0]!).toSet();
      expect(
        expected.difference(documented),
        isEmpty,
        reason: 'Missing from the $language tags and Field guide',
      );
      for (final row in rows) {
        expect(names(row, 'tools'), isNotEmpty, reason: '${row['id']}');
      }
    });
  }
}
