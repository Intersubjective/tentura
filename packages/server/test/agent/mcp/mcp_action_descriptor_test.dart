@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_coverage_fixture.dart';

const _guide = 'assets/agent_guide';
const _mcpControllers = 'lib/api/controllers/mcp';

/// The production tools frozen by the full grant's tools/list.
Set<String> _productionTools() {
  final schemas =
      jsonDecode(
            File('$plans/mcp-legacy-schemas.json').readAsStringSync(),
          )
          as InventoryJson;
  return (schemas['tools']! as InventoryJson).keys.toSet();
}

String _guideText(String language) => [
  for (final file
      in Directory('$_guide/$language').listSync().whereType<File>().where(
        (file) => file.path.endsWith('.md'),
      ))
    file.readAsStringSync(),
].join('\n');

void main() {
  group('Bounded action descriptors', () {
    test('every production tool has exactly one action descriptor', () {
      final descriptors = actionDescriptors(readInventory());
      final tools = _productionTools();
      expect(tools, isNotEmpty);
      expect(
        descriptors.keys.toSet().difference(tools),
        isEmpty,
        reason: 'Descriptors for tools that are not in production',
      );
      expect(
        tools.difference(descriptors.keys.toSet()),
        isEmpty,
        reason: 'Production tools without an action descriptor',
      );
    });

    test('each descriptor names one kind, granted scopes and its refusal '
        'codes from the closed set', () {
      final inventory = readInventory();
      final grants = inventoryGrants(inventory);
      final codes = documentedReasonCodes(inventory);
      for (final MapEntry(key: tool, value: descriptor) in actionDescriptors(
        inventory,
      ).entries) {
        expect(descriptor['kind'], isIn(actionKinds), reason: tool);
        final scopes = descriptor['scopes'];
        expect(scopes, isA<List<Object?>>(), reason: '$tool scopes');
        expect(
          (scopes! as List).toSet().difference(grants),
          isEmpty,
          reason: '$tool requires a scope no grant can carry',
        );
        final reasons = descriptor['reasonCodes'];
        expect(reasons, isA<List<Object?>>(), reason: '$tool reasonCodes');
        expect(
          (reasons! as List).toSet().difference(codes),
          isEmpty,
          reason: '$tool returns codes outside the documented set',
        );
      }
    });

    test('confirmation and budget refusals are bounded by the action kind', () {
      for (final MapEntry(key: tool, value: descriptor) in actionDescriptors(
        readInventory(),
      ).entries) {
        final reasons = (descriptor['reasonCodes']! as List).cast<String>();
        switch (descriptor['kind']) {
          case 'read':
            expect(
              reasons,
              isNot(
                anyOf(
                  contains('confirmation_required'),
                  contains('rate_limited'),
                  contains('operation_id_reused'),
                ),
              ),
              reason: '$tool is a read and never confirms or debits',
            );
          case 'private':
            expect(
              reasons,
              isNot(contains('confirmation_required')),
              reason: '$tool is private and commits without confirmation',
            );
          case 'destructive':
            expect(
              reasons,
              containsAll(['confirmation_required', 'operation_id_reused']),
              reason: tool,
            );
          case 'outward':
            expect(
              reasons,
              containsAll([
                'confirmation_required',
                'confirmation_refused',
                'operation_id_reused',
                'rate_limited',
              ]),
              reason: tool,
            );
        }
      }
    });
  });

  group('Bounded restriction descriptors', () {
    test(
      'the documented restriction set holds the shared call-path guards',
      () {
        expect(
          documentedRestrictions(readInventory()),
          containsAll(sharedRestrictions),
        );
      },
    );

    test('every descriptor lists its restrictions from the closed set', () {
      final inventory = readInventory();
      final restrictions = documentedRestrictions(inventory);
      for (final MapEntry(key: tool, value: descriptor) in actionDescriptors(
        inventory,
      ).entries) {
        final named = descriptor['restrictions'];
        expect(named, isA<List<Object?>>(), reason: '$tool restrictions');
        expect(
          (named! as List).toSet().difference(restrictions),
          isEmpty,
          reason: '$tool names a restriction outside the documented set',
        );
        expect(
          named,
          contains('scope'),
          reason: '$tool is reachable only through a granted scope',
        );
      }
    });

    test('restrictions follow the action kind: confirmation guards every '
        'destructive and outward write, the budget every outward write, and '
        'reads carry neither', () {
      for (final MapEntry(key: tool, value: descriptor) in actionDescriptors(
        readInventory(),
      ).entries) {
        final named = (descriptor['restrictions']! as List).cast<String>();
        switch (descriptor['kind']) {
          case 'read':
            expect(
              named,
              isNot(
                anyOf(contains('confirmation'), contains('outward_budget')),
              ),
              reason: '$tool is a read',
            );
          case 'private':
            expect(named, contains('replay'), reason: tool);
            expect(named, isNot(contains('outward_budget')), reason: tool);
          case 'destructive':
            expect(
              named,
              containsAll(['confirmation', 'replay']),
              reason: tool,
            );
          case 'outward':
            expect(
              named,
              containsAll(['confirmation', 'outward_budget', 'replay']),
              reason: tool,
            );
        }
      }
    });
  });

  group('Coverage audit enforces descriptors', () {
    const tool = 'tentura_request_share';

    test(
      'rejects an inventory with a production tool but no descriptor',
      () async {
        final manifest = readInventory();
        if (manifest['actions'] case final Map<String, Object?> actions) {
          actions.remove(tool);
        }
        expectRejected(
          await checkCoverage(staticOnly: true, manifest: manifest),
          tool,
        );
      },
    );

    test(
      'rejects a descriptor that names an undocumented reason code',
      () async {
        const code = 'undocumented_refusal_example';
        final manifest = readInventory();
        final actions = switch (manifest['actions']) {
          final Map<String, Object?> actions => actions,
          _ => manifest['actions'] = <String, Object?>{},
        };
        final descriptor = switch (actions[tool]) {
          final Map<String, Object?> descriptor => descriptor,
          _ => actions[tool] = <String, Object?>{
            'kind': 'outward',
            'scopes': ['requests.write'],
            'restrictions': ['scope'],
            'reasonCodes': <Object?>[],
          },
        };
        descriptor['reasonCodes'] = [
          ...?(descriptor['reasonCodes'] as List<Object?>?),
          code,
        ];
        expectRejected(
          await checkCoverage(staticOnly: true, manifest: manifest),
          code,
        );
      },
    );
  });

  group('Closed refusal reason codes', () {
    test('the shared tool-call codes belong to the documented set', () {
      expect(
        documentedReasonCodes(readInventory()),
        containsAll(toolCallReasonCodes),
      );
    });

    // Codes built at runtime (domain error codes, interpolations) are checked
    // on the live responses in mcp_action_security_pg_test.dart; this covers
    // the literals a test may never reach.
    test('every literal refusal code in the MCP controllers is documented', () {
      final codes = documentedReasonCodes(readInventory());
      final literal = RegExp(r"""'code':\s*'([a-z][a-z0-9_]*)'""");
      final found = <String, String>{};
      for (final file
          in Directory(_mcpControllers)
              .listSync(recursive: true)
              .whereType<File>()
              .where((file) => file.path.endsWith('.dart'))) {
        for (final match in literal.allMatches(file.readAsStringSync())) {
          found[match.group(1)!] = file.path;
        }
      }
      expect(found, isNotEmpty);
      for (final MapEntry(key: code, value: path) in found.entries) {
        expect(codes, contains(code), reason: '$code returned by $path');
      }
    });

    for (final language in ['en', 'ru']) {
      test('the $language agent guide explains every reason code', () {
        final lines = _guideText(language).split('\n');
        // The shared tool-call codes plus whatever the inventory documents,
        // so a missing inventory list does not hide an unexplained code.
        final codes = {
          ...toolCallReasonCodes,
          ...?(readInventory()['reasonCodes'] as List<Object?>?)
              ?.cast<String>(),
        };
        final quoted = RegExp('`([a-z][a-z0-9_]*)`');
        for (final code in codes) {
          // A code is explained on a list item or table row that names this
          // code and no other documented code, followed by prose.
          final line = lines.firstWhere(
            (line) {
              final named = quoted
                  .allMatches(line)
                  .map((match) => match.group(1)!)
                  .where(codes.contains)
                  .toSet();
              return named.length == 1 && named.single == code;
            },
            orElse: () => '',
          );
          expect(
            line,
            isNotEmpty,
            reason: 'The $language guide has no line explaining `$code`',
          );
          final prose = line
              .replaceAll('`$code`', ' ')
              .replaceAll(RegExp(r'[|*:\-–—]'), ' ')
              .split(RegExp(r'\s+'))
              .where((word) => RegExp(r'\p{L}', unicode: true).hasMatch(word))
              .toList();
          expect(
            prose.length,
            greaterThanOrEqualTo(5),
            reason:
                '`$code` needs an explanation sentence, not a bare '
                'mention: "$line"',
          );
          if (language == 'ru') {
            final russian = prose.where(
              (word) => RegExp('[А-Яа-яЁё]').hasMatch(word),
            );
            expect(
              russian.length * 2,
              greaterThanOrEqualTo(prose.length),
              reason:
                  'The ru explanation of `$code` must be in Russian: '
                  '"$line"',
            );
          }
        }
      });
    }
  });
}
