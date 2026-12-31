@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/mutation/_mutations_all.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';

import '../../../support/client_schema.dart';
import '../../../support/offline_pg_notifications.dart';
import '../../../support/retired_graphql.dart';
import '../../../support/smoke_env.dart';
import '../../../support/test_di.dart';

/// The client generates its operations from the committed SDL, so that must
/// declare statement operations just as V2 serves them. Hasura adds the `v2_`
/// prefix to the V2 types it stitches.
void main() {
  final sdl = readClientSchema();
  late Map<String, GraphQLObjectField<dynamic, dynamic>> queries;
  late Map<String, GraphQLObjectField<dynamic, dynamic>> mutations;

  setUpAll(() async {
    registerOfflinePgNotifications();
    await configureTestDependencies(smokeTestEnv());
    queries = {for (final field in queriesAll) field.name: field};
    mutations = {for (final field in mutationsAll) field.name: field};
  });
  tearDownAll(() async {
    await getIt.reset();
    getIt.skipDoubleRegistration = false;
  });

  test('statement review digest is optional on write and non-null on both '
      'preference results in V2 and the client schema', () {
    const field = 'statementReviewDigest';
    const update = 'notificationPreferencesUpdate';
    for (final (root, served, name) in [
      ('query_root', queries, 'notificationPreferences'),
      ('mutation_root', mutations, update),
    ]) {
      final operation = served[name]!;
      final client = committedFields(sdl, root)[name]!;
      final live = servedField(operation);
      if (name == update) {
        expect(live.args[field], 'Boolean', reason: 'V2 update argument');
        expect(client.args[field], 'Boolean', reason: 'client update argument');
      }
      expect(client.type, live.type, reason: name);
      final type = live.type.replaceAll('!', '');
      expect(
        reachableTypes([operation])[type]?[field]?.type,
        'Boolean!',
        reason: name,
      );
      expect(committedFields(sdl, type)[field]?.type, 'Boolean!', reason: name);
    }
  });

  bool isStatement(String name) => name.startsWith('statement');

  test('the committed client schema has every statement operation with the '
      'arguments and result that V2 declares', () {
    final committedQueries = committedFields(sdl, 'query_root');
    final committedMutations = committedFields(sdl, 'mutation_root');
    // An operation known to be in step proves that both sides read alike.
    expect(
      schemaText(committedQueries['fieldSearch']!),
      schemaText(servedField(queries['fieldSearch']!)),
    );
    for (final (served, committed, example) in [
      (queries, committedQueries, 'statementReviewList'),
      (mutations, committedMutations, 'statementSubmit'),
    ]) {
      expect(served.keys, contains(example), reason: 'V2 serves no $example');
      expect(
        {
          for (final MapEntry(:key, :value) in committed.entries)
            if (isStatement(key)) key: schemaText(value),
        },
        {
          for (final MapEntry(:key, :value) in served.entries)
            if (isStatement(key)) key: schemaText(servedField(value)),
        },
      );
    }
  });

  test('the committed client schema has every type that a statement operation '
      'returns, field for field', () {
    final results = reachableTypes([
      for (final field in [...queries.values, ...mutations.values])
        if (isStatement(field.name)) field,
    ]);
    expect(results, isNotEmpty, reason: 'V2 returns no statement data');
    for (final MapEntry(key: name, value: fields) in results.entries) {
      expect(
        {
          for (final MapEntry(:key, :value) in committedFields(
            sdl,
            name,
          ).entries)
            key: schemaText(value),
        },
        {
          for (final field in fields.entries)
            field.key: schemaText(field.value),
        },
        reason: name,
      );
    }
  });

  test('Activity details and feedback actions match V2 in the client schema '
      'and derive the actor from the session', () {
    const details = {
      'statementResponseDetail': ['responseId'],
      'feedbackPromptDetail': ['cardId'],
    };
    const actions = {
      'feedbackPromptLater': ['cardId', 'actionKey'],
      'feedbackPromptDismiss': ['cardId', 'actionKey'],
      'feedbackPromptUndo': ['cardId', 'actionId'],
    };
    final roots = <GraphQLObjectField<dynamic, dynamic>>[];
    for (final (root, served, required) in [
      ('query_root', queries, details),
      ('mutation_root', mutations, actions),
    ]) {
      final client = committedFields(sdl, root);
      expect(served.keys, containsAll(required.keys), reason: root);
      for (final MapEntry(:key, :value) in required.entries) {
        expect(
          servedField(served[key]!).args.keys,
          unorderedEquals(value),
          reason: key,
        );
      }
      bool relevant(String name) =>
          required.containsKey(name) || name.startsWith('feedbackPrompt');
      roots.addAll(served.values.where((field) => relevant(field.name)));
      expect(
        {
          for (final name in client.keys.where(relevant))
            name: schemaText(client[name]!),
        },
        {
          for (final name in served.keys.where(relevant))
            name: schemaText(servedField(served[name]!)),
        },
        reason: root,
      );
    }
    for (final MapEntry(key: type, value: fields) in reachableTypes(
      roots,
    ).entries) {
      expect(
        committedFields(sdl, type).map((k, v) => MapEntry(k, schemaText(v))),
        fields.map((k, v) => MapEntry(k, schemaText(v))),
        reason: type,
      );
    }
  });

  test(
    'Tag-free V2 schema in the client omits retired declarations and matches served signatures',
    () {
      final issues = <String>[];
      for (final (root, served, retired, kept) in [
        (
          'query_root',
          queries,
          retiredQueries,
          {
            'invitePromptStates',
            'inviteSeedPromptState',
            'personFriendContextBatch',
            'forwardCandidateContext',
            'beaconHierarchyCapabilities',
            'beaconChildren',
            'beaconChildPreview',
            'constellationField',
            'constellationFieldRequests',
            'BeaconParticipantList',
            'helpOffersWithCoordination',
            'closureState',
          },
        ),
        (
          'mutation_root',
          mutations,
          {...retiredMutations, 'evaluationSubmit'},
          {
            ...requestWrites,
            ...retiredArguments.keys,
            'phantomCreateBatch',
            'inviteSeedPromptSkip',
          },
        ),
      ]) {
        final fields = committedFields(sdl, root);
        for (final name in fields.keys.where(retired.contains)) {
          issues.add('$root.$name');
        }
        for (final name in kept) {
          final client = fields[name];
          final live = served[name];
          if (client == null || live == null) {
            issues.add('missing $root.$name');
            continue;
          }
          final removed = requestWrites.contains(name)
              ? categories
              : retiredArguments[name] ?? const <String>{};
          for (final arg in client.args.keys.where(removed.contains)) {
            issues.add('$name($arg)');
          }
          // Hasura prefixes an already-prefixed V2 type again. Compare the
          // effective types, retaining list, element and argument nullability.
          String signature(SchemaField field) => schemaText(field).replaceAll(
            RegExp(r'\b(?:v2_)+'),
            '',
          );
          final actual = signature(client);
          final expected = signature(servedField(live));
          if (actual != expected) issues.add('$name$actual vs V2 $expected');
        }
      }
      final names = RegExp(
        r'^(?:type|input|enum|scalar|interface|union) (\w+)',
        multiLine: true,
      ).allMatches(sdl).map((m) => m[1]!).toSet();
      issues.addAll(names.where((n) => retiredTypes.contains(bareName(n))));
      for (final MapEntry(key: type, value: removed)
          in retiredMembers.entries) {
        final matches = names.where((n) => bareName(n) == type);
        expect(matches, isNotEmpty, reason: type);
        for (final name in matches) {
          final fields = committedFields(sdl, name);
          issues.addAll(
            fields.keys.where(removed.contains).map((f) => '$name.$f'),
          );
        }
      }
      issues.addAll(
        RegExp(
          r'\b(?:acknowledgeableHelpTags|acknowledgedHelpTags|maxAcknowledgedHelpTags)\s*:',
        ).allMatches(sdl).map((m) => m[0]!),
      );
      expect(issues, isEmpty);
    },
  );

  test(
    'Tag-free V2 schema baselines retain ordinary mutations without their legacy inputs',
    () {
      final stale = <String>[];
      for (final file in [
        'v2_schema_baseline.txt',
        'client_schema_baseline.txt',
      ]) {
        final baseline = _baseline(file);
        for (final op in {
          ...requestWrites,
          ...retiredArguments.keys,
          'phantomCreateBatch',
          'inviteSeedPromptSkip',
        }) {
          final field = baseline[('mutation_root', op)];
          expect(field, isNotNull, reason: '$file: $op');
          final removed = requestWrites.contains(op)
              ? categories
              : retiredArguments[op] ?? const <String>{};
          for (final arg in field!.args.keys.where(removed.contains)) {
            stale.add('$file: $op($arg)');
          }
        }
        for (final (root, field) in baseline.keys) {
          final type = bareName(root);
          if ((root == 'query_root' && retiredQueries.contains(field)) ||
              (root == 'mutation_root' &&
                  (retiredMutations.contains(field) ||
                      field == 'evaluationSubmit')) ||
              retiredTypes.contains(type) ||
              (retiredMembers[type]?.contains(field) ?? false)) {
            stale.add('$file: $root.$field');
          }
        }
      }
      expect(stale, isEmpty);
    },
  );

  test(
    'Post publication is the only schema surface for typed personal handover links',
    () {
      const result = 'v2_PostPublishResult';
      const link = 'v2_PhantomHandoverLink';
      const argument = 'phantomRecipientIds';
      const handovers = 'phantomHandoverLinks';
      final roots = [...queries.values, ...mutations.values];
      final types = reachableTypes(roots);
      final clientMutations = committedFields(sdl, 'mutation_root');
      final servedMutation = servedField(mutations['postPublish']!);
      final clientMutation = clientMutations['postPublish']!;
      final v2Baseline = _baseline('v2_schema_baseline.txt');
      final clientBaseline = _baseline('client_schema_baseline.txt');
      for (final (surface, operation, field) in [
        (
          'served V2',
          servedMutation,
          (String type, String field) => types[type]?[field],
        ),
        (
          'client SDL',
          clientMutation,
          (String type, String field) => committedFields(sdl, type)[field],
        ),
        (
          'V2 baseline',
          v2Baseline[('mutation_root', 'postPublish')]!,
          (String type, String field) => v2Baseline[(type, field)],
        ),
        (
          'client baseline',
          clientBaseline[('mutation_root', 'postPublish')]!,
          (String type, String field) => clientBaseline[(type, field)],
        ),
      ]) {
        expect(operation.args[argument], '[String!]', reason: surface);
        expect(operation.type, '$result!', reason: surface);
        expect(field(result, handovers)?.type, '[$link!]!', reason: surface);
        expect(field(result, handovers)?.args, isEmpty, reason: surface);
        expect(field(link, 'phantomId')?.type, 'String!', reason: surface);
        expect(field(link, 'inviteUrl')?.type, 'String!', reason: surface);
      }

      final liveFields = {
        for (final root in roots) ('root', root.name): servedField(root),
        for (final type in types.entries)
          for (final field in type.value.entries)
            (type.key, field.key): field.value,
      };
      final clientFields = {
        for (final block in RegExp(
          r'^(?:type|input) (\w+) \{$',
          multiLine: true,
        ).allMatches(sdl))
          for (final field in committedFields(sdl, block[1]!).entries)
            (block[1]!, field.key): field.value,
      };
      bool uses(String name, SchemaField f) => [f.type, ...f.args.values].any(
        (type) => type.replaceAll(RegExp(r'[\[\]!]'), '') == name,
      );
      for (final (fields, mutationRoot) in [
        (liveFields, 'root'),
        (clientFields, 'mutation_root'),
        (v2Baseline, 'mutation_root'),
        (clientBaseline, 'mutation_root'),
      ]) {
        expect(fields.keys.where((key) => uses(link, fields[key]!)), [
          (result, handovers),
        ]);
        expect(fields.keys.where((key) => uses(result, fields[key]!)), [
          (mutationRoot, 'postPublish'),
        ]);
      }
    },
  );

  // Released clients still send documents written against these declarations.
  // Remove or change a line of the baseline only when dropping that support is
  // the point of the change.
  group('every declaration that released clients rely on is kept', () {
    test('by the V2 server', () {
      final served = {
        'query_root': {
          for (final field in queries.values) field.name: servedField(field),
        },
        'mutation_root': {
          for (final field in mutations.values) field.name: servedField(field),
        },
        ...reachableTypes([...queries.values, ...mutations.values]),
      };
      expect(
        _broken(_baseline('v2_schema_baseline.txt'), (type) => served[type]),
        isEmpty,
      );
    });

    // This baseline has every root field, Hasura's own included, and the types
    // that Hasura takes from V2. Those differ from V2 in details, such as a
    // second prefix, so the two schemas cannot share a baseline.
    test('by the committed client schema', () {
      final parsed = <String, Map<String, SchemaField>?>{};
      expect(
        _broken(
          _baseline('client_schema_baseline.txt'),
          (type) => parsed.putIfAbsent(
            type,
            () =>
                sdl.contains(RegExp('^(?:type|input) $type {', multiLine: true))
                ? committedFields(sdl, type)
                : null,
          ),
        ),
        isEmpty,
      );
    });
  });
}

