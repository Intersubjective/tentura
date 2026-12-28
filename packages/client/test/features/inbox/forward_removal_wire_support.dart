// The removal operations as the client meets them: a real InboxCase and
// InboxRepository over the real link chain, with only HTTP answered by
// [RemovalServer]. The names on the wire come from RemovalWire, shared with
// the server tests; the Dart methods are named in [RemovalClient] alone.

// The operations are called dynamically: see [RemovalClient].
// ignore_for_file: avoid_dynamic_calls

import 'dart:async';

import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/features/beacon_threads/data/repository/beacon_room_hints_repository.dart';
import 'package:tentura/features/inbox/data/repository/inbox_repository.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';

import '../../support/forward_removal_contract.dart';
import '../../support/remote_wire_harness.dart';
import 'inbox_case_test.dart'
    show buildTestBeaconThreadsCase, buildTestInboxCase;

const removedRequest = 'Bremovedreq001';
const removalWireViewer = 'Uviewer000001';
const _at = '2026-10-30T12:00:00.000Z';

/// One removal request as the server receives it: the operation, the
/// arguments it was given, and how the caller presented themselves.
typedef RemovalAsked = ({
  String operation,
  Map<String, Object?> arguments,
  String path,
  String? authorization,
});

/// Answers the inbox operations over HTTP and remembers what was asked.
class RemovalServer {
  /// What the removal operations answer.
  bool applied = true;
  String decisionId = 'Dremoval000001';
  List<({String id, String name})> forwarders = const [];

  /// When set, every request is refused with this server error code.
  int? refusal;

  /// The inbox status of [removedRequest] stored on the server.
  int inboxStatus = 2;

  /// Optional sender metadata, in the same JSON column as InboxFetch.
  String? provenance;

  /// The status the item has once a return has been carried out.
  int returnedStatus = 0;

  final asked = <RemovalAsked>[];
  final sent = <WireSent>[];
  final _paths = <String>[];
  final _headers = <Map<String, String>>[];

  Future<void> run(Future<void> Function(RemoteApiService remote) body) =>
      withRemoteWire(
        const {},
        sent,
        body,
        useSeedAuth: true,
        requestPaths: _paths,
        requestHeaders: _headers,
        errorFor: (_) => switch (refusal) {
          final code? => wireCodeError(code),
          null => null,
        },
        responseFor: (request) async => {
          'operationName': request.operationName,
          'variables': request.variables,
          'path': _paths.last,
          'authorization': _headers.last.entries
              .where((h) => h.key.toLowerCase() == 'authorization')
              .map((h) => h.value)
              .firstOrNull,
        },
        selectResponse: _answer,
      );

  Map<String, dynamic> _answer(String query, Map<String, dynamic> request) {
    final variables = request['variables'] as Map<String, dynamic>;
    for (final field in RemovalWire.all.map((c) => c.operation).toSet()) {
      final call = RegExp('\\b$field\\s*\\(([^)]*)\\)').firstMatch(query);
      if (call == null) continue;
      asked.add((
        operation: field,
        arguments: {
          for (final arg in RegExp(
            r'(\w+)\s*:\s*\$(\w+)',
          ).allMatches(call.group(1)!))
            if (variables[arg.group(2)] case final Object value)
              arg.group(1)!: value,
        },
        path: request['path'] as String,
        authorization: request['authorization'] as String?,
      ));
      if (field == RemovalWire.returnToInbox.operation && applied) {
        inboxStatus = returnedStatus;
      }
      return {
        '__typename': 'mutation_root',
        field: {
          '__typename': 'v2_ForwardRemoval',
          RemovalWire.applied: applied,
          RemovalWire.decision: decisionId,
          RemovalWire.forwarders: [
            for (final person in forwarders)
              {
                '__typename': 'v2_ForwardRemovalPerson',
                RemovalWire.personId: person.id,
                RemovalWire.personName: person.name,
              },
          ],
        },
      };
    }
    switch (request['operationName']) {
      case 'InboxFetch':
        return {
          '__typename': 'query_root',
          'inbox_item': [
            {
              ..._inboxRow(inboxStatus),
              if (provenance != null) 'inbox_provenance_data': provenance,
            },
          ],
        };
      case 'InboxRoomContextBatch':
        return {
          '__typename': 'query_root',
          'InboxRoomContextBatch': <Object?>[],
        };
      // The unguarded writes do on the real server what they do here.
      case 'InboxSetStatus':
        inboxStatus = variables['status'] as int;
    }
    return {
      '__typename': 'mutation_root',
      'update_inbox_item': {
        '__typename': 'inbox_item_mutation_response',
        'affected_rows': 1,
      },
    };
  }
}

