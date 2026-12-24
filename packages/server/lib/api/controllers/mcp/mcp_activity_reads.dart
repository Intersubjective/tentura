part of 'mcp_people_reads.dart';

const _activityString = {'type': 'string'};
const _activityNullableString = {
  'type': ['string', 'null'],
};
const _activityTarget = {
  'type': ['object', 'null'],
  'properties': {
    'kind': _activityString,
    'id': _activityString,
    'requestId': _activityString,
  },
};

const _inboxItem = {
  'requestId': _activityString,
  'status': _activityString,
  'latestForwardAt': _activityString,
  'privateNote': _activityString,
  'tombstoneDismissedAt': _activityNullableString,
};

/// The app's Activity log, or the viewer's own notifications.
enum _ActivityView { log, receipts }

extension _ActivityReads on McpPeopleReads {
  Map<String, McpPrincipalTool> get _activityReads => {
    'tentura_request_activity': _readTool(
      'Read the activity log of a Request, or my notifications about it',
      (agent, args) async {
        final id = _requestId(args);
        final view =
            _enumArgument(args, 'view', _ActivityView.values.asNameMap()) ??
            _ActivityView.log;
        final page = _pageRequest(
          agent,
          args,
          'mcp-request-activity:${view.name}:$id',
        );
        if (await _beacons.readRequest(
              beaconId: id,
              viewerId: agent.user.id,
            ) ==
            null) {
          throw const FormatException('Request is unavailable');
        }
        return switch (view) {
          _ActivityView.log => _activityLog(agent, id, page),
          _ActivityView.receipts => _activityReceipts(agent, id, page),
        };
      },
      properties: {
        'request_id': _activityString,
        'view': {'enum': _ActivityView.values.asNameMap().keys.toList()},
        ...McpPeopleReads._pageProperties,
      },
      requiredFields: const ['request_id'],
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(const {
        'id': _activityString,
        'type': _activityString,
        'createdAt': _activityString,
        'actorId': _activityNullableString,
        'target': _activityTarget,
        'text': _untrustedText,
        'obligation': {'type': 'boolean'},
        'seenAt': _activityNullableString,
        'clearedAt': _activityNullableString,
        'settlementKind': _activityNullableString,
      }),
    ),
    'tentura_my_work': _readTool(
      'List the Requests on my My Work with what each asks of me',
      _myWork,
      properties: const {
        'archived': {'type': 'boolean'},
        ...McpPeopleReads._pageProperties,
      },
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(const {
        'id': _activityString,
        'title': _untrustedText,
        'status': _activityString,
        'obligations': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'kind': _activityString,
              'stepId': _activityNullableString,
              'target': _activityTarget,
            },
          },
        },
        'unseenCount': {'type': 'integer'},
        'lastEvent': {
          'type': ['object', 'null'],
          'properties': {
            'type': _activityString,
            'createdAt': _activityString,
            'target': _activityTarget,
          },
        },
      }),
    ),
    'tentura_activity_offers': _readTool(
      'List Requests forwarded to me that I have not answered',
      _activityOffers,
      properties: McpPeopleReads._pageProperties,
      closed: true,
      outputFields: const ['items', 'nextCursor'],
      outputProperties: _participantPage(const {
        'id': _activityString,
        'eventTotal': {'type': 'integer'},
        'eventUnseenCount': {'type': 'integer'},
        'eventsPreview': {
          'type': 'array',
          'items': {
            'type': 'object',
            'properties': {
              'id': _activityString,
              'type': _activityString,
              'createdAt': _activityString,
              'actorId': _activityNullableString,
              'target': _activityTarget,
              'obligation': {'type': 'boolean'},
            },
          },
        },
      }),
    ),
    'tentura_inbox': _readTool(
      'List Requests forwarded to me by my answer, or read my answer to one',
      _inboxRead,
      properties: {
        'request_id': _activityString,
        'status': {'enum': AgentInboxStatus.values.asNameMap().keys.toList()},
        ...McpPeopleReads._pageProperties,
      },
      closed: true,
      outputFields: const [],
      outputProperties: {..._participantPage(_inboxItem), ..._inboxItem},
      outputShapes: [
        const {
          'required': ['items', 'nextCursor'],
        },
        {'required': _inboxItem.keys.toList()},
      ],
    ),
    'tentura_offer_accepted_dismissals': _readTool(
      'List Requests whose accepted-help card I put away',
      (agent, args) async {
        if (args.isNotEmpty) {
          throw const FormatException('Expected no arguments');
        }
        final list = await _acceptedCards.list(userId: agent.user.id);
        return {'requestIds': list['beaconIds']};
      },
      closed: true,
      outputFields: const ['requestIds'],
      outputProperties: const {
        'requestIds': {'type': 'array', 'items': _activityString},
      },
    ),
    'tentura_attention_clear_snapshot': _readTool(
      'Capture which of my notifications one clear would cover',
      _clearSnapshot,
      properties: {
        'request_id': _activityString,
        'receipt_id': _activityString,
        'kind': {'enum': _captureKinds.keys.toList()},
      },
      closed: true,
      outputFields: const ['snapshotToken', 'receiptIds'],
      outputProperties: const {
        'snapshotToken': _activityString,
        'receiptIds': {'type': 'array', 'items': _activityString},
      },
    ),
  };

  Future<_Json> _inboxRead(AuthenticatedAgent agent, _Json args) async {
    final userId = agent.user.id;
    if (args.containsKey('request_id')) {
      if (args.length != 1) {
        throw const FormatException('Expected request_id alone');
      }
      final item = await _inbox.read(
        userId: userId,
        requestId: _requestId(args),
      );
      if (item == null) throw requestShareUnavailable;
      return _inboxView(item);
    }
    final status =
        _enumArgument(args, 'status', AgentInboxStatus.values.asNameMap()) ??
        (throw const FormatException('Expected request_id or status'));
    final page = _pageRequest(agent, args, 'mcp-inbox:${status.name}');
    final rows = await _inbox.list(
      userId: userId,
      status: status,
      after: _attentionCursor(page),
      limit: page.limit + 1,
    );
    final items = rows.take(page.limit).toList();
    return {
      'items': items.map(_inboxView).toList(),
      'nextCursor': _nextAttentionCursor(
        page,
        rows.length > items.length
            ? AttentionCursor(
                createdAt: items.last.latestForwardAt,
                id: items.last.requestId,
              )
            : null,
      ),
    };
  }

  /// Writes nothing: the token carries the captured IDs to the clear.
  Future<_Json> _clearSnapshot(AuthenticatedAgent agent, _Json args) async {
    final kind = _enumArgument(args, 'kind', _captureKinds);
    final receiptId = _stringArgument(args, 'receipt_id');
    final requestId = receiptId == null ? _requestId(args) : null;
    if (receiptId != null &&
        (receiptId.isEmpty || args.containsKey('request_id'))) {
      throw const FormatException('Expected request_id or receipt_id');
    }
    if (requestId != null &&
        await _beacons.readRequest(
              beaconId: requestId,
              viewerId: agent.user.id,
            ) ==
            null) {
      throw requestShareUnavailable;
    }
    final snapshot = await _clearing.captureSnapshot(
      accountId: agent.user.id,
      kind:
          kind ??
          (requestId == null
              ? AttentionClearCaptureKind.explicit
              : AttentionClearCaptureKind.requestOpen),
      beaconId: requestId,
      receiptId: receiptId,
    );
    return {
      'snapshotToken': snapshot.token,
      'receiptIds': snapshot.receiptIds,
    };
  }

  /// The one place that turns the [targets] of a page into links the grant
  /// can follow; a target it cannot open reads as null.
  Future<_Json? Function(ActivityTarget?)> _openTargets(
    AuthenticatedAgent agent,
    Iterable<ActivityTarget?> targets,
  ) async {
    final open = await _beacons.openTargets(
      viewerId: agent.user.id,
      discussions: agent.principal.canReadDiscussion,
      targets: targets.nonNulls,
    );
    _Json? openTarget(ActivityTarget? target) =>
        activityTargetJson(open[target]);
    return openTarget;
  }

  /// The app's Activity log of a Request the caller already checked.
  Future<_Json> _activityLog(
    AuthenticatedAgent agent,
    String beaconId,
    _PageRequest page,
  ) async {
    final rows = await _room.listActivityEvents(
      beaconId: beaconId,
      userId: agent.user.id,
    );
    final (:items, :nextCursor) = _anchoredPage(
      page,
      [for (final row in rows) _logEvent(row)],
      (event) => event.id,
    );
    final open = await _openTargets(agent, items.map((event) => event.target));
    final actors = await _profileLookup.userEntitiesByIds(
      items.map((event) => event.actorId).nonNulls,
    );
    return {
      'items': [
        for (final event in items)
          {
            'id': event.id,
            'type': BeaconActivityEventTypeBits.nameOf(event.type),
            'createdAt': event.createdAt,
            'actorId': event.actorId,
            'target': open(event.target),
            if (event.text case final text?)
              'text': _authored(
                text,
                event.actorId,
                actors[event.actorId]?.displayName,
              ),
          },
      ],
      'nextCursor': nextCursor,
    };
  }

  Future<_Json> _activityReceipts(
    AuthenticatedAgent agent,
    String beaconId,
    _PageRequest page,
  ) async {
    final history = await _attention.attentionRequestHistory(
      accountId: agent.user.id,
      beaconId: beaconId,
      cursor: _attentionCursor(page),
      limit: page.limit,
    );
    final open = await _openTargets(agent, history.items.map(_receiptTarget));
    return {
      'items': [
        for (final receipt in history.items)
          {
            ..._receiptEvent(receipt, open),
            'seenAt': receipt.seenAt?.toUtc().toIso8601String(),
            'clearedAt': receipt.clearedAt?.toUtc().toIso8601String(),
            'settlementKind': receipt.settlementKind?.wireName,
          },
      ],
      'nextCursor': _nextAttentionCursor(page, history.nextCursor),
    };
  }

  Future<_Json> _activityOffers(AuthenticatedAgent agent, _Json args) async {
    final page = _pageRequest(agent, args, 'mcp-activity-offers');
    final offers = await _attention.activityOffers(
      accountId: agent.user.id,
      cursor: _attentionCursor(page),
      limit: page.limit,
    );
    final open = await _openTargets(agent, [
      for (final offer in offers.items)
        ...offer.eventsPreview.map(_receiptTarget),
    ]);
    return {
      'items': [
        for (final offer in offers.items)
          {
            'id': offer.beaconId,
            'eventTotal': offer.eventTotal,
            'eventUnseenCount': offer.eventUnseenCount,
            'eventsPreview': [
              for (final receipt in offer.eventsPreview)
                _receiptEvent(receipt, open),
            ],
          },
      ],
      'nextCursor': _nextAttentionCursor(page, offers.nextCursor),
    };
  }

  Future<_Json> _myWork(AuthenticatedAgent agent, _Json args) async {
    final archived = _expansion(args, 'archived');
    final page = _pageRequest(
      agent,
      args,
      'mcp-my-work:${archived ? 'archived' : 'active'}',
    );
    final viewerId = agent.user.id;
    final rows = await _beacons.listWork(
      viewerId: viewerId,
      archived: archived,
      after: page.after,
      limit: page.limit + 1,
    );
    final (:items, :nextCursor) = _page(page, rows, (row) => row.id);
    final events = {
      for (final row in await _room.myWorkLastActivityEventsByBeaconIds(
        userId: viewerId,
        beaconIds: [for (final item in items) item.id],
        maximum: McpPeopleReads._maxLimit,
      ))
        if (row.event case final event?)
          row.beaconId: (
            type: event.type,
            createdAt: event.createdAt,
            target: activityLogTarget(
              type: event.type,
              beaconId: row.beaconId,
              factId: _logDiff(event.diffJson)['factCardId'],
            ),
          ),
    };
    final open = await _openTargets(agent, [
      for (final item in items) ...item.obligations.map((o) => o.target),
      for (final event in events.values) event.target,
    ]);
    return {
      'items': [
        for (final item in items)
          {
            'id': item.id,
            'title': _authored(item.title, item.authorId, item.authorName),
            'status': item.status.name,
            'obligations': [
              for (final obligation in item.obligations)
                _obligationView(obligation, open),
            ],
            'unseenCount': item.unseenCount,
            'lastEvent': switch (events[item.id]) {
              null => null,
              final event => {
                'type': BeaconActivityEventTypeBits.nameOf(event.type),
                'createdAt': event.createdAt.toUtc().toIso8601String(),
                'target': open(event.target),
              },
            },
          },
      ],
      'nextCursor': nextCursor,
    };
  }

  /// The obligations section of tentura_request_state.
  Future<_Json> _requestObligations(
    AuthenticatedAgent agent,
    String beaconId,
    _PageRequest page,
  ) async {
    final (:items, :nextCursor) = _page(
      page,
      await _beacons.liveObligations(
        viewerId: agent.user.id,
        beaconId: beaconId,
      ),
      (obligation) => obligation.receiptId,
    );
    final open = await _openTargets(agent, items.map((o) => o.target));
    return {
      'items': [
        for (final obligation in items) _obligationView(obligation, open),
      ],
      'nextCursor': nextCursor,
    };
  }

  AttentionCursor? _attentionCursor(_PageRequest page) => switch (page.after) {
    null => null,
    final String payload => switch (jsonDecode(payload)) {
      [final String at, final String id] => AttentionCursor(
        createdAt: DateTime.parse(at),
        id: id,
      ),
      _ => throw const FormatException('Invalid cursor'),
    },
  };

  String? _nextAttentionCursor(_PageRequest page, AttentionCursor? next) =>
      next == null
      ? null
      : _cursor(
          page.cursorDomain,
          page.grantId,
          jsonEncode([next.createdAt.toUtc().toIso8601String(), next.id]),
        );
}

