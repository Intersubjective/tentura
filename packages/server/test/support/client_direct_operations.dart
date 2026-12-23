import 'dart:io';

import 'package:graphql_parser2/graphql_parser2.dart';
import 'package:graphql_schema2/graphql_schema2.dart';

/// The routing list of the client, relative to `packages/server`.
const kClientDirectOperationsPath =
    '../client/lib/data/service/remote_api_client/'
    'tentura_direct_operations.dart';

const kGenerateClientDirectOperations =
    'dart run tool/generate_client_direct_operations.dart';

/// Every operation the client sends, and the fragments they share.
final class ClientDocuments {
  const ClientDocuments(this.operations, this.fragments);

  /// Reads the `.graphql` documents under the client's `lib/`.
  factory ClientDocuments.read(Directory clientLib) {
    final operations = <String, OperationDefinitionContext>{};
    final fragments = <String, FragmentDefinitionContext>{};
    for (final file in clientLib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.graphql') ||
          file.path.endsWith('/schema.graphql')) {
        continue;
      }
      final parser = Parser(scan(file.readAsStringSync()));
      final document = parser.parseDocument();
      if (parser.errors.isNotEmpty) {
        throw FormatException('${file.path}: ${parser.errors}');
      }
      for (final definition in document.definitions) {
        if (definition is OperationDefinitionContext) {
          operations[definition.name!] = definition;
        } else if (definition is FragmentDefinitionContext) {
          fragments[definition.name!] = definition;
        }
      }
    }
    return ClientDocuments(operations, fragments);
  }

  final Map<String, OperationDefinitionContext> operations;
  final Map<String, FragmentDefinitionContext> fragments;

  /// The operations whose root fields are all among V2's [queries] or
  /// [mutations], sorted. Any other operation needs Hasura.
  List<String> direct({
    required List<GraphQLObjectField<dynamic, dynamic>> queries,
    required List<GraphQLObjectField<dynamic, dynamic>> mutations,
  }) {
    final served = {
      'query': {for (final field in queries) field.name},
      'mutation': {for (final field in mutations) field.name},
    };
    return [
      for (final MapEntry(:key, :value) in operations.entries)
        if (rootFields(value).every(
          (name) =>
              served[value.isMutation ? 'mutation' : 'query']!.contains(name),
        ))
          key,
    ]..sort();
  }

  /// The schema names of the fields [operation] selects at the top level.
  static List<String?> rootFields(OperationDefinitionContext operation) => [
    for (final selection in operation.selectionSet.selections)
      selection.field?.fieldName.alias?.name ?? selection.field?.fieldName.name,
  ];

  /// The text of [name] with the fragments it reaches, as the client sends it.
  String source(String name) {
    final reached = <String>{};
    final texts = <String>[];
    void add(String text) {
      texts.add(text);
      for (final spread in RegExp(r'\.\.\.\s*(\w+)').allMatches(text)) {
        final fragment = fragments[spread[1]];
        if (fragment != null && reached.add(spread[1]!)) {
          add(fragment.span!.text);
        }
      }
    }

    add(operations[name]!.span!.text);
    return texts.join('\n');
  }
}

/// The generated Dart library for [names].
String renderClientDirectOperations(List<String> names) =>
    '''
// GENERATED FILE, do not edit. Regenerate from packages/server with
// `$kGenerateClientDirectOperations`.

/// Client operations whose root fields are all served by Tentura V2.
const tenturaDirectOperationNames = {
${names.map((name) => "  '$name',").join('\n')}
};
''';
