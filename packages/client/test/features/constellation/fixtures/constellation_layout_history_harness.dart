import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/constellation/data/repository/constellation_anchor_repository.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/constellation/domain/port/constellation_repository_port.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_placement_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

import '../../../support/constellation_store_fixture.dart';
import '../../../support/fake_clock_port.dart';
import '../../../support/fake_wake_up_port.dart';
import '../../../support/test_realtime_sync.dart';
import 'constellation_arrange_harness.dart';
import 'constellation_case_builders.dart';

/// Test server state shared by independently opened Field sessions. Only the
/// GraphQL boundary is faked; snapshots and favourite actions must be requested
/// by the real client code.
class LayoutHistoryServer {
  LayoutHistoryServer({this.gateResponseOnly = false})
    : anchors = {
        arrangePersonOne: arrangePosition(1, 2),
        arrangePersonTwo: arrangePosition(-3, 4),
      };

  final Map<ConstellationAnchorTarget, ConstellationAnchorPosition> anchors;
  final snapshots = <LayoutHistorySnapshot>[];
  final events = <String>[];
  final operationIds = <String>[];
  // Count every mutation at the HTTP boundary, independently of whether
  // the operation handler changes state or adds an event.
  final mutationRequests = <String>[];
  int snapshotSaves = 0;
  bool rejectSnapshot = false;
  int peerCount = 4;
  final requests = <ConstellationRequest>[];
  final batches = <List<Map<String, dynamic>>>[];
  int revision = 10;
  int _sequence = 0;
  void Function()? onSave;
  void Function(String snapshotId)? onRestore;
  void Function()? onApply;
  // Session races hold just the first acknowledgement. History tests can
  // still pause the mutation itself to inspect the pre-commit layout.
  final bool gateResponseOnly;
  Completer<void>? applyGate;
  Completer<void>? snapshotGate;
  bool rejectApply = false;
  final unavailableTargets = <ConstellationAnchorTarget>{};

  /// Targets whose next write the server refuses with the given reason
  /// (for example 'reset'), whatever the op's revision.
  final refusals = <ConstellationAnchorTarget, String>{};

  /// Another device of the same account places [target] at [position]:
  /// the target's revision moves on, so a write based on the old one is
  /// refused as a conflict.
  void moveRemotely(
    ConstellationAnchorTarget target,
    ConstellationAnchorPosition position,
  ) {
    revision++;
    anchors[target] = position;
    _targetRevisions[target] = revision;
  }

  /// Thrown by every FULL Field read while set, as a server that cannot answer
  /// the read that follows a successful write.
  Exception? fetchError;

  /// How many FULL Field reads reached the server, failed ones included.
  int fetchAttempts = 0;

  /// Every GraphQL operation in arrival order, and `<name>:done` when its
  /// response is returned, so tests can tell a read after an acknowledgement
  /// from one sent before it.
  final operationLog = <String>[];

  /// The variables each GraphQL operation was sent with, in arrival order.
  final operationVariables =
      <({String name, Map<String, dynamic> variables})>[];

  /// Consulted on every ConstellationLayoutSnapshots read: while it returns
  /// true the read answers with a GraphQL error, as a server that acknowledged
  /// a write but cannot answer the read that follows it.
  bool Function(LayoutHistoryServer server)? rejectSnapshotList;

  /// Another session of the same account saves its current layout [at] as the
  /// favourite, demoting the previous favourite to history like the server.
  LayoutHistorySnapshot saveFavouriteElsewhere(
    Map<ConstellationAnchorTarget, ConstellationAnchorPosition> at,
  ) => seed(
    kind: 0,
    createdAt: DateTime.utc(2026, 10, 25, 13).add(Duration(seconds: _sequence)),
    at: at,
  );

  LayoutHistorySnapshot? get favourite =>
      snapshots.where((s) => s.kind == 0).firstOrNull;

  LayoutHistorySnapshot seed({
    required int kind,
    required DateTime createdAt,
    required Map<ConstellationAnchorTarget, ConstellationAnchorPosition> at,
    int reason = 0,
    List<Map<String, Object>> magnets = const [],
  }) {
    final snapshot = LayoutHistorySnapshot(
      id: 'LS-test-${++_sequence}',
      kind: kind,
      reason: reason,
      createdAt: createdAt,
      anchors: Map.of(at),
      magnets: List.of(magnets),
    );
    if (kind == 0) {
      final previous = favourite;
      if (previous != null) {
        snapshots.remove(previous);
        snapshots.add(
          LayoutHistorySnapshot(
            id: previous.id,
            kind: 1,
            reason: previous.reason,
            createdAt: previous.createdAt,
            anchors: previous.anchors,
            magnets: previous.magnets,
          ),
        );
      }
    }
    snapshots.add(snapshot);
    return snapshot;
  }