final _captureKinds = {
  for (final kind in AttentionClearCaptureKind.values) kind.wireName: kind,
};

_Json _inboxView(AgentInboxItem item) => {
  'requestId': item.requestId,
  'status': item.status.name,
  'latestForwardAt': item.latestForwardAt.toUtc().toIso8601String(),
  'privateNote': item.privateNote,
  'tombstoneDismissedAt': item.tombstoneDismissedAt?.toUtc().toIso8601String(),
};

_Json _obligationView(
  AgentObligation obligation,
  _Json? Function(ActivityTarget?) open,
) => {
  'kind': obligation.event,
  'stepId': obligation.stepId,
  'target': open(obligation.target),
};

/// The event a receipt reports, named as tentura_attention names it.
String _receiptEventName(AttentionReceipt receipt) =>
    switch (receipt.presentationPayload['eventType']) {
      final String event when receipt.kind != NotificationKind.roomMention =>
        event,
      _ => receipt.kind.name,
    };

ActivityTarget? _receiptTarget(AttentionReceipt receipt) => receiptTarget(
  event: _receiptEventName(receipt),
  beaconId: receipt.beaconId,
  entityId: receipt.targetEntityId,
  stepId: receipt.coordinationItemId,
);

_Json _receiptEvent(
  AttentionReceipt receipt,
  _Json? Function(ActivityTarget?) open,
) => {
  'id': receipt.id,
  'type': _receiptEventName(receipt),
  'createdAt': receipt.createdAt.toUtc().toIso8601String(),
  'actorId': receipt.actorUserId,
  'target': open(_receiptTarget(receipt)),
  'obligation': receipt.isLiveObligation,
};

