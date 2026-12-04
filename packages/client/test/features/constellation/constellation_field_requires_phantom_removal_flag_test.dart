@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/constellation/data/gql/_g/constellation_field_fetch.data.gql.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/gql_codegen_freshness.dart';
import '../../support/remote_wire_harness.dart';

const _viewerId = 'Uviewer000001';
const _phantomId = 'PH000000000012';
const _unmarkedId = 'PH000000000013';
const _operation = 'ConstellationFieldFetch';

void main() {
  test(
    'the Field schema and generated response require a Boolean removal flag',
    () {
      final schema = File('lib/data/gql/schema.graphql');
      expect(
        findStaleGqlCodegen(
          gqlDir: Directory('lib/features/constellation/data/gql'),
          schema: schema,
          documents: const ['constellation_field_fetch'],
        ),
        isEmpty,
      );
      final phantom = parseString(schema.readAsStringSync()).definitions
          .whereType<ObjectTypeDefinitionNode>()
          .singleWhere((type) => type.name.value == 'v2_ConstellationPhantom');
      final flag = phantom.fields.singleWhere(
        (field) => field.name.value == 'removalRequested',
      );

      final generatedType = _returnType((row) => row.removalRequested);
      expect(
        (schemaType: printNode(flag.type), generatedType: generatedType),
        (schemaType: 'Boolean!', generatedType: bool),
      );
    },
  );

  test(
    'a Field refresh reports a null removal flag and keeps the previous mark',
    () => _expectInvalidRefresh({'removalRequested': null}),
  );

  test(
    'a Field refresh reports a missing removal flag and keeps the previous mark',
    () => _expectInvalidRefresh({}),
  );
}

// Infer the generated getter's declared type without requiring the new type
// at compile time.
Type _returnType<T>(
  T Function(GConstellationFieldFetchData_constellationField_phantoms) _,
) => T;

Future<void> _expectInvalidRefresh(Map<String, Object?> flag) async {
  final now = DateTime.utc(2026, 11, 30);
  Map<String, dynamic> response(Map<String, Object?> removalFlag) =>
      constellationFieldWire(
        now: now,
        viewerId: _viewerId,
        phantoms: [
          constellationPhantomWire(_phantomId, 'Mira', now: now)
            ..remove('removalRequested')
            ..addAll(removalFlag),
          constellationPhantomWire(_unmarkedId, 'Nadia', now: now),
        ],
      );

  final responses = {
    _operation: response({'removalRequested': true}),
  };
  final sent = <WireSent>[];
  await withRemoteWire(responses, sent, (remote) async {
    final store = ConstellationStoreFixture(
      ConstellationRepository(remote),
      accountId: _viewerId,
      now: () => now,
    ).store;
    final lease = store.lease();
    final publishedMarks = <bool>[];
    final subscription = store.changes.listen((state) {
      final field = state.field;
      if (field == null) return;
      for (final phantom in field.phantoms) {
        if (phantom.id == _phantomId) {
          publishedMarks.add(phantom.removalRequested);
        }
      }
    });
    try {
      Map<String, bool> currentMarks() => {
        if (store.current.field case final field?)
          for (final phantom in field.phantoms)
            phantom.id: phantom.removalRequested,
      };

      const expectedMarks = {_phantomId: true, _unmarkedId: false};
      await store.requestRefresh(ConstellationRefreshReason.load);
      expect(currentMarks(), expectedMarks);

      responses[_operation] = response(flag);
      final error = await store
          .requestRefresh(ConstellationRefreshReason.load)
          .then<Object?>((_) => null, onError: (Object error) => error);

      expect(sent.map((request) => request.operationName), [
        _operation,
        _operation,
      ]);
      expect(
        currentMarks(),
        expectedMarks,
        reason: 'Keep the last valid Field',
      );
      expect(publishedMarks, allOf(isNotEmpty, everyElement(isTrue)));
      expect(
        error,
        allOf(isNotNull, isNot(isA<RequestTimeoutException>())),
        reason: 'The Field load must surface the failure from the response',
      );
    } finally {
      await subscription.cancel();
      lease.dispose();
    }
  });
}
