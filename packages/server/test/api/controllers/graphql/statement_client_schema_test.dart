@Tags(['repo-files'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/mutation/_mutations_all.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';

import '../../../support/offline_pg_notifications.dart';
import '../../../support/smoke_env.dart';
import '../../../support/test_di.dart';

typedef _Field = ({Map<String, String> args, String type});

/// The client generates its operations from the committed SDL, so that must
/// declare statement operations just as V2 serves them. Hasura adds the `v2_`
/// prefix to the V2 types it stitches.
void main() {
  final sdl = File('../client/lib/data/gql/schema.graphql')
      .readAsStringSync()
      // Descriptions may hold anything, including text that looks like a field.
      .replaceAll(RegExp(r'^ *"""[\s\S]*?"""\n', multiLine: true), '');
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
      final client = _committed(sdl, root)[name]!;
      final live = _served(operation);
      if (name == update) {
        expect(live.args[field], 'Boolean', reason: 'V2 update argument');
        expect(client.args[field], 'Boolean', reason: 'client update argument');
      }
      expect(client.type, live.type, reason: name);
      final type = live.type.replaceAll('!', '');
      expect(
        _reachable([operation])[type]?[field]?.type,
        'Boolean!',
        reason: name,
      );
      expect(_committed(sdl, type)[field]?.type, 'Boolean!', reason: name);
    }
  });

  bool isStatement(String name) => name.startsWith('statement');

  test('the committed client schema has every statement operation with the '
      'arguments and result that V2 declares', () {
    final committedQueries = _committed(sdl, 'query_root');
    final committedMutations = _committed(sdl, 'mutation_root');
    // An operation known to be in step proves that both sides read alike.
    expect(
      _text(committedQueries['fieldSearch']!),
      _text(_served(queries['fieldSearch']!)),
    );
    for (final (served, committed, example) in [
      (queries, committedQueries, 'statementReviewList'),
      (mutations, committedMutations, 'statementSubmit'),
    ]) {
      expect(served.keys, contains(example), reason: 'V2 serves no $example');
      expect(
        {
          for (final MapEntry(:key, :value) in committed.entries)
            if (isStatement(key)) key: _text(value),
        },
        {
          for (final MapEntry(:key, :value) in served.entries)
            if (isStatement(key)) key: _text(_served(value)),
        },
      );
    }
  });

  test('the committed client schema has every type that a statement operation '
      'returns, field for field', () {
    final results = _reachable([
      for (final field in [...queries.values, ...mutations.values])
        if (isStatement(field.name)) field,
    ]);
    expect(results, isNotEmpty, reason: 'V2 returns no statement data');
    for (final MapEntry(key: name, value: fields) in results.entries) {
      expect(
        {
          for (final MapEntry(:key, :value) in _committed(sdl, name).entries)
            key: _text(value),
        },
        {for (final field in fields.entries) field.key: _text(field.value)},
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
      final client = _committed(sdl, root);
      expect(served.keys, containsAll(required.keys), reason: root);
      for (final MapEntry(:key, :value) in required.entries) {
        expect(
          _served(served[key]!).args.keys,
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
            name: _text(client[name]!),
        },
        {
          for (final name in served.keys.where(relevant))
            name: _text(_served(served[name]!)),
        },
        reason: root,
      );
    }
    for (final MapEntry(key: type, value: fields) in _reachable(
      roots,
    ).entries) {
      expect(
        _committed(sdl, type).map((k, v) => MapEntry(k, _text(v))),
        fields.map((k, v) => MapEntry(k, _text(v))),
        reason: type,
      );
    }
  });

  // Released clients still send documents written against these declarations.
  // Remove or change a line of the baseline only when dropping that support is
  // the point of the change.
  group('every declaration that released clients rely on is kept', () {
    test('by the V2 server', () {
      final served = {
        'query_root': {
          for (final field in queries.values) field.name: _served(field),
        },
        'mutation_root': {
          for (final field in mutations.values) field.name: _served(field),
        },
        ..._reachable([...queries.values, ...mutations.values]),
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
      final parsed = <String, Map<String, _Field>?>{};
      expect(
        _broken(
          _baseline('client_schema_baseline.txt'),
          (type) => parsed.putIfAbsent(
            type,
            () =>
                sdl.contains(RegExp('^(?:type|input) $type {', multiLine: true))
                ? _committed(sdl, type)
                : null,
          ),
        ),
        isEmpty,
      );
    });
  });
}

typedef _Baseline = Map<(String, String), _Field>;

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
    (match[1]!, match[2]!): (args: _arguments(match[3]!), type: match[4]!),
  };
}

