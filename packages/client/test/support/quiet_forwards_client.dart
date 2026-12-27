// The quiet-forwards operations as the interface will meet them: whatever the
// production DI graph registers for them, over the real Ferry link chain, with
// only HTTP answered by [QuietPeer]. The names on the wire come from
// QuietWire, shared with the server tests; the Dart members are named in
// [QuietClient] alone.

// The operations are found and called dynamically: see [QuietClient].
// ignore_for_file: avoid_dynamic_calls

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/domain/entity/beacon_kind.dart';

import 'quiet_forwards_contract.dart';
import 'statement_app_harness.dart' show StatementApp;

/// One request about quiet forwards as the server receives it.
typedef QuietAsked = ({
  String path,
  String operation,
  Map<String, Object?> arguments,
  String? authorization,
});

/// Answers the quiet-forwards operations over HTTP, and only those.
class QuietPeer {
  QuietPeer(StatementApp app) {
    app.peer.intercept = _respond;
  }

  /// The rows of [QuietWire.read], as the server words them.
  List<Map<String, Object?>> offers = const [];
  List<Map<String, Object?>> quiets = const [];

  /// What the mutations answer.
  bool applied = true;
  Map<String, Object?>? quiet;
  String? changeId = 'change-1';

  /// When set, every operation is refused with this server error code.
  int? refusal;

  final asked = <QuietAsked>[];

  static Map<String, Object?> offerRow(String id, String sender, int kind) => {
    '__typename': 'QuietForwardOffer',
    QuietWire.offerId: id,
    QuietWire.senderId: sender,
    QuietWire.kind: kind,
  };

  static Map<String, Object?> quietRow(
    String sender,
    int? kind,
    String source,
    String? endsAt,
  ) => {
    '__typename': 'QuietForwardQuiet',
    QuietWire.senderId: sender,
    QuietWire.kind: kind,
    QuietWire.source: source,
    QuietWire.endsAt: endsAt,
  };

