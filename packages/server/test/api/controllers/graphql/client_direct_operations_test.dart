@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:graphql_parser2/graphql_parser2.dart'
    show OperationDefinitionContext, TypeContext, VariableDefinitionContext;
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/_mutations_all.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/domain/exception.dart';

import '../../../support/client_direct_operations.dart';
import '../../../support/offline_pg_notifications.dart';
import '../../../support/retired_graphql.dart';
import '../../../support/smoke_env.dart';
import '../../../support/test_di.dart';

/// The client sends an operation straight to V2 when V2 serves all its root
/// fields. These tests keep the generated list current and prove that V2 on
/// its own, without Hasura in front, takes every document on it.
void main() {
  final documents = ClientDocuments.read(Directory('../client/lib'));
  late List<GraphQLObjectField<dynamic, dynamic>> queries;
  late List<GraphQLObjectField<dynamic, dynamic>> mutations;
  late List<String> direct;

  setUpAll(() async {
    registerOfflinePgNotifications();
    await configureTestDependencies(smokeTestEnv());
    queries = queriesAll;
    mutations = mutationsAll;
    direct = documents.direct(queries: queries, mutations: mutations);
  });
  tearDownAll(() async {
    await getIt.reset();
    getIt.skipDoubleRegistration = false;
  });

  test(
    'Tag-free V2 schema routes current documents directly without retired roots or arguments',
    () {
      // Compare the actual artifact with routes derived from the live schema.
      // A retired root would silently fall out of `direct`, so inspect *all*
      // documents, not only the ones still classified as V2.
      expect(
        File(kClientDirectOperationsPath).readAsStringSync(),
        renderClientDirectOperations(direct),
      );
      final stale = <String>[];
      final routed = <String>{};
      for (final MapEntry(key: name, value: operation)
          in documents.operations.entries) {
        for (final selection in operation.selectionSet.selections) {
          final field = selection.field;
          if (field == null) continue;
          final root = field.fieldName.alias?.name ?? field.fieldName.name!;
          if (retiredQueries.contains(root) ||
              retiredMutations.contains(root)) {
            stale.add('$name: $root');
          }
          if (direct.contains(name)) routed.add(root);
          final retired = requestWrites.contains(root)
              ? categories
              : retiredArguments[root];
          if (retired == null) continue;
          for (final arg in field.arguments.where(
            (arg) => retired.contains(arg.name),
          )) {
            stale.add('$name: $root(${arg.name})');
          }
        }
      }
      expect(
        routed,
        containsAll([
          'invitePromptStates',
          'inviteSeedPromptState',
          'inviteSeedPromptAnswer',
          'inviteSeedPromptSkip',
          'personFriendContextBatch',
          'forwardCandidateContext',
          'beaconHierarchyCapabilities',
          'beaconForward',
        ]),
      );
      expect(stale, isEmpty);
    },
  );

  test('the generated client list is current', () {
    expect(
      File(kClientDirectOperationsPath).readAsStringSync(),
      renderClientDirectOperations(direct),
      reason: 'run `$kGenerateClientDirectOperations` in packages/server',
    );
  });

  test(
    'V2 executes every direct document and returns what it selects',
    () async {
      final received = <String>[];
      GraphQLObjectType stub(
        String name,
        List<GraphQLObjectField<dynamic, dynamic>> fields,
      ) => GraphQLObjectType(name, null)
        ..fields.addAll([
          for (final field in fields)
            GraphQLObjectField<dynamic, dynamic>(
              field.name,
              field.type,
              arguments: field.inputs,
              resolve: (_, _) {
                received.add(field.name);
                return _sample(field.type);
              },
            ),
        ]);
      final schema = TenturaGraphQL(
        GraphQLSchema(
          queryType: stub('Query', queries),
          mutationType: stub('Mutation', mutations),
        ),
        customTypes: customTypes,
      );

      final failures = <String>[];
      for (final name in direct) {
        final operation = documents.operations[name]!;
        final variables = _variableTypes(operation);
        // Ferry leaves an unset variable out; a caller may also send null.
        for (final values in [
          variables.map((key, type) => MapEntry(key, _wireValue(type))),
          {
            for (final MapEntry(:key, :value) in variables.entries)
              if (!value.isNullable) key: _wireValue(value),
          },
          variables.map(
            (key, type) =>
                MapEntry(key, type.isNullable ? null : _wireValue(type)),
          ),
        ]) {
          received.clear();
          try {
            final answer = await schema.parseAndExecute(
              documents.source(name),
              operationName: name,
              variableValues:
                  jsonDecode(jsonEncode(values)) as Map<String, dynamic>,
            );
            jsonEncode(answer);
            expect(received, ClientDocuments.rootFields(operation));
          } on Object catch (error) {
            failures.add('$name $values: ${_describe(error)}');
          }
        }
      }
      expect(failures, isEmpty);
    },
  );

  test('V2 refuses an anonymous caller with a coded GraphQL error', () async {
    final controller = GraphqlController(getIt());
    final codes = <String, Object?>{};
    for (final name in direct) {
      final response = await controller.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/api/v2/graphql'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'operationName': name,
            'query': documents.source(name),
            'variables': _variableTypes(
              documents.operations[name]!,
            ).map((key, type) => MapEntry(key, _wireValue(type))),
          }),
        ),
      );
      expect(response.statusCode, 200, reason: name);
      final body = jsonDecode(await response.readAsString()) as Map;
      final error = (body['errors'] as List?)?.first as Map?;
      codes[name] = (error?['extensions'] as Map?)?['code'];
    }
    // Some check their input first, so the code differs, never its place.
    expect(codes.values, everyElement(isA<String>()), reason: '$codes');
    final unauthorized = '${const UnauthorizedException().code.codeNumber}';
    for (final name in const [
      'BeaconLobbyAccess',
      'ForwardUpdate',
      'PersonTags',
      'PostSummary',
      'RoomBatonRespond',
      'RoomNowLineUpdate',
    ]) {
      expect(codes, containsPair(name, unauthorized));
    }
  });
}