  LayoutHistorySnapshot _save(int kind, int reason) {
    snapshotSaves++;
    onSave?.call();
    events.add('save:$kind:$reason');
    return seed(
      kind: kind,
      reason: reason,
      createdAt: DateTime.utc(2026, 10, 25, 12).add(
        Duration(seconds: _sequence),
      ),
      at: anchors,
    );
  }

  // A delete advances the target watermark too, even without an anchor.
  late final _targetRevisions = {for (final t in anchors.keys) t: revision};

  List<Map<String, Object?>> get wireAnchors => [
    for (final entry in anchors.entries) _anchor(entry.key, entry.value),
  ];

  Map<String, Object?> _anchor(
    ConstellationAnchorTarget target,
    ConstellationAnchorPosition position,
  ) => {
    '__typename': 'v2_ConstellationAnchor',
    'targetKind': target.kind == ConstellationAnchorTargetKind.person
        ? 'PERSON'
        : 'BEACON',
    'targetId': target.id,
    'xUnits': position.xUnits,
    'yUnits': position.yUnits,
    'coordinateSpaceVersion': position.coordinateSpaceVersion,
    'revision': '${_targetRevisions[target] ?? revision}',
    'placedAt': '2026-10-25T12:00:00.000Z',
  };

  late final client = MockClient((request) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return _response({
        'subject': 'ego',
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final name = body['operationName'] as String;
    operationLog.add(name);
    operationVariables.add((
      name: name,
      variables: Map.of(
        (body['variables'] as Map<String, dynamic>?) ?? const {},
      ),
    ));
    final response = await _handle(body);
    operationLog.add('$name:done');
    return response;
  });

  Future<http.Response> _handle(Map<String, dynamic> body) async {
    if ((body['query'] as String).trimLeft().startsWith('mutation')) {
      mutationRequests.add(body['operationName'] as String);
    }
    final vars = (body['variables'] as Map<String, dynamic>?) ?? {};
    final opId = vars['clientOpId'];
    if (opId is String) operationIds.add(opId);
    final before = revision;
    switch (body['operationName']) {
      case 'ConstellationLayoutSnapshots':
        if (rejectSnapshotList?.call(this) ?? false) {
          return _response({
            'errors': [
              {'message': 'Snapshots unavailable'},
            ],
          });
        }
        final ordered = [...snapshots]
          ..sort((a, b) {
            final kind = a.kind.compareTo(b.kind);
            return kind != 0 ? kind : b.createdAt.compareTo(a.createdAt);
          });
        return _data('constellationLayoutSnapshots', [
          for (final s in ordered) s.wire,
        ]);
      case 'ConstellationLayoutSnapshotSave':
        if (rejectSnapshot) {
          if (snapshotGate case final gate?) await gate.future;
          return _response({
            'errors': [
              {'message': 'Snapshot unavailable'},
            ],
          });
        }
        final saved = _save(vars['kind'] as int, vars['reason'] as int);
        if (snapshotGate case final gate?) await gate.future;
        return _data('constellationLayoutSnapshotSave', saved.wire);
      case 'ConstellationLayoutFavouriteRestore':
        final id = vars['snapshotId'] as String;
        _save(1, 1);
        if (id.isEmpty) {
          // As the server: clearing demotes the favourite to history.
          final previous = favourite;
          if (previous != null) {
            snapshots
              ..remove(previous)
              ..add(
                LayoutHistorySnapshot(
                  id: previous.id,
                  kind: 1,
                  reason: previous.reason,
                  createdAt: previous.createdAt,
                  anchors: previous.anchors,
                  magnets: previous.magnets,
                ),
              );
          }
        } else {
          final source = snapshots.singleWhere((s) => s.id == id);
          // Restoring the current favourite is a no-op on the server.
          if (source.kind != 0) {
            seed(
              kind: 0,
              createdAt: DateTime.utc(2026, 10, 25, 12),
              at: source.anchors,
              magnets: source.magnets,
              reason: 1,
            );
          }
        }
        return _data('constellationLayoutFavouriteRestore', true);
      case 'ConstellationLayoutSnapshotRestore':
        final source = snapshots.singleWhere(
          (s) => s.id == vars['snapshotId'],
        );
        _save(1, 1); // The restore endpoint saves history atomically.
        onRestore?.call(source.id);
        events.add('restore:${source.id}');
        anchors
          ..clear()
          ..addAll(source.anchors);
        revision++;
        _targetRevisions
          ..clear()
          ..addEntries(anchors.keys.map((t) => MapEntry(t, revision)));
        if (snapshotGate case final gate?) await gate.future;
        return _data('constellationLayoutSnapshotRestore', source.wire);
      case 'ConstellationAnchorsReset':
        if (vars['saveHistory'] == true) _save(1, 2);
        final cleared = anchors.length;
        events.add('reset');
        anchors.clear();
        _targetRevisions.clear();
        revision++;
        return _data('constellationAnchorsReset', {
          '__typename': 'v2_ConstellationAnchorsResetResult',
          'beforeRevision': '$before',
          'afterRevision': '$revision',
          'clearedCount': cleared,
          'replayed': false,
        });
      case 'ConstellationAnchorsApply':
        events.add('apply');
        final ops = (vars['ops'] as List).cast<Map<String, dynamic>>();
        batches.add(ops);
        onApply?.call();
        final gate = applyGate;
        if (gateResponseOnly) {
          applyGate = null;
        } else {
          await gate?.future;
        }
        final results = <Map<String, Object?>>[];
        for (final op in ops) {
          final target = op['targetKind'] == 'PERSON'
              ? ConstellationAnchorTarget.person(op['targetId'] as String)
              : ConstellationAnchorTarget.beacon(op['targetId'] as String);
          final currentRevision = _targetRevisions[target] ?? 0;
          final expected = op['ifRevision'];
          final conflict = expected != null && expected != '$currentRevision';
          final unavailable = unavailableTargets.contains(target);
          final refusal = refusals.remove(target);
          if (rejectApply || conflict || unavailable || refusal != null) {
            results.add({
              '__typename': 'v2_ConstellationAnchorOpResult',
              'clientOpId': op['clientOpId'],
              'status': 'REJECTED',
              'reason':
                  refusal ??
                  (conflict
                      ? 'conflict'
                      : unavailable
                      ? 'target_unavailable'
                      : 'stale_revision'),
              'resultingTargetRevision': null,
              'anchor': null,
              'replayed': false,
            });
            continue;
          }
          revision++;
          _targetRevisions[target] = revision;
          final raw = op['position'] as Map<String, dynamic>?;
          if (op['kind'] == 'DELETE') {
            anchors.remove(target);
          } else {
            anchors[target] = ConstellationAnchorPosition(
              xUnits: (raw!['xUnits'] as num).toDouble(),
              yUnits: (raw['yUnits'] as num).toDouble(),
              coordinateSpaceVersion: raw['coordinateSpaceVersion'] as int,
            );
          }
          results.add({
            '__typename': 'v2_ConstellationAnchorOpResult',
            'clientOpId': op['clientOpId'],
            'status': 'OK',
            'reason': null,
            'resultingTargetRevision': '$revision',
            'anchor': op['kind'] == 'DELETE'
                ? null
                : _anchor(target, anchors[target]!),
            'replayed': false,
          });
        }
        final response = _data('constellationAnchorsApply', {
          '__typename': 'v2_ConstellationAnchorsApplyResult',
          'beforeRevision': '$before',
          'afterRevision': '$revision',
          'results': results,
        });
        if (gateResponseOnly && gate != null) await gate.future;
        return response;
      default:
        throw StateError('Unexpected operation: ${body['operationName']}');
    }
  }

  http.Response _data(String field, Object value) => _response({
    'data': {field: value},
  });

  http.Response _response(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );
}

class LayoutHistorySnapshot {
  const LayoutHistorySnapshot({
    required this.id,
    required this.kind,
    required this.reason,
    required this.createdAt,
    required this.anchors,
    required this.magnets,
  });