/// The app's inbox over a real service, and what the interface can ask of it.
///
/// The one place that names the Dart methods of the removal; an InboxCase
/// that calls them something else is adapted here and nowhere else.
class RemovalClient {
  RemovalClient(RemoteApiService remote) {
    repository = InboxRepository(remote, BeaconRoomHintsRepository(remote));
    inbox = buildTestInboxCase(repository, buildTestBeaconThreadsCase());
  }

  late final InboxRepository repository;
  late final InboxCase inbox;

  // Dynamic, so that a missing operation fails its own test instead of the
  // compilation of the whole file.
  dynamic get _inbox => inbox;

  Future<RemovalOutcome> remove(String beaconId) async =>
      _named(await (_inbox.removeForward(beaconId: beaconId) as Future));

  Future<RemovalOutcome> notForMe(String beaconId) async =>
      _named(await (_inbox.markNotForMe(beaconId: beaconId) as Future));

  Future<RemovalOutcome> upgrade(String decisionId) async {
    final dynamic result =
        await (_inbox.markNotForMe(decisionId: decisionId) as Future);
    return (
      applied: result.applied as bool,
      decisionId: result.decisionId as String?,
      forwarders: null,
    );
  }

  Future<RemovalOutcome> undo(String decisionId) async {
    final dynamic result =
        await (_inbox.undoForwardRemoval(decisionId: decisionId) as Future);
    return (
      applied: result.applied as bool,
      decisionId: null,
      forwarders: null,
    );
  }

  RemovalOutcome _named(dynamic result) => (
    applied: result.applied as bool,
    decisionId: result.decisionId as String?,
    forwarders: [
      for (final dynamic person in result.forwarders as Iterable)
        (id: person.id as String, name: person.displayName as String),
    ],
  );
}

/// What the interface learns. The parts an operation has no use for are null.
typedef RemovalOutcome = ({
  bool applied,
  String? decisionId,
  List<({String id, String name})>? forwarders,
});

Map<String, dynamic> _inboxRow(int status) => {
  '__typename': 'inbox_item',
  'beacon_id': removedRequest,
  'context': '',
  'forward_count': 1,
  'latest_forward_at': _at,
  'latest_note_preview': '',
  'status': status,
  'private_note': '',
  'rejection_message': '',
  'before_response_terminal_at': null,
  'tombstone_dismissed_at': null,
  'inbox_provenance_data': null,
  'beacon': {
    '__typename': 'beacon',
    'id': removedRequest,
    'cover_source': 0,
    'title': 'Borrow a ladder',
    'description': '',
    'needs': '',
    'created_at': _at,
    'updated_at': _at,
    'status': 0,
    'tags': '',
    'beacon_images': <dynamic>[],
    'author': {
      '__typename': 'user',
      'id': 'Ualice0000001',
      'display_name': 'Alice',
      'description': '',
    },
    for (final aggregate in [
      'help_offers_aggregate',
      'unanswered_help_offers',
    ])
      aggregate: {
        '__typename': 'beacon_help_offer_aggregate',
        'aggregate': null,
      },
    'active_help_offers': <dynamic>[],
    'participant_help_offers': <dynamic>[],
    'admitted_helpers_aggregate': {
      '__typename': 'beacon_admitted_helper_aggregate',
      'aggregate': null,
    },
    'is_discoverable': false,
    'kind': 0,
    'forward_policy': 1,
    'last_activity_at': _at,
    'post_root_message_id': null,
    'viewer_can_forward': true,
    'can_read_content': true,
    'can_read_involvement': true,
    'can_read_admitted_helpers': true,
    'my_forward_edges': <dynamic>[],
  },
};