/// What a document valid against [baseline] could no longer rely on.
List<String> _broken(
  _Baseline baseline,
  Map<String, _Field>? Function(String type) current,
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

/// The object and input types that [roots] use, by their stitched names.
Map<String, Map<String, _Field>> _reachable(
  Iterable<GraphQLObjectField<dynamic, dynamic>> roots,
) {
  final types = <String, Map<String, _Field>>{};
  void collect(GraphQLType<dynamic, dynamic> type) {
    switch (type) {
      case GraphQLNonNullableType(:final ofType):
        collect(ofType);
      case GraphQLListType(:final ofType):
        collect(ofType);
      case GraphQLObjectType(:final fields):
        if (types.containsKey(_stitched(type.name))) return;
        types[_stitched(type.name)] = {
          for (final field in fields) field.name: _served(field),
        };
        for (final field in fields) {
          collect(field.type);
          for (final input in field.inputs) {
            collect(input.type);
          }
        }
      case GraphQLInputObjectType(:final inputFields):
        if (types.containsKey(_stitched(type.name))) return;
        types[_stitched(type.name)] = {
          for (final field in inputFields)
            field.name: (args: const {}, type: _name(field.type)),
        };
        for (final field in inputFields) {
          collect(field.type);
        }
    }
  }

  for (final root in roots) {
    collect(root.type);
    for (final input in root.inputs) {
      collect(input.type);
    }
  }
  return types;
}

/// Argument order carries no meaning and differs between SDL printers.
String _text(_Field field) {
  final names = field.args.keys.toList()..sort();
  return '(${names.map((name) => '$name: ${field.args[name]}').join(', ')})'
      ': ${field.type}';
}

/// The checked-in SDL indents every field by two spaces and its arguments, when
/// they take several lines, by four.
Map<String, _Field> _committed(String sdl, String type) {
  final blocks = sdl.split(
    RegExp('^(?:type|input) $type \\{\$', multiLine: true),
  );
  expect(blocks, hasLength(2), reason: 'The client schema has no type $type');
  return {
    for (final match in RegExp(
      r'^  (\w+)(?:\(([^)]*)\))?: (\S+)',
      multiLine: true,
    ).allMatches(blocks.last.split('\n}').first))
      match[1]!: (
        args: _arguments(match[2] ?? ''),
        type: match[3]!,
      ),
  };
}

Map<String, String> _arguments(String list) => {
  for (final arg in RegExp(r'(\w+): ([\w\[\]!]+)').allMatches(list))
    arg[1]!: arg[2]!,
};

_Field _served(GraphQLObjectField<dynamic, dynamic> field) => (
  args: {for (final input in field.inputs) input.name: _name(input.type)},
  type: _name(field.type),
);

String _name(GraphQLType<dynamic, dynamic> type) => switch (type) {
  GraphQLNonNullableType(:final ofType) => '${_name(ofType)}!',
  GraphQLListType(:final ofType) => '[${_name(ofType)}]',
  GraphQLScalarType() => type.name!,
  _ => _stitched(type.name!),
};

String _stitched(String name) => name.startsWith('v2_') ? name : 'v2_$name';