  final String id;
  final int kind;
  final int reason;
  final DateTime createdAt;
  final List<Map<String, Object>> magnets;
  final Map<ConstellationAnchorTarget, ConstellationAnchorPosition> anchors;

  Map<String, Object?> get wire => {
    '__typename': 'v2_ConstellationLayoutSnapshot',
    'id': id,
    'kind': kind,
    'reason': reason,
    'anchorCount': anchors.length,
    'magnets': magnets,
    'anchors': [
      for (final e in anchors.entries)
        {
          '__typename': 'v2_ConstellationLayoutSnapshotAnchor',
          'targetKind': e.key.kind.name.toUpperCase(),
          'targetId': e.key.id,
          'xUnits': e.value.xUnits,
          'yUnits': e.value.yUnits,
          'coordinateSpaceVersion': e.value.coordinateSpaceVersion,
        },
    ],
    'createdAt': createdAt.toIso8601String(),
  };
}

class _FieldRepository implements ConstellationRepositoryPort {
  _FieldRepository(this.server);
  final LayoutHistoryServer server;

  @override
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  }) async {
    server.fetchAttempts++;
    final error = server.fetchError;
    if (error != null) throw error;
    final peers = [
      const ConstellationPerson(id: 'p1', displayName: 'Peer one'),
      const ConstellationPerson(id: 'p2', displayName: 'Peer two'),
      const ConstellationPerson(id: 'p3', displayName: 'Peer three'),
      const ConstellationPerson(id: 'p4', displayName: 'Peer four'),
      for (var i = 5; i <= server.peerCount; i++)
        ConstellationPerson(id: 'p$i', displayName: 'Peer $i'),
    ];
    return ConstellationField(
      loadedAt: DateTime.utc(2026, 10, 25),
      context: '',
      peers: peers,
      requests: server.requests,
      directContactIds: peers.map((p) => p.id).toList(),
      edges: [
        for (final p in peers)
          ConstellationTrustEdgeEntity(src: 'ego', dst: p.id, tier: 1),
      ],
      anchorProjection: ConstellationAnchorProjection(
        revision: arrangeRevision(server.revision),
        anchors: [
          for (final e in server.anchors.entries)
            ConstellationAnchor(
              target: e.key,
              position: e.value,
              revision: arrangeRevision(
                server._targetRevisions[e.key] ?? server.revision,
              ),
              placedAt: DateTime.utc(2026, 10, 25),
            ),
        ],
        pinnedPeers: peers,
        pinnedRequests: [
          for (final request in server.requests)
            if (server.anchors.containsKey(
              ConstellationAnchorTarget.beacon(request.id),
            ))
              request,
        ],
        supportPeers: const [],
        supportEdges: const [],
        serverFilteredBeaconIds: const [],
        serverFilteredBeaconCount: 0,
      ),
    );
  }
}