typedef _Baseline = Map<(String, String), SchemaField>;

_Baseline _baseline(String file) => {
  for (final line in File(
    'test/api/controllers/graphql/$file',
  ).readAsLinesSync())
    ..._parseBaseline(line),
};

/// One `type.field(argument: Type, ...): Type` declaration.
_Baseline _parseBaseline(String line) {
  final match = RegExp(r'^(\w+)\.(\w+)\((.*)\): (\S+)$').firstMatch(line);
  if (match == null) throw FormatException('Unreadable baseline line', line);
  return {
    (match[1]!, match[2]!): (args: schemaArguments(match[3]!), type: match[4]!),
  };
}

/// What a document valid against [baseline] could no longer rely on.
List<String> _broken(
  _Baseline baseline,
  Map<String, SchemaField>? Function(String type) current,
) {
  expect(baseline, isNotEmpty);
  final broken = <String>[];
  for (final MapEntry(key: (type, name), value: before) in baseline.entries) {
    final now = current(type)?[name];
    if (now == null) {
      broken.add('$type.$name is gone');
      continue;
    }
    if (now.type != before.type) {
      broken.add('$type.$name: ${before.type} became ${now.type}');
    }
    for (final MapEntry(:key, :value) in before.args.entries) {
      if (now.args[key] != value) {
        broken.add('$type.$name($key: $value) became ${now.args[key]}');
      }
    }
    for (final MapEntry(:key, :value) in now.args.entries) {
      if (!before.args.containsKey(key) && value.endsWith('!')) {
        broken.add('$type.$name now requires $key: $value');
      }
    }
  }
  return broken;
}
