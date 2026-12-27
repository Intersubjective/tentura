@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:tentura_server/api/controllers/mcp/mcp_agent_guide.dart';
import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart' show InventoryJson, inventoryRows, names;
import 'mcp_network_tools.dart' show networkReads;
import 'mcp_parity_fixture.dart' show legacySchemaSnapshot;
import 'mcp_phantom_lifecycle_tools.dart';

const _guidePath = 'packages/server/assets/agent_guide';
const _scriptPath = 'scripts/check-user-facing-terminology.sh';

void main() {
  completeSurfaceGuideTests();
  networkGuideTests();
  fieldAndTagsGuideTests();
  personalKnowledgeGuideTests();
  invitationLifecycleGuideTests();
  statementGuideTests();
  statementSearchGuideTests();
  statementDigestSettingGuideTests();
  final repoRoot = Directory.current.parent.parent;
  final languages = ['en', 'ru'];

  group('Guide text for quieting forwards automatically', () {
    for (final (
          lang,
          says,
          never,
          summarySays,
          summaryNever,
        )
        in [
          (
            'en',
            [
              'automatic',
              'quiet',
              'forward',
              'unanswered|without (an )?answer|without (a )?respon|ignor',
              'off (until|by default|unless)|by default.{0,20}off|until .{0,30}(turns?|switch(es)?) (it|this) on',
              '(nobody|no one) (is|gets|will be) (notified|told)|without notifying|notifies (nobody|no one)',
            ],
            [r'\blower', 'unable to forward', r'(cannot|can\W?t) forward'],
            ['quiet'],
            ['noisy wall'],
          ),
          (
            'ru',
            [
              'автоматическ',
              'тих|приглуш',
              'пересыл',
              'без ответа|не отвеча',
              'выключен|отключен|пока .{0,40}не включ|не включит',
              'уведомлени.{0,30}не |никто не (получ|узна)|никого не уведомл|никому не сообщ|не уведомля',
            ],
            ['понижа', 'понизи', 'потерять возможность'],
            ['автоматическ', 'тих|приглуш'],
            ['заглушение навязчивых'],
          ),
        ]) {
      test('$lang says what switching it on does, and that it starts off', () {
        final blocks = _guideBlocks(
          File(
            'assets/agent_guide/$lang/trust-and-visibility.md',
          ).readAsStringSync(),
        ).map((block) => block.toLowerCase().replaceAll('ё', 'е')).toList();
        final bullet = blocks.singleWhere(
          (block) => block.startsWith('- `tentura_noisy_wall_set`'),
        );
        for (final pattern in says) {
          expect(bullet, matches(RegExp(pattern)), reason: bullet);
        }
        for (final pattern in never) {
          expect(bullet, isNot(matches(RegExp(pattern))), reason: bullet);
        }
        final summary = blocks.singleWhere(
          (block) =>
              block.contains('`tentura_personal_settings` (`tentura.read`)'),
        );
        for (final pattern in summarySays) {
          expect(summary, matches(RegExp(pattern)), reason: summary);
        }
        for (final pattern in summaryNever) {
          expect(summary, isNot(matches(RegExp(pattern))), reason: summary);
        }
      });
    }
  });

  group('Community onboarding', () {
    for (final lang in languages) {
      test(
        '$lang playbook teaches all five phases without promising external enforcement',
        () async {
          final files = _guideFiles(lang);
          expect(files, isNotEmpty);
          final forbidden = _externalEnforcement(lang);
          final (claims, disclaimers) = lang == 'en'
              ? (
                  [
                    'Tentura guarantees delivery in external products.',
                    'Tentura blocks external sends.',
                    'Tentura ensures messages are not sent.',
                    'External invitations are blocked by Tentura.',
                    'In other apps, Tentura prevents sending invitations.',
                  ],
                  [
                    'Tentura does not send via external products.',
                    'Tentura cannot block external sends.',
                    'Only the assistant sends the invitations, outside Tentura.',
                  ],
                )
              : (
                  [
                    'Тентура гарантирует доставку во внешних сервисах.',
                    'Тентура блокирует отправку во внешних сервисах.',
                    'Тентура следит за тем, чтобы сообщения не отправлялись.',
                    'Во внешних сервисах Тентура предотвращает отправку приглашений.',
                  ],
                  [
                    'Тентура не отправляет сообщения через внешние сервисы.',
                    'Тентура не может блокировать отправку во внешних сервисах.',
                    'Приглашения отправляет помощник через коннектор вне Тентуры.',
                  ],
                );
          for (final claim in claims) {
            expect(claim, matches(forbidden), reason: claim);
          }
          for (final disclaimer in disclaimers) {
            expect(disclaimer, isNot(matches(forbidden)), reason: disclaimer);
          }
          if (lang == 'ru') {
            expect(
              'Перед отправкой приглашений спросите пользователя.',
              matches(_russianAskBeforeSending),
            );
            expect(
              'Спросите пользователя, прежде чем отправлять приглашения.',
              matches(_russianAskBeforeSending),
            );
            expect(
              'Согласуйте массовую рассылку приглашений.',
              isNot(matches(_russianAskBeforeSending)),
            );
          }
          for (final page in files) {
            expect(
              _plainGuideProse(page.readAsStringSync()),
              isNot(matches(forbidden)),
              reason: page.path,
            );
          }
          if (lang == 'en') {
            expect(
              _plainGuideProse(loadMcpAgentGuide().instructions!),
              isNot(matches(forbidden)),
              reason: 'initialize instructions',
            );
            final result = await _checkTerminology(repoRoot);
            expect(
              result.exitCode,
              0,
              reason: '${result.stdout}\n${result.stderr}',
            );
          }
          _expectOnboardingPlaybook(lang);
        },
      );
    }
  });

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

// Each row checks for the relationship in one paragraph, not a bag of words
// from different phases. Stems allow inflection and alternate phrasing.
const _playbookPoints = r'''
A • rights before any work • rights|permissions ~ first|before • прав|разрешен ~ сначала|перв|прежде
A • only selected sources via the assistant connectors • only ~ user.{0,45}(select|choose)|select.{0,45}user ~ sources? ~ connector • только ~ пользовател ~ выбр|выбер ~ источник ~ коннектор|подключени
A • discount irrelevant contact categories • discount|exclude|ignore|filter|deprioriti ~ automat ~ stale|old|outdated ~ incidental|one.off ~ cold • исключ|игнор|отсе|не учитыв|не считай|пониж ~ автомат ~ устар|давн ~ случайн|разов ~ холодн
A • tentative inferences • inferen|assumpt|hypothes ~ tentative|provisional|unconfirmed|not (a )?fact • вывод|предполож|гипотез ~ предварител|неуверен|не факт|неподтвержд
A • only material questions • ask ~ only ~ material|essential|necessary|affect|chang ~ question|clarif • спраш|уточн|задава ~ только ~ существен|важн|повли|измен
B • search existing work before drafting • tentura_(request_)?search ~ existing|already ~ before|first • tentura_(request_)?search ~ существу|уже ~ прежде|сначала|перед
B • preview one activity and its people for approval with exceptions • preview|show|propose ~ one|single ~ activity|work|task ~ people|participants|group ~ approv|confirm ~ exception|exclud|opt.out|leave out • покаж|предлож|предпросмотр ~ одн ~ дело|дела|занятие|задач|работ ~ люд|участник|групп ~ одобр|утвер|подтвер|соглас ~ исключ|убрат|не включ
B • offer an addressed Post or a Request • addressed|recipient|addressee ~ \bpost\b ~ \b(or|alternatively)\b ~ \brequest\b • адрес|получател ~ пост ~ или|либо ~ запрос
B • no automatic publishing, forwarding, admission or commitments • no |not |never |without ~ automat|on (its|your) own|without approval ~ publish ~ forward|shar ~ admi ~ commit • не |нельзя|без ~ автомат|самостоятель|без согласия ~ публик|опубли ~ перес|подели ~ допуск|допуска|приним|приём ~ обязател|обещан
B • an invitation is not evidence of trust • invitat ~ not evidence|not proof|does not (imply|prove|establish)|never (evidence|proof|infer) ~ trust • приглаш ~ не (доказ|признак|подтверж|означа|устанавлива)|не да[её]т основан ~ довер
C • resolve only the selected people • only ~ resolv|lookup|look up|discover|check ~ select|cho[so]|approv|confirm ~ people|person|contacts • только ~ провер|поиск|ищ|определ ~ выбр|одобр|подтвержд ~ люд|человек|контакт
C • unknown or absent lookup is not proof of identity or absence • unknown|inconclusive ~ absent|no (result|match|hit)|not_found ~ not (prove|mean|establish|confirm)|cannot (prove|establish)|no (proof|evidence) ~ identity|identit|same person ~ absence|absent|exist|not (on|registered) • неизвест|неопредел ~ нет (результат|совпаден)|не найден|not_found|пуст ~ не (доказыва|означа|подтверж)|нельзя (установить|счита|заключ) ~ личност|тот же человек|один и тот же|тождеств ~ отсутств|не зарегистр|нет аккаунт
C • keep the private record to the minimum needed for a personal link • minimum|minimal|only what|just enough ~ private ~ record|entry|person ~ personal link • миним|только необходим ~ личн|частн ~ запис|человек ~ персональн|личн ~ ссылк
C • distinguish the existing account state • existing (tentura )?(account|user)|already (has|on) • существующ.{0,25}(аккаунт|уч[её]тн)|уже (есть|в Tentura|в Тентур)
C • distinguish the private person state • private (person|record|entry) • (личн|частн|приватн).{0,30}(запис|человек)
C • distinguish the linked account state • linked account|account linked • связан.{0,25}(аккаунт|уч[её]тн)|(аккаунт|запис).{0,30}связа
C • distinguish the pending delivery state • pending delivery|awaiting (sending|delivery)|delivery pending|not yet sent • ожида.{0,25}(достав|отправ)|ещ[её] не отправ
C • never silently replace a personal invitation with a Request share • silent|without (ask|tell|approval|mention) ~ not |never |do not ~ invit ~ request ~ shar|forward ~ replac|substitut|instead • молча|без (соглас|предупреж|вопрос|уведом) ~ не |нельзя ~ приглаш ~ запрос ~ перес|подел|отправ ~ замен|вместо|подмен
C • explain the effect of redeeming the personal link • redeem|accepts the (personal )?(link|invitation)|opens the (personal )?link ~ account|join|link|merg ~ person|entry|invitee • погаш|приня.{0,30}приглаш|примет приглаш|переход.{0,30}ссылк ~ свяж|связыва|аккаунт|уч[её]тн|объедин ~ человек|запис|приглаш
D • pair each personal link with recipient, reason and channel • each|per recipient ~ personal link ~ recipient|person|addressee ~ reason|why ~ channel ~ existing|previous|prior ~ interaction|conversation|correspondence • кажд|для каждого ~ личн.{0,20}ссылк|персональн.{0,20}ссылк ~ адресат|получател|человек ~ причин|зачем|повод ~ канал ~ существу|прежн|предыдущ|уже ~ общени|переписк|взаимодейств
D • prepare real connector drafts or grouped ready-to-send texts • connector ~ support|capab|can create ~ draft ~ group|batch ~ ready.to.send|ready to copy|texts? (to|for) send • коннектор|подключени ~ поддерж|умеет|может ~ черновик ~ групп|сгрупп ~ готов.{0,40}(текст|отправ|копиров)
D • ask before sending even in bulk • ask|approv|confirm ~ before|prior ~ send ~ bulk|mass|batch|mailing • (?:спрос|соглас|разреш|запрос).{0,100}(перед|прежде чем|до).{0,45}отправ|(?:перед|прежде чем|до).{0,45}отправ.{0,100}(спрос|соглас|разреш|запрос) ~ массов|рассыл|пакетн ~ приглаш
D • keep correspondence and connector credentials out of Tentura • not |never |keep .{0,90}out of ~ cop(y|ied)|stor|upload|paste|keep|pass ~ correspondence|messages|communications ~ credential|token ~ tentura • не |нельзя|вне ~ копир|сохраня|перенос|загруж|переда|остав ~ переписк|сообщен ~ уч[её]тн.{0,10}данн|токен|ключ|парол ~ tentura|тентур
D • keep uncertain ties out of trust and delegated decisions • uncertain|unverified|unconfirmed|tentative ~ ties|relationships|connections ~ not |never |out of|exclude ~ trust ~ delegat ~ decision • сомнит|неподтвержд|непровер|неувер|ненад[её]ж|неясн ~ связ|отношен ~ не |нельзя|исключ ~ довер ~ делегир ~ решен
E • summarize the group, people, Field, drafts, work and open decisions • summari|recap|report ~ communit|circles ~ recogniz|existing|known ~ new ~ people|contacts ~ field ~ draft ~ channel ~ propos ~ work|activity ~ unresolved|open decision|outstanding ~ next (actions?|steps?) • итог|сводк|резюм ~ сообществ|круг ~ узнан|знаком|распозна|существующ ~ нов ~ люд|люде|контакт ~ пол[ея] ~ черновик ~ канал ~ предлож ~ дел|работ|задач ~ нереш|открыт|оста ~ следующ.{0,15}(шаг|действ)
D • organize and tag selected people only in the approved scope • after ~ invit ~ arrange|organize|group ~ field ~ tag ~ approv|confirm|scope • после ~ приглаш ~ располож|организ|размест ~ пол[ея] ~ метк ~ соглас|одобрен|разрешен
D • recheck how notes and tags affect familiarity • note ~ tag ~ familiar ~ recheck|verify|affect|may change • заметк ~ метк ~ знаком ~ проверь|перепроверь|влия|может измен
E • document stable resume keys • tentura_onboarding_resume ~ \brun_key\b ~ \bitem_key\b ~ stable|same|reuse|opaque|scoped • tentura_onboarding_resume ~ \brun_key\b ~ \bitem_key\b ~ стабиль|непрозрач|повтор|тот же|привязан
E • reconcile before retrying • reconcil|compar|check current|check the current ~ before|first ~ retry|repeat • свер|сопостав|провер.{0,30}состоян ~ прежде|перед|сначала|до  ~ повтор
E • preserve manual edits and report skipped conflicts • manual|user.{0,20}(edit|change) ~ preserv|keep|do not overwrit ~ skip|do not overwrit|leave ~ report|show|tell ~ conflict • ручн|пользовател.{0,25}измен ~ сохран|не перезапис|не затира ~ пропуст|пропуск|не перезапис|остав ~ сообщ|покаж|отраз ~ конфликт
E • keep external draft IDs with the assistant • external draft ~ ids?|identifiers? ~ keep|stay|remain ~ assistant ~ opaque|item_key • внешн.{0,30}черновик ~ идентификатор|\bid\b ~ остав|хран|держ ~ помощник|ассистент ~ непрозрач|item_key
E • explain irreversible effects and use undo and removal paths • irreversib|cannot be undone|cannot undo ~ undo|restore|tentura_field_restore ~ remov|delet ~ tentura_|app|settings|field|ui • необрат|нельзя отмен|невозможно отмен ~ отмен|восстанов|tentura_field_restore ~ удал ~ tentura_|приложени|настройк|поле|интерфейс
D • external delivery belongs to the assistant and connectors • assistant ~ connector ~ send|deliver ~ outside tentura|not (?:by |in |through )?tentura|external (products?|services?) • ассистент|помощник ~ коннектор ~ отправ|достав ~ вне (tentura|тентур)|не (tentura|тентур)|внешн.{0,25}(продукт|сервис)
''';

void _expectOnboardingPlaybook(String lang) {
  final guide = File(
    'assets/agent_guide/$lang/superconnector-playbook.md',
  ).readAsStringSync();
  final paragraphs = guide
      .split(RegExp(r'\n\s*\n'))
      .map(
        (p) => p.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp('[`*]'), ''),
      );
  final missing = <String>[];
  for (final row in _playbookPoints.trim().split('\n')) {
    final [phase, point, en, ru] = row.split(' • ');
    final patterns = (lang == 'en' ? en : ru)
        .split(' ~ ')
        .map(
          (text) => RegExp(text, caseSensitive: false),
        );
    if (!paragraphs.any(
      (p) => patterns.every((pattern) => pattern.hasMatch(p)),
    )) {
      missing.add('$phase: $point');
    }
  }
  final hasAskBeforeSending = lang == 'en'
      ? guide.contains('Ask the user before sending invitations.')
      : _russianAskBeforeSending.hasMatch(_plainGuideProse(guide));
  if (!hasAskBeforeSending) {
    missing.add('D: explicit ask-before-sending sentence');
  }
  for (final key in [
    'done',
    'pending',
    'changed',
    'conflict',
    'unavailable',
    'retry_after_seconds',
    'check_external_draft',
  ]) {
    // Require machine-readable status/code names, not an incidental word in prose.
    if (!guide.contains('`$key`')) missing.add('E: document `$key`');
  }
  expect(missing, isEmpty, reason: 'Missing $lang playbook guidance');
}

