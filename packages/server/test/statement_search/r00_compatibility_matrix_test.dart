@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:graphql_parser2/graphql_parser2.dart'
    show TypeContext, VariableDefinitionContext;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/mutation/_mutations_all.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';

import '../support/client_direct_operations.dart';
import '../support/offline_pg_notifications.dart';
import '../support/smoke_env.dart';
import '../support/test_di.dart';
import 'optional_input_contract.dart';

// Each operation is anchored to the retained domain producer inventoried by
// A01, not to an arbitrary row that happens to have the expected owner.
const _producer = {
  'beaconCreate': 'beacon',
  'beaconUpdate': 'beacon',
  'beaconUpdateDraft': 'beacon',
  'beaconBudFromPost': 'post_bud',
  'beaconChildCreate': 'beacon_child_create',
  'beaconOfferHelp': 'help_offer',
  'beaconForward': 'forward',
  'beaconForwardUpdate': 'forward',
  'closureSaveAcknowledgements': 'closure',
  'phantomCreate': 'phantom',
  'phantomCreateBatch': 'phantom',
  'phantomCapabilityLabelsSet': 'phantom',
  'seedRoutingAttestation': 'invite_seed_attestation',
  'inviteSeedPromptAnswer': 'invite_seed_attestation',
  'tentura_request_draft': 'beacon',
  'tentura_request_edit': 'beacon',
  'tentura_request_create_child': 'beacon_child_create',
  'tentura_post_create_request': 'post_bud',
  'tentura_share_update': 'forward',
  'tentura_people_add': 'phantom',
  'tentura_person_update': 'phantom',
  'tentura_seed_routing_attestation': 'invite_seed_attestation',
  'tentura_invite_seed_prompt_answer': 'invite_seed_attestation',
};
const _previouslyRejected = {
  'closureSaveAcknowledgements',
  'phantomCapabilityLabelsSet',
  'inviteSeedPromptAnswer',
  'seedRoutingAttestation',
  'tentura_invite_seed_prompt_answer',
  'tentura_seed_routing_attestation',
};

String _type(GraphQLType<dynamic, dynamic> type) => switch (type) {
  GraphQLNonNullableType(:final ofType) => '${_type(ofType)}!',
  GraphQLListType(:final ofType) => '[${_type(ofType)}]',
  GraphQLScalarType() => type.name!,
  _ => type.name!.startsWith('v2_') ? type.name! : 'v2_${type.name}',
};

Map<String, bool> _graphqlFlags() {
  final baseline = File(
    'test/api/controllers/graphql/v2_schema_baseline.txt',
  ).readAsLinesSync();
  final flags = <String, bool>{};
  for (final name in _producer.keys.where(
    (name) => !name.startsWith('tentura_'),
  )) {
    final field = mutationsAll.singleWhere((field) => field.name == name);
    final legacy = baseline.singleWhere(
      (line) => line.startsWith('mutation_root.$name('),
    );
    final args = {for (final arg in field.inputs) arg.name: _type(arg.type)};
    for (final arg in legacy.split('(').last.split(')').first.split(', ')) {
      final pair = arg.split(': ');
      expect(args[pair.first], pair.last, reason: '$name.${pair.first}');
    }
    expect(_type(field.type), legacy.split('): ').last, reason: name);
    for (final input in args.keys.where(capabilityNames.contains)) {
      flags['$name.$input'] = args[input]!.endsWith('!');
    }
    for (final input in field.inputs.where(
      (i) => i.name == 'rows' || i.name == 'recipientReasons',
    )) {
      var type = input.type;
      while (type is GraphQLNonNullableType || type is GraphQLListType) {
        type = type is GraphQLListType
            ? type.ofType
            : (type as GraphQLNonNullableType).ofType;
      }
      final prefix = '${_type(type)}.';
      final nested = (type as GraphQLInputObjectType).inputFields;
      for (final line in baseline.where((line) => line.startsWith(prefix))) {
        final pair = line.substring(prefix.length).split('(): ');
        expect(
          _type(nested.singleWhere((i) => i.name == pair.first).type),
          pair.last,
          reason: line,
        );
      }
      for (final item in nested.where(
        (i) => capabilityNames.contains(i.name),
      )) {
        flags['$name.${input.name}.${item.name}'] = _type(
          item.type,
        ).endsWith('!');
      }
    }
  }
  return flags;
}