  http.Response? _respond(http.Request request) {
    if (!request.url.path.endsWith('/graphql') || request.body.isEmpty) {
      return null;
    }
    final payload = jsonDecode(request.body) as Map<String, dynamic>;
    final variables =
        (payload['variables'] as Map<String, dynamic>?) ?? const {};
    final operation = parseString(payload['query'] as String).definitions
        .whereType<OperationDefinitionNode>()
        .singleWhere((o) => o.name?.value == payload['operationName']);
    final field = operation.selectionSet.selections
        .whereType<FieldNode>()
        .where((f) => QuietWire.all.any((c) => c.operation == f.name.value))
        .firstOrNull;
    if (field == null) return null;
    asked.add((
      path: request.url.path,
      operation: field.name.value,
      arguments: {
        for (final argument in field.arguments)
          argument.name.value: switch (argument.value) {
            VariableNode(:final name) => variables[name.value],
            StringValueNode(:final value) => value,
            final other => '$other',
          },
      },
      authorization: request.headers.entries
          .where((h) => h.key.toLowerCase() == 'authorization')
          .map((h) => h.value)
          .firstOrNull,
    ));
    return http.Response(
      jsonEncode(
        refusal == null
            ? {
                'data': {
                  '__typename': operation.type == OperationType.query
                      ? 'Query'
                      : 'Mutation',
                  (field.alias ?? field.name).value: {
                    '__typename': 'QuietForwards',
                    if (field.name.value == QuietWire.read.operation) ...{
                      QuietWire.offers: offers,
                      QuietWire.quiets: quiets,
                    } else ...{
                      QuietWire.applied: applied,
                      QuietWire.quiet: quiet,
                      QuietWire.changeId: changeId,
                    },
                  },
                },
              }
            : {
                'data': null,
                'errors': [
                  {
                    'message': 'error $refusal',
                    'extensions': {'code': '$refusal'},
                  },
                ],
              },
      ),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
}

typedef KnownOffer = ({String id, String sender, BeaconKind kind});

/// `source` is one of the names in [QuietWire]. A manual quiet is listed for
/// each kind.
typedef KnownQuiet = ({
  String sender,
  BeaconKind kind,
  String source,
  DateTime? endsAt,
});

/// What the client's shared repository offers for quiet forwards.
///
/// The one place that names its Dart members, which mirror the server's
/// `QuietForwardsPort`:
///
/// * `fetchQuietForwards()`: `offers` (`id`, `senderId`, `kind`) and `quiets`
///   (`senderId`, `kind`, null for both; `source`; `endsAt`)
/// * `acceptOffer(offerId:)`: the quiet, or null when no longer open
/// * `declineOffer(offerId:)`: false when no longer open
/// * `quietSender(senderId:)`: the identity to undo, or null
/// * `undoQuietSender(changeId:)`: false when nothing was undone
/// * `showAsUsual(senderId:)`
/// * `changes`: a stream that fires when the viewer should read again
///
/// It is looked up in the production DI graph by these members, not imported,
/// so the suites compile (and fail on the missing behaviour) before it exists.
/// A repository that calls them something else is adapted here only.
class QuietClient {
  QuietClient() : _it = _registered();

  final dynamic _it;

  static final _members = <Object? Function(dynamic)>[
    (it) => it.fetchQuietForwards,
    (it) => it.acceptOffer,
    (it) => it.declineOffer,
    (it) => it.quietSender,
    (it) => it.undoQuietSender,
    (it) => it.showAsUsual,
    (it) => it.changes,
  ];

  static Object _registered() {
    bool offersAll(Object candidate) {
      try {
        return _members.every((member) => member(candidate) != null);
      } on Object {
        return false;
      }
    }

    for (final candidate in GetIt.I.findAll<Object>(
      inAllScopes: true,
      instantiateLazySingletons: true,
    )) {
      if (offersAll(candidate)) return candidate;
    }
    fail('the client has no quiet-forwards repository yet');
  }

  Stream<Object?> get changes => (_it.changes as Stream).cast<Object?>();

  Future<({List<KnownOffer> offers, List<KnownQuiet> quiets})> fetch() async {
    final dynamic state = await (_it.fetchQuietForwards() as Future);
    return (
      offers: [
        for (final dynamic offer in state.offers as Iterable)
          (
            id: offer.id as String,
            sender: offer.senderId as String,
            kind: offer.kind as BeaconKind,
          ),
      ],
      quiets: [
        for (final dynamic quiet in state.quiets as Iterable) ..._known(quiet),
      ],
    );
  }

  static List<KnownQuiet> _known(dynamic quiet) => [
    for (final kind in switch (quiet.kind as BeaconKind?) {
      null => BeaconKind.values,
      final only => [only],
    })
      (
        sender: quiet.senderId as String,
        kind: kind,
        source: switch ((quiet.source as Enum).name) {
          'automatic' => QuietWire.automatic,
          'accepted' || 'acceptedOffer' => QuietWire.accepted,
          'manual' => QuietWire.manual,
          final other => other,
        },
        endsAt: quiet.endsAt as DateTime?,
      ),
  ];

  /// Null when the offer is no longer open.
  Future<KnownQuiet?> accept(String offerId) async {
    final dynamic quiet = await (_it.acceptOffer(offerId: offerId) as Future);
    return quiet == null ? null : _known(quiet).single;
  }

  Future<bool> decline(String offerId) async =>
      await (_it.declineOffer(offerId: offerId) as Future) as bool;

  Future<String?> quietManually(String senderId) async =>
      await (_it.quietSender(senderId: senderId) as Future) as String?;

  Future<bool> undoManual(String changeId) async =>
      await (_it.undoQuietSender(changeId: changeId) as Future) as bool;

  Future<void> showAsUsual(String senderId) async {
    await (_it.showAsUsual(senderId: senderId) as Future);
  }
}