// Require a standalone Russian instruction that actually tells the assistant
// to ask the user before sending invitations. Keyword matches for the separate
// bulk-mail paragraph are not a substitute for this sentence.
final _russianAskBeforeSending = RegExp(
  r'(?:^|[.!?]\s+|\n)\s*(?:[-‑*#]\s*|\d+\.\s+)?'
  r'(?=[^.!?\n]*(?:спрос(?:ите|и)|уточн(?:ите|и)|запрос(?:ите|и)|получ(?:ите|и)))'
  r'(?=[^.!?\n]*пользовател[яеюь])'
  r'(?=[^.!?\n]*(?:перед\s+отправк[а-яё]*|до\s+отправк[а-яё]*|прежде\s+чем\s+отправ[а-яё]*)\s+приглаш[а-яё]+)'
  r'(?![^.!?\n]*не\s+(?:спрашивайте|спросите|запрашивайте))'
  r'[^.!?\n]+[.!]',
  caseSensitive: false,
  unicode: true,
);

String _plainGuideProse(String markdown) => markdown
    .replaceAll(RegExp('[`*_]'), '')
    .replaceAll(RegExp(r'[ \t]*\n(?![ \t]*\n)[ \t]*'), ' ');

// Match affirmative claims of either sending or enforcing an external send
// rule, including passive wording. Explicit disclaimers may name the same
// verbs. This is a prose guard, not a proof of arbitrary paraphrases.
RegExp _externalEnforcement(String lang) {
  const enActor =
      r'\bTentura(?:\s+(?:itself|will|can|may|also|automatically|always|can reliably))*\s+';
  const enAction =
      r'(?:send|deliver|approv|polic|monitor|guarantee|block|ensur|enforc|prevent|stop|control|restrict|require|verif|polic)[a-z]*\b';
  const enTarget =
      r'\b(?:external|third.party|other (?:products?|apps?|services?)|outside|connectors?|messages?|invitations?|sends?)\b';
  const ruActor =
      r'(?:Tentura|Тентура)(?:\s+(?:сама|может|будет|автоматически|также|всегда))*\s+';
  const ruAction =
      '(?:отправ|достав|одобр|контролир|отслежива|гарантир|блокир|предотвращ|обеспечива|следит|запрещ|проверя)[а-яё]*';
  const ruTarget =
      '(?:внешн|сторонн|други[ех]|за пределами|коннектор|сообщен|приглаш)';
  const rest = r'[^.!?\n]*';
  return RegExp(
    lang == 'en'
        ? '$enActor$enAction$rest$enTarget|$enTarget$rest$enActor$enAction|'
              '$enTarget$rest\\b(?:sent|delivered|approved|blocked|prevented|monitored|guaranteed|enforced)\\s+by Tentura\\b'
        : '$ruActor$ruAction$rest$ruTarget|$ruTarget$rest$ruActor$ruAction|'
              '$ruTarget$rest(?:отправля|блокиру|контролиру)[а-яё]*\\s+(?:системой\\s+)?(?:Tentura|Тентурой)',
    caseSensitive: false,
    unicode: true,
  );
}

