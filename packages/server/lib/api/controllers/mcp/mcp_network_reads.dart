part of 'mcp_people_reads.dart';

final _utcInstant = RegExp(
  r'^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|\+00:00)$',
);

DateTime _networkBound(Object? raw) {
  if (raw is! String || !_utcInstant.hasMatch(raw)) {
    throw const FormatException('Expected UTC timestamp');
  }
  final time = DateTime.parse(raw);
  // DateTime.parse normalizes calendar overflows.
  if (!time.toIso8601String().startsWith(raw.substring(0, 10))) {
    throw const FormatException('Invalid date');
  }
  return time;
}

extension _NetworkReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _networkReads => {
    'tentura_network_statistics': _readTool(
      'Count listed accounts, explicit trust and direct registrations',
      (agent, args) async {
        final viewer = agent.user.id;
        final snapshot = await _map(viewer);
        final ids = snapshot.fieldUsers(viewer).map((p) => p.id).toList();
        final marks = (await _profiles(viewer, ids)).values;
        final joined = await _invitees(viewer, viewer, limit: 1, offset: 0);
        return {
          'people': ids.length,
          'trustedByMe': marks.where((p) => p.vote > 0).length,
          'trustsMe': marks.where((p) => p.trustsViewer).length,
          'mutualTrust': marks.where((p) => p.mutual).length,
          'joinedByMyInvitation': joined.total,
          'asOf': clock.now().toUtc().toIso8601String(),
        };
      },
      outputFields: const [
        'people',
        'trustedByMe',
        'trustsMe',
        'mutualTrust',
        'joinedByMyInvitation',
        'asOf',
      ],
    ),
    'tentura_invite_genealogy': _personRead(
      'Read my invitation chain or both chains to a common inviter',
      'lineage',
      _lineage,
      const ['links'],
      defaultToViewer: true,
    ),
    'tentura_invite_genealogy_children': _personRead(
      'List visible direct invitees, oldest account first',
      'children',
      _registrations,
      const ['children', 'total'],
      defaultToViewer: true,
    ),
    'tentura_person_relationships': _personRead(
      'Read explicit trust directions, mutual friends and ordered trust chain',
      'relationships',
      _relationships,
      const ['trustedByMe', 'trustsMe', 'mutualFriends', 'trustChain'],
    ),
    'tentura_person_mutual_trust': _personRead(
      'List visible accounts with reciprocal explicit trust',
      'mutual-trust',
      (viewer, person, page) async {
        final partners = await _mutualTrust.mutualTrustPartners(
          viewerId: viewer,
          context: kConstellationContext,
          personId: person,
        );
        return _orderedPage(page, 'personIds', partners.toList()..sort());
      },
      const ['personIds'],
    ),
    'tentura_request_member_webs': _readTool(
      'List admitted helpers and permitted forward recipients',
      (agent, args) async {
        final id = shareRequestId(args['request_id']);
        final page = _pageRequest(agent, args, 'member-webs:$id');
        try {
          final members = await _memberWebs.memberWebs(
            beaconId: id,
            viewerId: agent.user.id,
          );
          return _orderedPage(
            page,
            'members',
            members.map(
              (m) => {
                'personId': m.personId,
                'state': m.state.name.toUpperCase(),
              },
            ),
          );
        } on UnauthorizedException {
          throw requestShareUnavailable;
        }
      },
      properties: const {
        ...McpPeopleReads._pageProperties,
        'request_id': _fieldString,
      },
      requiredFields: const ['request_id'],
      outputFields: const ['members', 'nextCursor'],
    ),
    'tentura_network_changes': _readTool(
      'List direct joins since a UTC instant up to but excluding until (default now)',
      (agent, args) async {
        final from = _networkBound(args['since']);
        final until = args.containsKey('until')
            ? _networkBound(args['until'])
            : null;
        final page = _pageRequest(agent, args, 'joins:$from:$until');
        // A continuation keeps its original upper bound even when the caller
        // omitted until. The signed payload is scoped to the requested bounds.
        final to =
            until ??
            switch (page.after) {
              null => clock.now().toUtc(),
              final cursor => DateTime.parse(cursor.split('|').last),
            };
        if (from.isAfter(to)) throw const FormatException('Reversed bounds');
        final viewer = agent.user.id;
        return _registrations(
          viewer,
          viewer,
          page,
          window: (from: from, to: to),
        );
      },
      properties: const {
        ...McpPeopleReads._pageProperties,
        'since': _fieldString,
        'until': _fieldString,
      },
      requiredFields: const ['since'],
      outputFields: const ['from', 'to', 'events', 'unavailable', 'nextCursor'],
    ),
  };

  McpPrincipalTool _personRead(
    String title,
    String domain,
    Future<_Json> Function(String, String, _PageRequest) read,
    List<String> fields, {
    bool defaultToViewer = false,
  }) => _readTool(
    title,
    (agent, args) async {
      final viewer = agent.user.id;
      final id =
          _stringArgument(args, 'person_id') ??
          (defaultToViewer ? viewer : null);
      if (id == null) throw const FormatException('Expected person_id');
      final page = _pageRequest(agent, args, 'network:$domain:$id');
      if (id != viewer && !await _isVisible(viewer, id)) {
        throw mcpPersonUnavailable;
      }
      return read(viewer, id, page);
    },
    properties: const {
      ...McpPeopleReads._pageProperties,
      'person_id': _fieldString,
    },
    requiredFields: defaultToViewer ? const [] : const ['person_id'],
    outputFields: [...fields, 'nextCursor'],
  );

  Future<_Json> _relationships(
    String viewer,
    String person,
    _PageRequest page,
  ) async {
    final marks = (await _profiles(viewer, [person]))[person];
    if (marks == null) throw mcpPersonUnavailable;
    final friends = await _mutualFriendIds(viewer, person);
    final chain = await _trustChain.trustChain(
      viewerId: viewer,
      context: kConstellationContext,
      personId: person,
    );
    final paths = _orderedPage(page, 'trustChain', chain.map((p) => p.userId));
    final peers = _orderedPage(page, 'mutualFriends', friends);
    return {
      'trustedByMe': marks.vote > 0,
      'trustsMe': marks.trustsViewer,
      'mutualFriends': peers['mutualFriends'],
      'trustChain': paths['trustChain'],
      'nextCursor': peers['nextCursor'] ?? paths['nextCursor'],
    };
  }

  Future<_Json> _lineage(
    String viewer,
    String person,
    _PageRequest page,
  ) async {
    final graph = viewer == person
        ? await _genealogy.fetchLineage(viewerId: viewer)
        : await _genealogy.fetchLineageBetween(
            viewerId: viewer,
            targetId: person,
          );
    final ids = {for (final node in graph.nodes) node.nodeKey: node.user?.id};
    final parents = {
      for (final edge in graph.edges)
        edge.descendantNodeKey: edge.ancestorNodeKey,
    };
    String endReason(String start) {
      var key = start;
      final seen = <String>{};
      var parent = parents[key];
      while (parent != null) {
        if (!seen.add(key)) return 'person_unavailable';
        key = parent;
        parent = parents[key];
      }
      return ids[key] == null ? 'person_unavailable' : 'no_recorded_inviter';
    }

    // Each edge advances one inviter. A hidden step must not erase the
    // next visible inviter, but neither adjacent edge may disclose a date.
    final links = [
      for (final edge in graph.edges)
        if (ids[edge.ancestorNodeKey] case final inviter?)
          {
            'inviterId': inviter,
            if (ids[edge.descendantNodeKey] case final child?) ...{
              'personId': child,
              'createdAt': edge.createdAt.toUtc().toIso8601String(),
            },
          }
        else
          {'reason': 'person_unavailable'},
    ];
    return {
      ..._orderedPage(page, 'links', links),
      'reason': endReason(graph.viewerNodeKey),
      if (graph.targetNodeKey case final target?) ...{
        'commonInviterId': ids[graph.commonAncestorNodeKey],
        'targetReason': endReason(target),
      },
    };
  }

  Future<_Json> _registrations(
    String viewer,
    String inviter,
    _PageRequest page, {
    ({DateTime from, DateTime to})? window,
  }) async {
    final offset = int.parse(page.after?.split('|').first ?? '0');
    final (:items, :total) = await _invitees(
      viewer,
      inviter,
      limit: page.limit,
      offset: offset,
      window: window,
    );
    final end = offset + items.length;
    return {
      if (window == null) ...{
        'total': total,
        'children': [
          for (final row in items)
            {'personId': row.id, 'createdAt': row.at.toIso8601String()},
        ],
      } else ...{
        'from': window.from.toIso8601String(),
        'to': window.to.toIso8601String(),
        'events': [
          for (final row in items)
            {
              'type': 'joined',
              'personId': row.id,
              'at': row.at.toIso8601String(),
            },
        ],
        'unavailable': [
          for (final kind in [
            'trust_changes',
            'people_count',
            'people_removed',
          ])
            {'kind': kind, 'reason': 'history_not_recorded'},
        ],
      },
      'nextCursor': end < total
          ? _cursor(
              page.cursorDomain,
              page.grantId,
              window == null ? '$end' : '$end|${window.to.toIso8601String()}',
            )
          : null,
    };
  }
}