typedef LayoutHistoryHarness = ({
  ConstellationStoreFixture fixture,
  ConstellationCubit cubit,
  ConstellationPlacementCase placement,
  ConstellationAnchorRepository repository,
  FakeClockPort clock,
});

Future<LayoutHistoryHarness> layoutHistoryHarness(
  LayoutHistoryServer server, {
  ConstellationRepositoryPort? fields,
}) => http.runWithClient(() async {
  final remote = RemoteApiService(
    const Env(),
    const WebSocketClientRealtimeSocketFactory(),
  );
  addTearDown(remote.close);
  await remote.setSessionAuth();
  // Session authentication is lazy. Fetch the token while the HTTP client
  // factory is still scoped to this server, before widget actions run.
  await remote.getAuthToken();
  final clock = FakeClockPort(DateTime.utc(2026, 10, 25, 12));
  final sync = buildTestRealtimeSync();
  addTearDown(sync.port.dispose);
  final fixture = ConstellationStoreFixture(
    fields ?? _FieldRepository(server),
    accountId: 'ego',
    clock: clock,
    realtime: sync.case_,
  );
  final store = fixture.store;
  final repository = ConstellationAnchorRepository(remote);
  final placement = ConstellationPlacementCase(
    repository,
    store,
    clock,
    FakeWakeUpPort(),
    realtime: sync.case_,
    env: const Env.fromEnvironment(),
    logger: Logger('LayoutHistoryTest'),
  );
  final cubit = ConstellationCubit(
    case_: store,
    viewer: const Profile(id: 'ego', displayName: 'Ego'),
    anchorCase: buildTestAnchorCase(),
    placementCase: placement,
    loadOnCreate: false,
  );
  addTearDown(() async {
    await cubit.close();
    await placement.dispose();
  });
  await cubit.load();
  return (
    fixture: fixture,
    cubit: cubit,
    placement: placement,
    repository: repository,
    clock: clock,
  );
}, () => server.client);

/// A second route using the same account stream, store and placement singleton.
Future<ConstellationCubit> openHistoryField(LayoutHistoryHarness h) async {
  final cubit = ConstellationCubit(
    case_: h.fixture.store,
    viewer: Profile(id: h.fixture.account.value, displayName: 'Viewer'),
    anchorCase: buildTestAnchorCase(),
    placementCase: h.placement,
    loadOnCreate: false,
  );
  addTearDown(() async {
    if (!cubit.isClosed) await cubit.close();
  });
  await cubit.load();
  return cubit;
}