void networkGuideTests() {
  for (final lang in ['en', 'ru']) {
    String readGuide() => File(
      'assets/agent_guide/$lang/trust-and-visibility.md',
    ).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
    test(
      '$lang trust guide identifies every network read by its exact code name',
      () {
        final guide = readGuide();
        for (final tool in networkReads) {
          expect(guide, contains('`$tool`'), reason: '$lang: $tool');
        }
      },
    );
    test(
      '$lang trust guide explains that past trust changes are not recorded',
      () {
        final guide = readGuide();
        // Keep the negation and verb tied to the subject. An unrelated
        // privacy warning in the same paragraph is not a history disclosure.
        final disclosure = lang == 'en'
            ? r'\b(?:past trust changes|past changes (?:to|in) trust) are not recorded\b|\b(?:tentura|we) (?:does|do) not record past (?:trust changes|changes (?:to|in) trust)\b'
            : r'(?:^|\s)(?:прошлые изменения доверия не (?:записываются|фиксируются|сохраняются)|история изменений доверия не (?:записывается|фиксируется|сохраняется|вед[ёе]тся)|(?:tentura|тентура) не (?:записывает|фиксирует|сохраняет) прошлые изменения доверия)(?=[\s.,;:!?]|$)';
        expect(
          guide,
          matches(RegExp(disclosure, caseSensitive: false, unicode: true)),
        );
      },
    );
  }
}

