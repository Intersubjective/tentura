import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/data/service/remote_api_client/build_client.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/use_case/field_dashboard_case.dart';
import 'package:tentura/features/constellation/ui/bloc/field_dashboard_cubit.dart';

import '../../../support/statement_app_harness.dart';
import 'dashboard_fixture.dart';

typedef WireRow = Map<String, Object?>;

/// Keep the request callback signature when stored in the peer's Object? map.
/// Otherwise the peer can select its account-only String overload instead.
typedef DashboardAnswer = FutureOr<WireRow> Function(PeerRequest);

extension DashboardAnswers on StatementPeer {
  void answer(String field, DashboardAnswer handler) {
    surroundings[field] = handler;
  }
}

WireRow dashboardEvent(
  String id, {
  String type = 'newRequest',
  String? title,
  String at = '2020-03-01T04:05:06.123456Z',
}) => {
  '__typename': 'v2_ConstellationFieldEvent',
  'key': type == 'newRequest'
      ? '$id:newRequest'
      : '$id:$type:${DateTime.parse(at).microsecondsSinceEpoch}',
  'type': type,
  'beaconId': id,
  'title': title ?? 'Собрать яблоки $id',
  'occurredAt': at,
  'authorId': alex.id,
  'authorName': alex.displayName,
  'authorImage': null,
};

const selection = 'scope:7+/opaque';

WireRow snapshot(
  List<WireRow> events, {
  List<String> badges = const [],
  int? total,
  int? open,
  String? continuation,
  String scope = selection,
}) => {
  '__typename': 'v2_DashboardEventSnapshot',
  'events': events,
  'totalUnread': total ?? events.length,
  'openNew': open ?? events.where((e) => e['type'] == 'newRequest').length,
  'unreadRequestIds': badges,
  'selection': scope,
  'continuation': continuation,
};

WireRow readResult(String receipt, int revision) => {
  '__typename': 'v2_DashboardReadResult',
  'receipt': receipt,
  'revision': revision,
};

Object? argument(PeerRequest request, String name) {
  final node = request.field.arguments.where((a) => a.name.value == name);
  return switch (node.firstOrNull?.value) {
    VariableNode(:final name) => request.variables[name.value],
    StringValueNode(:final value) => value,
    _ => null,
  };
}

/// Record actual requests before StatementPeer projects the GraphQL answer.
/// Operation names, aliases and variable names are up to the client.
class DashboardTraffic {
  DashboardTraffic(StatementApp app) {
    final previous = app.peer.intercept;
    app.peer.intercept = (request) async {
      if (request.url.path.endsWith('/graphql') && request.body.isNotEmpty) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final doc = parseString(body['query'] as String);
        final op = doc.definitions
            .whereType<OperationDefinitionNode>()
            .singleWhere(
              (op) => op.name?.value == body['operationName'],
            );
        for (final field in op.selectionSet.selections.whereType<FieldNode>()) {
          if (!field.name.value.startsWith('dashboard')) continue;
          final call = (
            account: (request.headers['authorization'] ?? '').replaceFirst(
              'Bearer token-',
              '',
            ),
            field: field,
            variables:
                (body['variables'] as Map<String, dynamic>?) ??
                const <String, dynamic>{},
          );
          calls.add(call);
          if (op.type == OperationType.mutation) writes.add(call);
          routes.add((request.url.path, op.name?.value));
        }
      }
      return previous?.call(request);
    };
  }

  final calls = <PeerRequest>[];
  final writes = <PeerRequest>[];
  final routes = <(String, String?)>[];

  void expectDirect({required String viewer}) {
    expect(calls.map((c) => c.field.name.value), contains('dashboardEvents'));
    expect(calls.map((c) => c.account), everyElement(viewer));
    for (final (path, operation) in routes) {
      expect(path, '/api/v2/graphql', reason: operation);
      expect(isTenturaDirectOperation(operation), isTrue, reason: operation);
    }
  }

  void expectCommands(List<String> names) {
    expect(writes.map((c) => c.field.name.value), names);
    final ids = writes.map((c) => argument(c, 'operationId')).toList();
    expect(
      ids,
      everyElement(
        isA<String>().having((s) => s.trim(), 'nonblank', isNotEmpty),
      ),
    );
    expect(ids.toSet(), hasLength(names.length));
  }
}

/// Use the same injected case and viewer session as the Field route. Give
/// both Drift and Ferry time to finish, including refreshes outside `ready`.
Future<void> withDashboard(
  StatementApp app,
  Future<void> Function(FieldDashboardCubit cubit) check, {
  String? viewer,
  ConstellationField? field,
  void Function(FieldDashboard)? observe,
}) async {
  final cubit = FieldDashboardCubit(
    dashboardCase: GetIt.I<FieldDashboardCase>(),
    viewerId: viewer ?? accountA.id,
    initial: field ?? dashboardField(requests: [dashboardRequest('orchard')]),
    now: () => dashboardMonday,
  );
  final subscription = observe == null ? null : cubit.stream.listen(observe);
  try {
    await app.settle();
    await check(cubit);
  } finally {
    unawaited(subscription?.cancel());
    await cubit.close();
  }
}