typedef _LogEvent = ({
  String id,
  int type,
  Object? createdAt,
  String? actorId,

  /// The words the actor wrote in this event. Text written by somebody else,
  /// such as the title of a ticked step, is left to the target.
  String? text,
  ActivityTarget? target,
});

/// One row of the app's Activity log projection.
_LogEvent _logEvent(_Json row) {
  if (row case {
    'id': final String id,
    'beaconId': final String beaconId,
    'type': final int type,
    'actorId': final String? actorId,
    'targetUserId': final String? userId,
    'coordinationItemId': final String? stepId,
    'diffJson': final String? diffJson,
  }) {
    final diff = _logDiff(diffJson);
    return (
      id: id,
      type: type,
      createdAt: row['createdAt'],
      actorId: actorId,
      text: switch (type) {
        BeaconActivityEventTypeBits.factPinned ||
        BeaconActivityEventTypeBits.factEdited => diff['factText'],
        BeaconActivityEventTypeBits.beaconPublished => diff['title'],
        BeaconActivityEventTypeBits.requestEdited => diff['to'],
        _ => null,
      },
      target: activityLogTarget(
        type: type,
        beaconId: beaconId,
        stepId: stepId,
        userId: userId,
        factId: diff['factCardId'],
      ),
    );
  }
  throw StateError('Invalid activity projection');
}

/// The text fields of a stored event diff.
Map<String, String> _logDiff(String? json) =>
    switch (json == null ? null : jsonDecode(json)) {
      final Map<String, Object?> diff => {
        for (final MapEntry(:key, :value) in diff.entries)
          if (value is String) key: value,
      },
      _ => const {},
    };