/// Tools whose guide entry carries a complete call example.
const _exampleTools = [
  'tentura_attention_ack',
  'tentura_candidate_assess',
  'tentura_connect',
  'tentura_disconnect',
  'tentura_offer_withdraw',
  'tentura_overview',
  'tentura_request_update',
  'tentura_requests_list',
];

/// The frozen schemas mcp_parity_ci_pg_test.dart proves equal to tools/list.
Map<String, InventoryJson> _frozenInputs() {
  final snapshot =
      jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
          as InventoryJson;
  return {
    for (final MapEntry(:key, :value)
        in (snapshot['tools']! as InventoryJson).entries)
      key: (value! as InventoryJson)['inputSchema']! as InventoryJson,
  };
}

/// Paragraphs, list items and table rows: what a reader takes in at once.
List<String> _guideBlocks(String page) => page
    .split(RegExp(r'\n\s*\n|\n(?=\s*(?:[-*|]|\d+\.)\s?)'))
    .where((block) => block.trim().isNotEmpty)
    .toList();

/// Whether [block] explains something in [lang] beyond names and code.
bool _hasProse(String block, String lang) =>
    RegExp(lang == 'ru' ? '[а-яё]{2,}' : '[a-z]{2,}', caseSensitive: false)
        .allMatches(
          block
              .replaceAll(RegExp(r'```[\s\S]*?```|`[^`]*`'), ' ')
              .replaceAll(RegExp(r'\b\w*_\w*\b'), ' '),
        )
        .length >=
    4;

