import 'statement_app_harness.dart';

typedef _Row = Map<String, Object?>;

/// Default Dashboard peer for Field journeys. A test can instead supply its
/// own dashboardEvents response, e.g. for pagination or remote-device marks.
void installDashboardPeer(
  StatementPeer peer,
  Map<String, Object?> Function() field,
) {
  final marks = <String, Set<String>>{};
  final scopes = <String, List<_Row>>{};
  final receipts = <String, Set<String>>{};
  Set<String> read(PeerRequest request) =>
      marks.putIfAbsent(request.account, () => {});

  _Row fetch(PeerRequest request) {
    final source = field();
    final peers = {
      for (final p in (source['peers'] as List? ?? []).whereType<_Row>())
        p['id']: p,
    };
    final rows = <_Row>[
      for (final row in (source['requests'] as List? ?? []).whereType<_Row>())
        if (row['isMine'] != true &&
            row['viewerIsRoomParticipant'] != true &&
            row['viewerHasActiveHelpOffer'] != true &&
            const [0, 7, 8].contains(row['status']))
          {
            '__typename': 'v2_ConstellationFieldEvent',
            'key':
                '${row['id']}:${row['status'] == 8 ? 'enoughHelp:1' : 'newRequest'}',
            'type': row['status'] == 8 ? 'enoughHelp' : 'newRequest',
            'beaconId': row['id'],
            'title': row['title'],
            'occurredAt': '2026-12-19T13:00:00Z',
            'authorId': row['authorId'],
            'authorName': peers[row['authorId']]?['displayName'] ?? '',
            'authorImage': peers[row['authorId']]?['image'],
          },
    ];
    final transitions = peer.surroundings['constellationFieldEvents'];
    final events = transitions is _Row Function(String)
        ? transitions(request.account)['events']
        : null;
    if (events is List) {
      final extra = events.whereType<_Row>();
      final groups = [
        rows,
        for (final type in ['closure', 'enoughHelp'])
          extra.where((e) => e['type'] == type).toList(),
      ];
      final ordered = [
        for (var i = 0; groups.any((g) => g.length > i); i++)
          for (final g in groups)
            if (i < g.length) g[i],
      ];
      rows
        ..clear()
        ..addAll(ordered);
    }
    rows.removeWhere((row) => read(request).contains(row['key']));
    final scope = 'scope-${scopes.length}';
    scopes[scope] = rows;
    final badges = [
      for (final row in rows)
        if (row['type'] == 'newRequest') row['beaconId'],
    ];
    return {
      '__typename': 'v2_DashboardEventSnapshot',
      'events': rows,
      'unreadRequestIds': badges,
      'totalUnread': rows.length,
      'openNew': badges.length,
      'selection': scope,
      'continuation': null,
    };
  }

  _Row write(PeerRequest request) {
    final vars = request.variables;
    final receipt = 'receipt:${vars['operationId']}';
    final keys = <String>{
      if (vars['eventKey'] case final String key) key,
      for (final row in scopes[vars['selection']] ?? const <_Row>[])
        if (vars['beaconId'] == null || vars['beaconId'] == row['beaconId'])
          if (row['key'] case final String key) key,
    };
    receipts[receipt] = keys.difference(read(request));
    read(request)
      ..addAll(keys)
      ..removeAll(receipts[vars['receipt']] ?? const <String>{});
    return {
      '__typename': 'v2_DashboardReadResult',
      'receipt': receipt,
      'revision': receipts.length,
    };
  }

  peer.surroundings.putIfAbsent('dashboardEvents', () => fetch);
  for (final name in [
    'dashboardEventRead',
    'dashboardRequestOpen',
    'dashboardEventsReadAll',
    'dashboardReadUndo',
  ]) {
    peer.surroundings.putIfAbsent(name, () => write);
  }
}