Future<Set<String>> _validateDocuments(String path) async {
  final docs = ClientDocuments.read(Directory(path));
  final received = <String>[];
  final schema = TenturaGraphQL(
    GraphQLSchema(
      queryType: GraphQLObjectType('Query', null)..fields.addAll(queriesAll),
      mutationType: GraphQLObjectType('Mutation', null)
        ..fields.addAll([
          for (final field in mutationsAll)
            GraphQLObjectField<dynamic, dynamic>(
              field.name,
              field.type,
              arguments: field.inputs,
              resolve: (_, _) {
                received.add(field.name);
                return _sample(field.type);
              },
            ),
        ]),
    ),
    customTypes: customTypes,
  );
  final seen = <String>{};
  for (final entry in docs.operations.entries) {
    final operation = entry.value;
    final roots = ClientDocuments.rootFields(operation);
    if (!operation.isMutation || !roots.any(_producer.containsKey)) continue;
    final values = {
      for (final v
          in operation.variableDefinitions?.variableDefinitions ??
              const <VariableDefinitionContext>[])
        v.variable.name: _wireValue(v.type),
    };
    received.clear();
    final response = await schema.parseAndExecute(
      docs.source(entry.key),
      operationName: entry.key,
      variableValues: jsonDecode(jsonEncode(values)) as Map<String, dynamic>,
    );
    expect(
      jsonEncode(response),
      isNot(contains('"errors":')),
      reason: entry.key,
    );
    expect(received, roots, reason: entry.key);
    seen.addAll(received);
  }
  return seen;
}