/// Every `action` argument in [schema], with its allowed values.
Iterable<String> _actionValues(Object? schema) sync* {
  if (schema is List) {
    for (final entry in schema) {
      yield* _actionValues(entry);
    }
  } else if (schema is InventoryJson) {
    if (schema['properties'] case {
      'action': {'enum': final List<Object?> values},
    }) {
      yield* values.cast<String>();
    }
    for (final entry in schema.values) {
      yield* _actionValues(entry);
    }
  }
}

/// JSON objects of arguments, each under the last tool named before it.
Map<String, List<InventoryJson>> _callExamples(String page) {
  final examples = <String, List<InventoryJson>>{};
  final tools = RegExp(r'\btentura_\w+').allMatches(page).toList();
  var at = page.indexOf('{');
  while (at >= 0) {
    final end = _jsonEnd(page, at);
    Object? value;
    if (end != null) {
      try {
        value = jsonDecode(page.substring(at, end));
      } on FormatException {
        // Shorthand such as `{kind, id}` is not a call example.
      }
    }
    final named = tools.where((tool) => tool.end <= at);
    if (value is InventoryJson && named.isNotEmpty) {
      examples.putIfAbsent(named.last[0]!, () => []).add(value);
      at = page.indexOf('{', end!);
    } else {
      at = page.indexOf('{', at + 1);
    }
  }
  return examples;
}

