import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:graphql_schema2/graphql_schema2.dart';
import 'package:injectable/injectable.dart' show Environment;
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart' show Fake;
import 'package:test/test.dart';

import 'package:tentura_server/api/controllers/graphql/custom_types.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
// Brings the served query classes into the program for the driver below.
// ignore: unused_import
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart'
    show TenturaGraphQL;
import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/entity/constellation_activity.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/beacon_fact_card_repository_port.dart';
import 'package:tentura_server/domain/port/constellation_activity_port.dart';
import 'package:tentura_server/domain/port/saved_fact_repository_port.dart';
import 'package:tentura_server/domain/use_case/saved_fact_case.dart';
import 'package:tentura_server/env.dart';

import '../../../support/constellation_activity_bindings.dart';
import '../../../support/held_policy_objects.dart';

typedef _Call = ({
  String viewerId,
  String context,
  Set<String> beaconIds,
  ConstellationActivityWindow window,
});

final class _Port implements ConstellationActivityPort {
  final calls = <_Call>[];
  List<ConstellationActivityEvent> events = const [];
  Object? failure;

  @override
  Future<List<ConstellationActivityEvent>> activityOn({
    required String viewerId,
    required String context,
    required Set<String> beaconIds,
    required ConstellationActivityWindow window,
  }) async {
    calls.add((
      viewerId: viewerId,
      context: context,
      beaconIds: {...beaconIds},
      window: window,
    ));
    // ignore: only_throw_errors -- the failure is chosen by the test
    if (failure != null) throw failure!;
    return events;
  }
}

final class _FakeFacts extends Fake implements BeaconFactCardRepositoryPort {}

final class _FakeSaved extends Fake implements SavedFactRepositoryPort {
  @override
  Future<List<Map<String, Object?>>> search({
    required String userId,
    required List<String> words,
    required int limit,
    String? excludeBeaconId,
  }) async => const [];
}

const _document = r'''
query($ids: [String!]!, $replay: Boolean!) {
  constellationActivity(beaconIds: $ids, replay: $replay) {
    asOf
    events { personId beaconId slot }
  }
}
''';

/// The GraphQL spelling of [type], with list and non-null markers.
String _typeName(GraphQLType<dynamic, dynamic> type) => switch (type) {
  final GraphQLNonNullableType<dynamic, dynamic> t => '${_typeName(t.ofType)}!',
  final GraphQLListType<dynamic, dynamic> t => '[${_typeName(t.ofType)}]',
  _ => type.name!,
};

GraphQLObjectType _objectType(GraphQLType<dynamic, dynamic> type) =>
    switch (type) {
      final GraphQLNonNullableType<dynamic, dynamic> t => _objectType(t.ofType),
      final GraphQLListType<dynamic, dynamic> t => _objectType(t.ofType),
      _ => type as GraphQLObjectType,
    };

Map<String, String> _fieldTypes(GraphQLObjectType type) => {
  for (final field in type.fields) field.name: _typeName(field.type),
};