Map<String, TypeContext> _variableTypes(OperationDefinitionContext operation) =>
    {
      for (final definition
          in operation.variableDefinitions?.variableDefinitions ??
              const <VariableDefinitionContext>[])
        definition.variable.name: definition.type,
    };

String _describe(Object error) => error is GraphQLException
    ? error.errors.map((e) => e.message).join('; ')
    : '$error';

/// A JSON value the client could send for a variable of [type].
Object? _wireValue(TypeContext type) {
  final list = type.listType;
  if (list != null) return [_wireValue(list.innerType)];
  final name = type.typeName!.name!;
  return _scalars[name] ??
      _inputValue(resolveStitchedV2Type(name, customTypes)!);
}

Object? _inputValue(GraphQLType<dynamic, dynamic> type) => switch (type) {
  GraphQLNonNullableType(:final ofType) => _inputValue(ofType),
  GraphQLListType(:final ofType) => [_inputValue(ofType)],
  GraphQLInputObjectType(:final inputFields) => {
    for (final field in inputFields) field.name: _inputValue(field.type),
  },
  GraphQLEnumType(:final values) => values.first.name,
  _ => _scalars[type.name] ?? const <String, Object?>{},
};

/// A resolver result that fits [type], cut off where a type nests itself.
Object? _sample(GraphQLType<dynamic, dynamic> type, [int depth = 0]) =>
    switch (type) {
      GraphQLNonNullableType(:final ofType) => _sample(ofType, depth),
      GraphQLListType(:final ofType) =>
        depth > 6 ? const <Object?>[] : [_sample(ofType, depth + 1)],
      GraphQLObjectType(:final fields) =>
        depth > 8
            ? null
            : {
                for (final field in fields)
                  field.name: _sample(field.type, depth + 1),
              },
      GraphQLEnumType(:final values) => values.first.value,
      _ when type.name == 'Date' => DateTime.utc(2026),
      _ => _scalars[type.name],
    };

/// `String` has the length that id arguments require.
const _scalars = <String, Object>{
  'String': 'U123456789abc',
  'ID': 'U123456789abc',
  'Int': 1,
  'Float': 1.5,
  'Boolean': true,
  'Date': '2026-01-01T00:00:00.000Z',
};