int? _jsonEnd(String text, int start) {
  var depth = 0;
  var quoted = false;
  for (var i = start; i < text.length; i++) {
    final char = text[i];
    if (quoted) {
      if (char == r'\') {
        i++;
      } else if (char == '"') {
        quoted = false;
      }
    } else if (char == '"') {
      quoted = true;
    } else if (char == '{') {
      depth++;
    } else if (char == '}' && --depth == 0) {
      return i + 1;
    }
  }
  return null;
}

/// Why the server would refuse [arguments], checking the keywords these
/// tools' input schemas use.
List<String> _argumentErrors(InventoryJson arguments, InventoryJson schema) {
  final fields =
      schema['properties'] as InventoryJson? ?? const <String, Object?>{};
  return [
    for (final name in schema['required'] as List<Object?>? ?? const [])
      if (!arguments.containsKey(name)) 'missing $name',
    for (final MapEntry(key: name, :value) in arguments.entries)
      if (fields[name] case final InventoryJson field) ...[
        if (field['enum'] case final List<Object?> allowed
            when !allowed.contains(value))
          '$name: $value is not one of $allowed',
        if (!switch (field['type']) {
          'string' => value is String,
          'integer' => value is int,
          'boolean' => value is bool,
          'array' => value is List,
          _ => true,
        })
          '$name: $value is not a ${field['type']}',
      ] else
        'unknown $name',
  ];
}