/// The `constellationActivity` query: what it asks the port, what it answers
/// and how often a viewer may run it.
void main() {
  late _Port port;
  late Object activityCase;
  late GraphQLObjectField<dynamic, dynamic> field;
  late TenturaGraphQL schema;

  setUp(() async {
    port = _Port();
    activityCase = await bindActivityCase(
      port: port,
      env: Env(environment: Environment.test, fieldActivityEnabled: true),
      logger: Logger('QueryConstellationActivityTest'),
    );
    field = await bindActivityQueryField(activityCase);
    schema = TenturaGraphQL(
      GraphQLSchema(
        queryType: GraphQLObjectType('Query', 'Query root')..fields.add(field),
      ),
      customTypes: customTypes,
    );
  });

  Future<Map<String, dynamic>> execute(
    String document, {
    Map<String, dynamic> variables = const {},
    String? sub = 'Uviewer',
  }) async =>
      await schema.parseAndExecute(
            document,
            variableValues: {...variables},
            globalVariables: {
              if (sub != null) kGlobalInputQueryJwt: JwtEntity(sub: sub),
            },
          )
          as Map<String, dynamic>;

  Future<Map<String, dynamic>> read({
    List<String> ids = const ['B1'],
    bool replay = false,
    String? sub = 'Uviewer',
  }) async {
    final data = await execute(
      _document,
      variables: {'ids': ids, 'replay': replay},
      sub: sub,
    );
    return data['constellationActivity'] as Map<String, dynamic>;
  }

  Future<void> readTimes(
    int count, {
    bool replay = false,
    String sub = 'Uviewer',
  }) async {
    for (var i = 0; i < count; i++) {
      await read(replay: replay, sub: sub);
    }
  }

  Future<void> expectRefused({
    bool replay = false,
    String sub = 'Uviewer',
  }) async {
    final before = port.calls.length;
    await expectLater(
      read(replay: replay, sub: sub),
      throwsA(isA<RateLimitedException>()),
    );
    expect(port.calls, hasLength(before), reason: 'the port must not be read');
  }

  group('schema', () {
    test('takes exactly a required id list and a required replay flag', () {
      expect(
        {
          for (final input in field.inputs) input.name: _typeName(input.type),
        },
        {'beaconIds': '[String!]!', 'replay': 'Boolean!'},
      );
    });

    test('answers with the server time and who, where and the slot only', () {
      expect(_typeName(field.type), 'ConstellationActivity!');
      final activity = _objectType(field.type);
      expect(_fieldTypes(activity), {
        'asOf': 'String!',
        'events': '[ConstellationActivityEvent!]!',
      });
      final event = _objectType(
        activity.fields.singleWhere((f) => f.name == 'events').type,
      );
      expect(_fieldTypes(event), {
        'personId': 'String!',
        'beaconId': 'String!',
        'slot': 'String!',
      });
    });

    test('a document without the ids or without the flag is an error and '
        'reads nothing', () async {
      for (final arguments in ['replay: false', 'beaconIds: ["B1"]']) {
        await expectLater(
          execute('{ constellationActivity($arguments) { asOf } }'),
          throwsA(isA<GraphQLException>()),
          reason: arguments,
        );
      }
      expect(port.calls, isEmpty);
    });
  });

  test(
    'switched off answers no events, reads nothing and counts no read',
    () async {
      final off = await bindActivityQueryField(
        await bindActivityCase(
          port: port,
          env: Env(environment: Environment.test),
          logger: Logger('QueryConstellationActivityTest'),
        ),
      );
      field = off;
      schema = TenturaGraphQL(
        GraphQLSchema(
          queryType: GraphQLObjectType('Query', 'Query root')..fields.add(off),
        ),
        customTypes: customTypes,
      );
      for (var i = 0; i <= kConstellationActivityLiveReads; i++) {
        expect((await read())['events'], isEmpty);
      }
      expect(port.calls, isEmpty);
    },
  );

  group('the read', () {
    test('without credentials is rejected before the port is read', () async {
      await expectLater(
        read(sub: null),
        throwsA(isA<UnauthorizedException>()),
      );
      expect(port.calls, isEmpty);
    });

    for (final (replay, window) in [
      (false, ConstellationActivityWindow.live),
      (true, ConstellationActivityWindow.replay),
    ]) {
      test('with replay $replay asks for the JWT viewer the ${window.name} '
          'window in the Field context', () async {
        await read(ids: ['B1', 'B2'], replay: replay, sub: 'Usomebody');

        final call = port.calls.single;
        expect(call.viewerId, 'Usomebody');
        expect(call.context, kConstellationContext);
        expect(call.beaconIds, {'B1', 'B2'});
        expect(call.window, window);
      });
    }

    test(
      'drops duplicates and blanks and passes the other ids as sent',
      () async {
        await read(ids: ['B1', '', 'B2', 'B1', '   ', ' B3 ']);

        expect(port.calls.single.beaconIds, {'B1', 'B2', ' B3 '});
      },
    );

    test('keeps the events and their order, own events too, with the slot as '
        'a UTC timestamp', () async {
      port.events = [
        ConstellationActivityEvent(
          personId: 'Uzed',
          beaconId: 'B2',
          slot: DateTime.utc(2026, 12, 27, 10, 0, 10),
        ),
        ConstellationActivityEvent(
          personId: 'Uviewer',
          beaconId: 'B1',
          slot: DateTime.utc(2026, 12, 27, 10),
        ),
        ConstellationActivityEvent(
          personId: 'Uzed',
          beaconId: 'B2',
          slot: DateTime.utc(2026, 12, 27, 10, 0, 20),
        ),
      ];

      final answer = await read(ids: ['B1', 'B2']);

      expect(answer['events'], [
        {
          'personId': 'Uzed',
          'beaconId': 'B2',
          'slot': '2026-12-27T10:00:10.000Z',
        },
        {
          'personId': 'Uviewer',
          'beaconId': 'B1',
          'slot': '2026-12-27T10:00:00.000Z',
        },
        {
          'personId': 'Uzed',
          'beaconId': 'B2',
          'slot': '2026-12-27T10:00:20.000Z',
        },
      ]);
    });

    test('says the current server time in UTC, also with no events', () async {
      for (final ids in [
        ['B1'],
        <String>[],
      ]) {
        final before = DateTime.timestamp();
        final answer = await read(ids: ids);
        final after = DateTime.timestamp();

        expect(answer['events'], isEmpty);
        final asOf = answer['asOf'] as String;
        expect(asOf, endsWith('Z'));
        final at = DateTime.parse(asOf);
        // The wire value may be cut to milliseconds.
        expect(
          at.isBefore(before.subtract(const Duration(milliseconds: 1))),
          isFalse,
          reason: '$asOf is before $before',
        );
        expect(at.isAfter(after), isFalse, reason: '$asOf is after $after');
      }
    });
  });

  group('the id cap', () {
    List<String> distinct(int count) => [
      for (var i = 0; i < count; i++) 'B$i',
    ];

    test('400 distinct ids reach the port, duplicates and blanks not '
        'counted', () async {
      await read(ids: [...distinct(400), 'B0', '', ' ']);

      expect(port.calls.single.beaconIds, distinct(400).toSet());
    });

    test('401 distinct ids are an argument error that reads nothing and '
        'uses no budget', () async {
      for (var i = 0; i < 12; i++) {
        await expectLater(
          read(ids: distinct(401), replay: i.isEven),
          throwsA(isA<ArgumentError>()),
        );
      }
      expect(port.calls, isEmpty);

      await readTimes(6);
      await readTimes(10, replay: true);
      expect(port.calls, hasLength(16));
    });
  });

  group('an empty id list', () {
    const empty = [
      <String>[],
      ['', '  '],
    ];

    test('reads nothing and uses no budget', () async {
      for (var i = 0; i < 12; i++) {
        for (final ids in empty) {
          for (final replay in [false, true]) {
            final answer = await read(ids: ids, replay: replay);
            expect(answer['events'], isEmpty);
          }
        }
      }
      expect(port.calls, isEmpty);

      await readTimes(6);
      await readTimes(10, replay: true);
      expect(port.calls, hasLength(16));
    });

    test('is still answered when both budgets are used up', () async {
      await readTimes(6);
      await readTimes(10, replay: true);
      await expectRefused();
      await expectRefused(replay: true);

      for (final ids in empty) {
        for (final replay in [false, true]) {
          final answer = await read(ids: ids, replay: replay);
          expect(answer['events'], isEmpty);
          expect(answer['asOf'], endsWith('Z'));
        }
      }
      expect(port.calls, hasLength(16));
    });
  });

  group('read budgets', () {
    test('the seventh live read is refused; replays and other viewers are '
        'not affected', () async {
      await readTimes(6);
      await expectRefused();

      await read(replay: true);
      await read(sub: 'Uother');
      expect(port.calls, hasLength(8));
    });

    test('the eleventh replay is refused; live reads and other viewers are '
        'not affected', () async {
      await readTimes(10, replay: true);
      await expectRefused(replay: true);

      await read();
      await read(replay: true, sub: 'Uother');
      expect(port.calls, hasLength(12));
    });

    test('every alias of one document is counted', () async {
      String alias(int i) =>
          'a$i: constellationActivity(beaconIds: ${jsonEncode(['B$i'])}, '
          'replay: false) { asOf }';
      final aliases = [for (var i = 0; i < 10; i++) alias(i)].join('\n');

      await expectLater(
        execute('{ $aliases }'),
        throwsA(isA<RateLimitedException>()),
      );
      expect(port.calls, hasLength(6));
    });

    test('a read whose port call fails is counted too', () async {
      port.failure = StateError('database down');
      for (var i = 0; i < 6; i++) {
        await expectLater(read(), throwsA(isA<StateError>()));
      }

      await expectRefused();
      expect(port.calls, hasLength(6));
    });

    for (final (replay, max, window, justBefore) in [
      (false, 6, const Duration(minutes: 1), const Duration(seconds: 59)),
      (true, 10, const Duration(hours: 1), const Duration(minutes: 59)),
    ]) {
      final kind = replay ? 'replay' : 'live';

      test('a $kind read stops counting when it is $window old', () async {
        final start = DateTime.utc(2026, 12, 27, 12, 34, 56, 700);
        var now = start;
        await withClock(Clock(() => now), () async {
          await readTimes(max, replay: replay);

          now = start.add(justBefore);
          await expectRefused(replay: replay);

          now = start.add(window);
          await read(replay: replay);
          expect(port.calls, hasLength(max + 1));
        });
      });

      test('the $kind window slides with each read', () async {
        final start = DateTime.utc(2026, 12, 27, 12, 34, 56, 700);
        var now = start;
        await withClock(Clock(() => now), () async {
          await read(replay: replay);
          now = start.add(window ~/ 2);
          await readTimes(max - 1, replay: replay);

          now = start.add(window);
          await read(replay: replay);
          await expectRefused(replay: replay);
        });
      });
    }

    test('the saved-fact search and the activity read share one limiter '
        'class', () async {
      final savedFacts = SavedFactCase(
        _FakeFacts(),
        _FakeSaved(),
        env: Env(environment: Environment.test, fieldActivityEnabled: true),
        logger: Logger('QueryConstellationActivityTest'),
      );
      // Use both, so that a limiter created on first use exists.
      await savedFacts.search(userId: 'Uviewer', query: 'ab');
      await read();
      await read(replay: true);

      final searchLimiter = heldPolicyObjects(savedFacts).single.runtimeType;
      expect(
        heldPolicyObjects(activityCase).map((held) => held.runtimeType),
        contains(searchLimiter),
      );
    });
  });
}