void main() {
  setUpAll(() async {
    registerOfflinePgNotifications();
    await configureTestDependencies(smokeTestEnv());
  });
  tearDownAll(() async {
    await getIt.reset();
    getIt.skipDoubleRegistration = false;
  });
  test(
    'the compatibility matrix covers the served inputs and preserves shipped client operations and producer ownership',
    () async {
      final current = await _validateDocuments('../client/lib');
      // Replay shipped documents retired from the app against the same schema.
      final retired = await _validateDocuments(
        'test/statement_search/legacy_client',
      );
      expect(retired, {
        'closureSaveAcknowledgements',
        'phantomCapabilityLabelsSet',
        'seedRoutingAttestation',
      });
      expect(current.intersection(retired), isEmpty);
      expect(
        {...current, ...retired},
        containsAll(_producer.keys.where((op) => !op.startsWith('tentura_'))),
      );
      final snapshot =
          jsonDecode(File('$plans/mcp-legacy-schemas.json').readAsStringSync())
              as Row;
      final previous =
          jsonDecode(
                File(
                  'test/statement_search/previous_tool_contract.json',
                ).readAsStringSync(),
              )
              as Row;
      expect(
        toolFlags((snapshot['tools']! as Row).cast<String, Row>()),
        isEmpty,
      );
      final flags = {
        ..._graphqlFlags(),
        ...toolFlags(
          (previous['schemas']! as Row).cast<String, Row>(),
          historical: true,
        ),
      };
      final inventory = rows('$plans/statement-search/inventory.json');
      final owners = <String, String>{};
      for (final entry in _producer.entries) {
        final path =
            'packages/server/lib/domain/use_case/${entry.value}_case.dart';
        final owner =
            ['phantom', 'invite_seed_attestation'].contains(entry.value)
            ? 'X03'
            : 'X02';
        expect(
          inventory.any((row) => row['path'] == path && row['owner'] == owner),
          isTrue,
          reason: path,
        );
        owners[entry.key] = owner;
      }
      // phantomCreate currently has no capability argument. It must remain
      // possible to send the shipped payload when this optional field is added.
      final expected = {...flags, 'phantomCreate.capabilities': false};
      bool valid(List<Row> matrix) {
        if (matrix.length != expected.length ||
            matrix.map(key).toSet().length != expected.length) {
          return false;
        }
        for (final row in matrix) {
          final op = row['operation'];
          if (!expected.containsKey(key(row)) ||
              row['required'] != expected[key(row)] ||
              row['workedBefore'] != !_previouslyRejected.contains(op) ||
              row['owner'] != owners[op] ||
              !{'X02', 'X03'}.contains(row['owner'])) {
            return false;
          }
          for (final mode in ['omitted', 'null', 'empty', 'populated']) {
            final result = row[mode];
            if (result is! String || result.trim().isEmpty) return false;
          }
        }
        return true;
      }

      expect(
        File(matrixPath).existsSync(),
        isTrue,
        reason:
            'No checked-in compatibility matrix covering ${expected.keys.join(', ')}',
      );
      final matrix = rows(matrixPath);
      expect(
        valid(matrix),
        isTrue,
        reason: 'Expected schema flags $expected and producer owners $owners',
      );
      expect(flags, expected);
      expect(flags.values, everyElement(isFalse));
      // Private labels and invitation seeding still support real writes. Check
      // their documented effects separately from the transport replay.
      final app = matrix.where(
        (r) => !(r['operation']! as String).startsWith('tentura_'),
      );
      for (final row in matrix.where((r) => !app.contains(r))) {
        final removed = retiredSeedTools.contains(row['operation']);
        for (final mode in ['null', 'empty', 'populated']) {
          expect(
            row[mode],
            removed ? 'Unknown tool.' : 'Rejected; no writes.',
            reason: key(row),
          );
        }
        expect(row['omitted'], switch (row['operation']) {
          'tentura_people_add' => 'Create without labels.',
          'tentura_person_update' => 'Keep labels.',
          'tentura_share_update' => 'Update the note only.',
          'tentura_request_draft' =>
            "Store needs '' and primary NULL on creation; preserve stored categories on edit.",
          'tentura_request_edit' => 'Preserve stored categories.',
          'tentura_request_create_child' ||
          'tentura_post_create_request' => "Store needs '' and primary NULL.",
          _ => 'Unknown tool.',
        }, reason: key(row));
      }
      for (final row in app.where((r) => r['owner'] == 'X03')) {
        final effects = switch (row['operation']) {
          'phantomCreate' || 'phantomCreateBatch' => [
            'Create without labels.',
            'Create without labels.',
            'Store private labels on the new person.',
          ],
          'phantomCapabilityLabelsSet' => [
            'Keep labels.',
            'Clear labels.',
            'Replace labels.',
          ],
          'inviteSeedPromptAnswer' => [
            'Mark answered; keep attestation.',
            'Mark answered; withdraw attestation.',
            'Mark answered; replace attestation.',
          ],
          _ => [
            'Keep prompt state; keep attestation.',
            'Keep prompt state; withdraw attestation.',
            'Keep prompt state; replace attestation.',
          ],
        };
        expect(
          [row['omitted'], row['empty'], row['populated']],
          effects,
          reason: key(row),
        );
      }
      // A nonempty description isn't enough: stale instructions to replace
      // or clear stored categories would mislead callers of optional inputs.
      final inert = RegExp(
        r'ignor|inert|no[- ]?op|no effect|unchanged|discard|not stored|no change|preserv|without (adding|saving|storing)|leav.*alone|no writes?|unused|no impact|does not (write|change|store)',
        caseSensitive: false,
      );
      expect(
        [
          for (final row in app.where((r) => r['owner'] == 'X02'))
            for (final mode in ['omitted', 'empty', 'populated'])
              if (!inert.hasMatch(row[mode]! as String))
                '${key(row)} $mode: ${row[mode]}',
        ],
        isEmpty,
        reason:
            'Request category inputs must be documented as accepted and ignored within the published types',
      );
      for (final row in matrix) {
        final rest = matrix.where((item) => item != row).toList();
        expect(valid(rest), isFalse);
        for (final change in <Row>[
          {'operation': 'unknown'},
          {'input': 'unknown'},
          {'required': row['required'] != true},
          {'workedBefore': row['workedBefore'] != true},
          {'owner': null},
          {'owner': 'A01'},
          {'owner': row['owner'] == 'X02' ? 'X03' : 'X02'},
          for (final mode in ['omitted', 'null', 'empty', 'populated'])
            {mode: ''},
        ]) {
          expect(
            valid([
              ...rest,
              {...row, ...change},
            ]),
            isFalse,
            reason: '${key(row)} $change',
          );
        }
      }
    },
  );
}

// Match the scalar and sample-value conventions of client_direct_operations_test.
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