void completeSurfaceGuideTests() {
  for (final lang in ['en', 'ru']) {
    group('Complete tool guidance in $lang', () {
      late Map<String, InventoryJson> inputs;
      late List<String> pages;
      late String requests;
      setUp(() {
        inputs = _frozenInputs();
        pages = [
          for (final file in _guideFiles(lang)) file.readAsStringSync(),
        ];
        requests = File(
          'assets/agent_guide/$lang/requests.md',
        ).readAsStringSync();
      });

      test('every tool is explained in words', () {
        final blocks = pages.expand(_guideBlocks).toList();
        expect([
          for (final tool in inputs.keys)
            if (!blocks.any(
              (block) =>
                  RegExp('\\b$tool\\b').hasMatch(block) &&
                  _hasProse(block, lang),
            ))
              tool,
        ], isEmpty);
      });

      test('every action value is explained on a page about its tool', () {
        final unexplained = <String>[];
        var checked = 0;
        for (final MapEntry(key: tool, value: input) in inputs.entries) {
          final blocks = pages
              .where((page) => RegExp('\\b$tool\\b').hasMatch(page))
              .expand(_guideBlocks)
              .toList();
          for (final action in _actionValues(input)) {
            checked++;
            final named = RegExp('\\b$action\\b');
            if (!blocks.any(
              (block) => named.hasMatch(block) && _hasProse(block, lang),
            )) {
              unexplained.add('$tool $action');
            }
          }
        }
        expect(checked, isPositive);
        expect(unexplained, isEmpty);
      });

      test('names only tools and prompts that exist', () {
        final known = {...inputs.keys, ...loadMcpAgentGuide().prompts.keys};
        expect(
          {
            for (final page in pages)
              for (final match in RegExp(r'\btentura_\w+').allMatches(page))
                match[0]!,
          }.difference(known),
          isEmpty,
        );
      });

      for (final tool in _exampleTools) {
        test('$tool has a call example the server accepts', () {
          final examples = [
            for (final page in pages) ...?_callExamples(page)[tool],
          ];
          expect(examples, isNotEmpty, reason: 'No JSON arguments for $tool');
          for (final example in examples) {
            expect(
              _argumentErrors(example, inputs[tool]!),
              isEmpty,
              reason: '$tool $example',
            );
          }
          if (tool == 'tentura_offer_withdraw') {
            expect(examples, everyElement(contains('operation_id')));
          }
          if (tool == 'tentura_request_update') {
            // The Request ID alone changes nothing and is refused.
            expect(
              examples,
              everyElement(
                anyOf(
                  contains('title'),
                  contains('description'),
                  contains('status'),
                ),
              ),
            );
          }
        });
      }

      test('Request state guidance lists every section it can return', () {
        final expand =
            (inputs['tentura_request_state']!['properties']!
                    as InventoryJson)['expand']!
                as InventoryJson;
        final sections =
            ((expand['items']! as InventoryJson)['enum']! as List<Object?>)
                .cast<String>();
        expect(
          sections,
          unorderedEquals([
            'requirements',
            'media',
            'timing',
            'obligations',
            'permissions',
            'links',
            'activity',
          ]),
        );
        expect(
          _guideBlocks(requests),
          anyElement(
            allOf([
              contains('tentura_request_state'),
              contains('`expand`'),
              for (final section in sections) contains('`$section`'),
            ]),
          ),
        );
      });

      test('no section is said to be filled in a later version', () {
        final promise = RegExp(
          lang == 'en'
              ? r'\b(?:later|future|upcoming|next|newer)\s+(?:versions?|releases?)\b'
              : '(?:следующ|будущ|поздн|нов)[а-яё]* (?:верси|выпуск|релиз)[а-яё]*',
          caseSensitive: false,
        );
        expect(
          _guideBlocks(requests)
              .where((block) => block.contains('tentura_request_state'))
              .expand((block) => block.split(RegExp(r'(?<=[.!?])\s+')))
              .where(promise.hasMatch),
          isEmpty,
        );
      });

      test('each permission is paired with the tool it allows', () {
        const pairs = {
          'edit': 'tentura_request_update',
          'close': 'tentura_request_close',
          'forward': 'tentura_request_share',
        };
        // Sentences and list items; one may pair several, in the same order.
        final units = _guideBlocks(
          requests,
        ).expand((block) => block.split(RegExp(r'(?<=[.!?;])\s+'))).toList();
        List<String> ordered(String unit, Iterable<String> names) =>
            names.where((name) => unit.contains('`$name`')).toList()..sort(
              (a, b) => unit.indexOf('`$a`').compareTo(unit.indexOf('`$b`')),
            );
        for (final MapEntry(key: permission, value: tool) in pairs.entries) {
          expect(
            units.where((unit) {
              final permissions = ordered(unit, pairs.keys);
              return permissions.contains(permission) &&
                  ordered(unit, pairs.values).join(' ') ==
                      permissions.map((name) => pairs[name]).join(' ');
            }),
            isNotEmpty,
            reason: 'Pair `$permission` with $tool',
          );
        }
      });
    });
  }
}

void statementGuideTests() {
  const tools = [
    'tentura_statements_own',
    'tentura_statement_shared_requests',
    'tentura_statement_reviews',
    'tentura_statement_response',
    'tentura_person_statements',
    'tentura_statement_submit',
    'tentura_statement_edit',
    'tentura_statement_withdraw',
    'tentura_statement_remove',
    'tentura_statement_report',
    'tentura_feedback_prompt',
    'tentura_feedback_prompt_later',
    'tentura_feedback_prompt_dismiss',
    'tentura_feedback_prompt_undo',
  ];
  for (final lang in ['en', 'ru']) {
    group('Statement guidance in $lang', () {
      late List<String> blocks;
      setUp(() {
        blocks = [
          for (final file in _guideFiles(lang))
            ..._guideBlocks(file.readAsStringSync()),
        ];
      });

      test('explains every statement and feedback tool in words', () {
        expect([
          for (final tool in tools)
            if (!blocks.any(
              (block) =>
                  RegExp('\\b$tool\\b').hasMatch(block) &&
                  _hasProse(block, lang),
            ))
              tool,
        ], isEmpty);
      });

      test(
        'says that the person approves in Tentura, not through the assistant',
        () {
          // Tool names and code are not an explanation.
          final sentences = blocks
              .map(
                (block) => block
                    .replaceAll(RegExp(r'```[\s\S]*?```|`[^`]*`'), ' ')
                    .replaceAll(RegExp(r'\s+'), ' ')
                    .toLowerCase(),
              )
              .expand((text) => text.split(RegExp(r'[.!?](?:\s|$)')));
          final approval = lang == 'en'
              ? RegExp(r'\b(approv|consent)')
              : RegExp('одобр|соглас|подтвержд');
          final place = lang == 'en'
              ? RegExp(r'\bin (the )?(tentura|activity)\b')
              : RegExp('в (приложении )?(tentura|тентур|«?активност)');
          final statement = lang == 'en'
              ? RegExp('statement|self-description|wording|revision')
              : RegExp('утвержден|описани|формулировк|текст|верси|редакци');
          expect(
            sentences,
            contains(
              allOf(matches(approval), matches(place), matches(statement)),
            ),
          );
        },
      );
    });
  }
}

