import 'dart:io';

import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/schema.dart';

typedef SchemaField = ({Map<String, String> args, String type});

/// The committed SDL from which the client generates its operations, without
/// descriptions: those may hold anything, including text that looks like a
/// field. Hasura adds the `v2_` prefix to the V2 types it stitches.
String readClientSchema() => File('../client/lib/data/gql/schema.graphql')
    .readAsStringSync()
    .replaceAll(RegExp(r'^ *"""[\s\S]*?"""\n', multiLine: true), '');

/// The object and input types that [roots] use, by their stitched names.
Map<String, Map<String, SchemaField>> reachableTypes(
  Iterable<GraphQLObjectField<dynamic, dynamic>> roots,
) {
  final types = <String, Map<String, SchemaField>>{};
  void collect(GraphQLType<dynamic, dynamic> type) {
    switch (type) {
      case GraphQLNonNullableType(:final ofType):
        collect(ofType);
      case GraphQLListType(:final ofType):
        collect(ofType);
      case GraphQLObjectType(:final fields):
        if (types.containsKey(_stitched(type.name))) return;
        types[_stitched(type.name)] = {
          for (final field in fields) field.name: servedField(field),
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
            field.name: (args: const {}, type: _typeName(field.type)),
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
String schemaText(SchemaField field) {
  final names = field.args.keys.toList()..sort();
  return '(${names.map((name) => '$name: ${field.args[name]}').join(', ')})'
      ': ${field.type}';
}

/// The checked-in SDL indents every field by two spaces and its arguments, when
/// they take several lines, by four.
Map<String, SchemaField> committedFields(String sdl, String type) {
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
        args: schemaArguments(match[2] ?? ''),
        type: match[3]!,
      ),
  };
}

Map<String, String> schemaArguments(String list) => {
  for (final arg in RegExp(r'(\w+): ([\w\[\]!]+)').allMatches(list))
    arg[1]!: arg[2]!,
};

SchemaField servedField(GraphQLObjectField<dynamic, dynamic> field) => (
  args: {for (final input in field.inputs) input.name: _typeName(input.type)},
  type: _typeName(field.type),
);

String _typeName(GraphQLType<dynamic, dynamic> type) => switch (type) {
  GraphQLNonNullableType(:final ofType) => '${_typeName(ofType)}!',
  GraphQLListType(:final ofType) => '[${_typeName(ofType)}]',
  GraphQLScalarType() => type.name!,
  _ => _stitched(type.name!),
};

String _stitched(String name) => name.startsWith('v2_') ? name : 'v2_$name';