void statementDigestSettingGuideTests() {
  for (final (lang, screen, section, keeps) in [
    (
      'en',
      'Notification settings',
      'Email digest',
      [
        'defaults to false|off by default',
        'at most once a week',
        'email_digest: "off"',
      ],
    ),
    (
      'ru',
      'Настройки уведомлений',
      'Сводка по эл. почте',
      [
        'По умолчанию оно отключено|по умолчанию выключен',
        'не чаще раза в неделю',
        'email_digest: "off"',
      ],
    ),
  ]) {
    test(
      '$lang agent guide says where in the app to change the statement review '
      'digest',
      () {
        final entry =
            [
              for (final file in _guideFiles(lang))
                ..._guideBlocks(file.readAsStringSync()),
            ].singleWhere(
              (block) => block.trimLeft().startsWith(
                '- `tentura_notification_preferences_set`',
              ),
            );
        expect(entry, contains('statement_review_digest'));
        expect(entry, contains(screen));
        expect(entry, contains(section));
        for (final kept in keeps) {
          expect(entry, contains(RegExp(kept)));
        }
      },
    );
  }
}

void statementSearchGuideTests() {
  for (final (lang, author, meaning, reading, sharing, approval, people) in [
    (
      'en',
      r'\bauthor|\bwrote\b|written by|whose words|attribut',
      r'\bmeaning\b|semantic',
      r'\bsearch|\bsuggest|\bfind',
      r'\bshar|\bforward|\bsend',
      r'\bapprov|\bconfirm|\bagree',
      r'\bpeople\b|\bperson|\brecipient|\bwho(m)?\b',
    ),
    (
      'ru',
      'автор|написал|чьи слова|кому принадлеж',
      'смысл|значени',
      'поиск|ищ|искать|подсказ|предлож|найти',
      'отправ|перес|подел',
      'одобр|подтвер|согла',
      'люд|человек|получател|кому',
    ),
  ]) {
    group('Guidance on searching statements in $lang', () {
      const search = 'tentura_field_search';
      const candidates = 'tentura_request_forward_candidates';

      /// The sections, with their subsections, that name one of [tools].
      List<String> sections(List<String> tools) => [
        for (final file in _guideFiles(lang))
          for (final section in file.readAsStringSync().split(
            RegExp(r'\n(?=##? )'),
          ))
            if (tools.any(section.contains)) section,
      ];

      /// The explanations in those sections.
      List<String> blocks(List<String> tools) => [
        for (final section in sections(tools))
          for (final block in _guideBlocks(section))
            if (_hasProse(block, lang)) block,
      ];

      Matcher says(String pattern) =>
          matches(RegExp(pattern, caseSensitive: false));
      Matcher code(String value) => says('`[^`]*\\b$value\\b[^`]*`');

      test('explains why a row matched', () {
        expect(
          sections([search]),
          contains(
            allOf([
              for (final reason in [
                'direct',
                'wholeQuery',
                'keyword',
                'semantic',
              ])
                code(reason),
            ]),
          ),
        );
      });

      test('says that a quote has an author', () {
        expect(
          blocks([search, candidates]),
          contains(allOf(code('quote'), says(author))),
        );
      });

      test('says that search by meaning may be disabled', () {
        expect(
          blocks([search, candidates]),
          contains(allOf(code('disabled'), says(meaning))),
        );
      });

      test('asks for suggestions with the read scope, and shares with the '
          'write scope and only with approved people', () {
        expect(
          blocks([candidates]),
          contains(allOf(code('suggest'), says(people))),
        );
        expect(
          blocks([search]),
          contains(allOf(contains('`tentura.read`'), says(reading))),
        );
        expect(
          blocks([candidates, 'tentura_request_share']),
          contains(
            allOf(
              contains('`requests.write`'),
              says(sharing),
              says(approval),
            ),
          ),
        );
      });
    });
  }
}
