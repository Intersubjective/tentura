// Forwarded items in Activity, for tests of taking them out of it.
//
// The whole app runs from its address to HTTP; [ForwardsServer] is the server
// behind it. It keeps the items as the real one does (server `ForwardRemoval`,
// `QuietForwards`), so what is on screen after a reload is what the app asked
// for. The names on the wire come from RemovalWire and QuietWire.

// The feedback host is called dynamically: see [offerQuietForwards].
// ignore_for_file: avoid_dynamic_calls, avoid_catching_errors

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_catch_up.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/inbox/ui/widget/post_attention_row.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/activity_quiet_forwards_client.dart';
import '../../support/activity_quiet_forwards_contract.dart';
import '../../support/forward_outcome_wire.dart';
import '../../support/forward_removal_contract.dart';
import '../../support/quiet_forwards_client.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_activity_wire.dart';
import '../../support/statement_app_harness.dart';
import 'posts_tab_wire_test_support.dart' show myPostsWireRow;

const activityPath = '/home/inbox';
const watchingPath = '/home/inbox/watching';
const dismissedPath = '/home/inbox/rejected';

typedef Forwarder = ({String id, String name});

const alexForwards = (id: 'Ualexforward1', name: 'Alex');
const sofiaForwards = (id: 'Usofiaforwar1', name: 'Sofia');

const _at = '2026-12-20T09:00:00.000Z';

/// The statuses of `inbox_item`.
const statusWaiting = 0;
const statusWatching = 1;
const statusDismissed = 2;

/// Something forwarded to the viewer, as the server stores it.
class ForwardedItem {
  ForwardedItem(
    this.id,
    this.title, {
    this.isPost = false,
    this.isOwn = false,
    this.isOver = false,
    this.isQuiet = false,
    this.status = statusWaiting,
    this.privateNote = '',
    this.preview = const [alexForwards],
    int? distinctSenders,
    List<Forwarder>? forwarders,
    this.events = const [],
    this.inviteId,
  }) : distinctSenders = distinctSenders ?? preview.length,
       forwarders = forwarders ?? preview;

  final String id;
  final String title;
  final bool isPost;

  /// Whether the viewer wrote it.
  final bool isOwn;

  /// Whether it has ended: its forward can no longer be removed.
  final bool isOver;

  /// Whether it reached the viewer by quiet forwards alone.
  bool isQuiet;
  final String? inviteId;
  int status;
  String privateNote;

  /// The senders its card is shown with, and how many there are.
  final List<Forwarder> preview;
  final int distinctSenders;

  /// Everybody whose forward a removal concerns, as its answer says.
  final List<Forwarder> forwarders;

  /// A Post's forward itself, among the events of its row.
  late bool arrived = isPost;

  /// Live events that are not the forward, newest first.
  List<LiveEvent> events;

  /// Whether its quiet forward is still unanswered.
  bool get waitsInQuiet =>
      isQuiet && (isPost ? arrived : status == statusWaiting);

  int get wireKind => isPost ? QuietWire.post : QuietWire.request;
}

/// A live event of an item: how the server names it, and what it says.
typedef LiveEvent = ({String id, String kind, String type, String text});

const _arrival = (
  id: 'Narrival',
  kind: 'newRelay',
  type: 'relayReceived',
  text: '',
);

/// The server's question whether to quiet somebody, put to one account.
typedef PendingOffer = ({String id, Forwarder from, int kind, String account});

/// Answers the operations of Activity, Watching and Dismissed.
class ForwardsServer {
  ForwardsServer(this._app, this.items) {
    final peer = _app.peer;
    final surroundings = activitySurroundings(
      rows: _feed,
      unread: (_) => _feed('').length,
    );
    peer.surroundings.addAll({
      ...surroundings,
      'activityOffers': _offers,
      QuietPageWire.operation: _quietPage,
      'activityAttention': _attentionOf,
      'postSummary': (PeerRequest request) =>
          _postSummary(_item('${request.variables['id']}')),
      'myPosts': (PeerRequest _) => [
        for (final item in items)
          if (item.isPost) _postSummary(item),
      ],
      'inbox_item': _inbox,
      'inbox_item_aggregate': (PeerRequest _) => {
        '__typename': 'inbox_item_aggregate',
        'aggregate': {
          '__typename': 'inbox_item_aggregate_fields',
          'count': _pinned.length,
        },
      },
      'InboxRoomContextBatch': const <Object?>[],
      'attentionMarkers': (PeerRequest _) => {
        '__typename': 'v2_AttentionMarkers',
        'unreadBeaconIds': _unreadRequests,
      },
      'attentionSurfaceSummary': (PeerRequest request) => {
        ...(surroundings['attentionSurfaceSummary']!
            as Map<String, Object?> Function(String))(request.account),
        'forYouDot': _feed('').isNotEmpty || _unreadRequests.isNotEmpty,
      },
      'myPendingAuthorInvites': (PeerRequest _) => [
        for (final item in items)
          if (item.inviteId != null && item.status == statusWaiting)
            {
              '__typename': 'PendingAuthorInvite',
              'inviteId': item.inviteId,
              'beaconId': item.id,
              'beaconTitle': item.title,
              'inviterId': maria.id,
              'sourcePostId': null,
              'note': '',
              'createdAt': _at,
            },
      ],
      'attentionClearSnapshot': (PeerRequest request) => {
        '__typename': 'v2_AttentionClearSnapshot',
        'snapshotToken': request.variables['beaconId'] ?? '',
        'receiptIds': [
          for (final event in _eventsOf(
            _item('${request.variables['beaconId']}'),
          ))
            event.id,
        ],
        'outcomeGeneration': 0,
        'decisionRevision': 0,
      },
      'attentionClear': _write(_clear),
      'update_inbox_item': (PeerRequest request) {
        statusWrites.add(request.variables);
        if (request.variables case {
          'beaconId': final String id,
          'status': final int status,
        }) {
          _hint(_item(id)..status = status);
        }
        return _write((_) => _updated)(request);
      },
      'beaconCantHelp': _write((arguments) {
        _item('${arguments['id']}').status = statusDismissed;
        return true;
      }),
      'postLeave': _write((_) => true),
      'beaconAuthorInviteDecline': _write(
        (arguments) => _answerInvite(arguments, 'declined', statusDismissed),
      ),
      'beaconAuthorInviteRevertDecline': _write(
        (arguments) => _answerInvite(arguments, 'pending', statusWaiting),
      ),
      RemovalWire.remove.operation: _write(_remove),
      RemovalWire.notForMe.operation: _write(_notForMe),
      RemovalWire.undo.operation: _write(_undo),
      'noisyWallEnabled': (PeerRequest _) async {
        await noisyWallGate?.future;
        return noisyWall;
      },
      'setNoisyWallEnabled': _write((arguments) {
        noisyWall = arguments['enabled'] == true;
        // Switching it on says yes to everything that was still open.
        if (noisyWall && !keepsStaleOffers) _allOffers.clear();
        return noisyWall;
      }),
      QuietWire.read.operation: (PeerRequest request) => {
        '__typename': 'v2_QuietForwards',
        QuietWire.offers: [
          for (final offer in _allOffers)
            if (offer.account == request.account)
              QuietPeer.offerRow(offer.id, offer.from.id, offer.kind),
        ],
        QuietWire.quiets: quiets,
      },
      QuietWire.accept.operation: _write((arguments) {
        final offer = _offerOf(arguments[QuietWire.accept.argument]);
        if (offer == null) return _notOpen;
        _allOffers.remove(offer);
        _hintAbout(offer.from);
        return {
          '__typename': 'v2_QuietForwards',
          QuietWire.applied: true,
          QuietWire.quiet: QuietPeer.quietRow(
            offer.from.id,
            offer.kind,
            QuietWire.accepted,
            '2099-01-01T00:00:00.000Z',
          ),
        };
      }),
      QuietWire.decline.operation: _write((arguments) {
        final offer = _offerOf(arguments[QuietWire.decline.argument]);
        if (offer == null) return _notOpen;
        withdrawOffers(offer.from);
        _hintAbout(offer.from);
        return {'__typename': 'v2_QuietForwards', QuietWire.applied: true};
      }),
      QuietWire.quietManually.operation: _write((arguments) {
        _allOffers.removeWhere(
          (offer) =>
              offer.from.id == arguments[QuietWire.quietManually.argument],
        );
        return {
          '__typename': 'v2_QuietForwards',
          QuietWire.changeId: quietChange,
        };
      }),
      QuietWire.undoManual.operation: _write(
        (_) => {'__typename': 'v2_QuietForwards', QuietWire.applied: true},
      ),
      QuietWire.showAsUsual.operation: _write((arguments) {
        final sender = '${arguments[QuietWire.showAsUsual.argument]}';
        setQuiets([
          for (final quiet in quiets)
            if (quiet[QuietWire.senderId] != sender) quiet,
        ], about: sender);
        return {'__typename': 'v2_QuietForwards', QuietWire.applied: true};
      }),
    });
  }

  static const _updated = {
    '__typename': 'inbox_item_mutation_response',
    'affected_rows': 1,
  };

  final StatementApp _app;
  final List<ForwardedItem> items;

  /// Every write the app asked for, with the arguments that have a value.
  final writes = <({String operation, Map<String, Object?> arguments})>[];

  /// The variables of every direct change of an inbox item's status.
  final statusWrites = <Map<String, dynamic>>[];

  /// The viewer's active quiets, as rows of [QuietPeer.quietRow].
  List<Map<String, Object?>> quiets = const [];

  final _allOffers = <PendingOffer>[];

  /// The offers the server lists for the first account, in their order.
  List<PendingOffer> get offers => [
    for (final offer in _allOffers)
      if (offer.account == accountA.id) offer,
  ];

  /// Whether the viewer has their ignored forwards quieted without a question.
  bool noisyWall = false;

  /// While set, that setting is asked for but not answered.
  Completer<void>? noisyWallGate;

  /// Set when offers are still listed although the setting is on.
  bool keepsStaleOffers = false;

  /// How many removals of one person's forwards lead to an offer about them.
  int? removalsUntilOffer;

  /// Set when no hint of the server reaches the app.
  bool hintsAreLost = false;

  /// The cursor of every page of the Quiet list the app asked for.
  final quietCursors = <String?>[];

  static const quietPageSize = 20;

  static String quietCursorAfter(ForwardedItem item) =>
      '2026-12-20T09:00:00.000000Z|${item.id}';

  /// While set, writes reach the server but are not answered.
  Completer<void>? gate;

  /// Writes the server refuses.
  final refused = <String>{};

  /// The error code [refused] writes are answered with.
  int refusalCode = 1002;

  /// Set when something newer has overtaken every removal.
  bool overtaken = false;

  /// What quieting a sender by hand answers; null when they already were.
  String? quietChange = 'Cquiet0000001';

  final _decisions =
      <String, ({ForwardedItem item, int status, String note, bool arrived})>{};

  /// The writes about removal and quiet, and those a removal must not be
  /// mistaken for. Marking things as seen is none of them.
  List<({String operation, Map<String, Object?> arguments})> get decisions => [
    for (final write in writes)
      if (!write.operation.startsWith('attentionMark')) write,
  ];

  List<Map<String, Object?>> asked(RemovalCall call) => [
    for (final write in writes)
      if (write.operation == call.operation) write.arguments,
  ];

  List<Map<String, Object?>> askedQuiet(QuietCall call) => [
    for (final write in writes)
      if (write.operation == call.operation) write.arguments,
  ];

  /// Every write about offers and quiets, by operation.
  List<String> get quietWrites => [
    for (final write in writes)
      if (QuietWire.mutations.any((call) => call.operation == write.operation))
        write.operation,
  ];

  /// Lists an offer to quiet [from]; no session is told.
  PendingOffer addOffer(
    Forwarder from, {
    Profile to = accountA,
    int kind = QuietWire.request,
  }) {
    final offer = (
      id: 'Qoffer-${from.name}-${to.id}-$kind',
      from: from,
      kind: kind,
      account: to.id,
    );
    _allOffers.add(offer);
    return offer;
  }

  /// Stops listing the offers about [from]; no session is told.
  void withdrawOffers(Forwarder from) =>
      _allOffers.removeWhere((offer) => offer.from == from);

  PendingOffer? _offerOf(Object? id) =>
      _allOffers.where((offer) => offer.id == id).firstOrNull;

  static const _notOpen = <String, Object?>{
    '__typename': 'v2_QuietForwards',
    QuietWire.applied: false,
    QuietWire.quiet: null,
  };

  void _hintAbout(Forwarder person) => scheduleMicrotask(
    () => hint(RealtimeEntityKind.contact, person.id),
  );

  ForwardedItem _item(String id) => items.firstWhere(
    (item) => item.id == id,
    orElse: () => throw const PeerRejection(1002),
  );

  Iterable<ForwardedItem> get _pinned => items.where(
    (item) => !item.isPost && !item.isQuiet && item.status == statusWaiting,
  );

  /// The Requests that light the Activity tab: a usual forward does, a quiet
  /// one only through some other event.
  List<String> get _unreadRequests => [
    for (final item in items)
      if (!item.isPost && (_pinned.contains(item) || item.events.isNotEmpty))
        item.id,
  ];

  static List<LiveEvent> _eventsOf(ForwardedItem item) => [
    // A quiet forward is no event of its item.
    if (item.arrived && !item.isQuiet) _arrival,
    ...item.events,
  ];

  FutureOr<Object?> Function(PeerRequest) _write(
    Object? Function(Map<String, Object?> arguments) act,
  ) => (request) async {
    final operation = request.field.name.value;
    final arguments = {
      for (final argument in request.field.arguments)
        if (switch (argument.value) {
              VariableNode(:final name) => request.variables[name.value],
              NullValueNode() => null,
              StringValueNode(:final value) => value,
              final other => printNode(other),
            }
            case final Object value)
          argument.name.value: value,
    };
    writes.add((operation: operation, arguments: arguments));
    await gate?.future;
    if (refused.contains(operation)) throw PeerRejection(refusalCode);
    return act(arguments);
  };

  Object? _remove(Map<String, Object?> arguments) {
    final item = _item('${arguments[RemovalWire.remove.argument]}');
    if (item.isOver) throw const PeerRejection(1002);
    final id = 'Dremoval${_decisions.length + 1}';
    _decisions[id] = (
      item: item,
      status: item.status,
      note: item.privateNote,
      arrived: item.arrived,
    );
    item.arrived = false;
    if (!item.isPost) item.status = statusDismissed;
    if (arguments[RemovalWire.note] case final String note) {
      item.privateNote = note;
    }
    if (_decisions.length == removalsUntilOffer) addOffer(item.preview.single);
    _hint(item);
    return _removal(id, item);
  }

  Object? _notForMe(Map<String, Object?> arguments) {
    final id = '${arguments[RemovalWire.upgrade.argument]}';
    final decision = _decisions[id];
    if (decision == null) throw const PeerRejection(1002);
    return overtaken ? _tooLate : _removal(id, decision.item);
  }

  Object? _undo(Map<String, Object?> arguments) {
    final id = '${arguments[RemovalWire.undo.argument]}';
    final decision = _decisions[id];
    if (decision == null) throw const PeerRejection(1002);
    if (overtaken) return _tooLate;
    decision.item
      ..status = decision.status
      ..privateNote = decision.note
      ..arrived = decision.arrived;
    if (removalsUntilOffer != null) {
      withdrawOffers(decision.item.preview.single);
    }
    _hint(decision.item);
    return {..._tooLate, RemovalWire.applied: true, RemovalWire.decision: id};
  }

  static const _tooLate = <String, Object?>{
    '__typename': 'v2_ForwardRemoval',
    RemovalWire.applied: false,
    RemovalWire.decision: null,
    RemovalWire.forwarders: <Object?>[],
  };

  static Map<String, Object?> _removal(String id, ForwardedItem item) => {
    '__typename': 'v2_ForwardRemoval',
    RemovalWire.applied: true,
    RemovalWire.decision: id,
    RemovalWire.forwarders: [
      for (final person in item.forwarders)
        {
          '__typename': 'v2_ForwardRemovalPerson',
          RemovalWire.personId: person.id,
          RemovalWire.personName: person.name,
        },
    ],
  };

  Object? _clear(Map<String, Object?> arguments) {
    final item = _item('${arguments['snapshotToken']}');
    final cleared = [for (final event in _eventsOf(item)) event.id];
    if (!item.isQuiet) item.arrived = false;
    item.events = const [];
    return {
      '__typename': 'v2_AttentionClearResult',
      'operationId': arguments['operationId'],
      'appliedReceiptIds': cleared,
      'skippedReceiptIds': const <String>[],
      'deniedReceiptIds': const <String>[],
      'status': 'complete',
    };
  }

  Object? _answerInvite(
    Map<String, Object?> arguments,
    String answer,
    int status,
  ) {
    final item = items.firstWhere(
      (item) => item.inviteId == arguments['inviteId'],
      orElse: () => throw const PeerRejection(1002),
    )..status = status;
    return {
      '__typename': 'AuthorInviteResult',
      'inviteId': item.inviteId,
      'beaconId': item.id,
      'status': answer,
    };
  }

  /// The hints the server sends the viewer's sessions after a change.
  void _hint(ForwardedItem item) => scheduleMicrotask(() {
    hint(RealtimeEntityKind.inboxItem, item.id);
    hint(RealtimeEntityKind.notification, accountA.id);
  });

  /// One hint of the server that something has changed.
  void hint(RealtimeEntityKind kind, String id) {
    if (hintsAreLost) return;
    _app.realtime.emitChange(
      RealtimeEntityChange(
        kind: kind,
        aggregateId: id,
        operation: RealtimeOperation.update,
        source: RealtimeChangeSource.serverInvalidation,
      ),
    );
  }

  /// Replaces the active quiets and tells the viewer's sessions so.
  void setQuiets(List<Map<String, Object?>> rows, {required String about}) {
    quiets = rows;
    scheduleMicrotask(() => hint(RealtimeEntityKind.contact, about));
  }

  // --- readings ----------------------------------------------------------

  Object? _offers(PeerRequest request) {
    final only = request.variables['beaconId'];
    final rows = [
      for (final item in _pinned)
        if (only == null || only == item.id) item,
    ];
    return {
      '__typename': 'v2_ActivityOfferPage',
      'totalCount': _pinned.length,
      'nextCursor': null,
      'items': [
        for (final item in rows)
          {
            '__typename': 'v2_ActivityOfferSortRow',
            'beaconId': item.id,
            'listPositionAt': _at,
            'effectiveActivityAt': _at,
            'latestForwardAt': _at,
            'unseen': false,
            'eventTotal': item.events.length,
            'eventUnseenCount': item.events.length,
            'inviteId': item.inviteId,
            'declinedInvite': false,
            'eventsPreview': [
              for (final event in item.events) _event(item, event),
            ],
          },
      ],
    };
  }

  Object? _quietPage(PeerRequest request) {
    final cursor = request.variables[QuietPageWire.cursor] as String?;
    quietCursors.add(cursor);
    final all = [
      for (final item in items)
        if (item.waitsInQuiet) item,
    ];
    final start = cursor == null
        ? 0
        : all.indexWhere((item) => quietCursorAfter(item) == cursor) + 1;
    if (cursor != null && start == 0) throw const PeerRejection(1002);
    final page = all.skip(start).take(quietPageSize).toList();
    return wireQuietPage(
      [
        for (final item in page)
          wireQuietItem(
            item.id,
            kind: item.wireKind,
            at: _at,
            senders: {
              for (final person in item.preview) person.id: person.name,
            },
            totalDistinctSenders: item.distinctSenders,
          ),
      ],
      totalCount: all.length,
      nextCursor: start + page.length < all.length
          ? quietCursorAfter(page.last)
          : null,
    )[QuietPageWire.operation];
  }

  Object? _attentionOf(PeerRequest request) {
    final item = _item('${request.variables['beaconId']}');
    final events = _eventsOf(item);
    return {
      '__typename': 'v2_ActivityBeaconAttention',
      'beaconId': item.id,
      'eventTotal': events.length,
      'unseenCount': events.length,
      'latestAt': _at,
      'nextCursor': null,
      'events': [for (final event in events) _event(item, event)],
    };
  }

  static Map<String, Object?> _postSummary(ForwardedItem item) => {
    ...myPostsWireRow(
      id: item.id,
      excerpt: item.title,
      lastActivityAt: DateTime.parse(_at),
      expiresAt: DateTime.utc(2099),
    ),
    'replyCount': 0,
    'authorId': maria.id,
    'authorName': maria.displayName,
    'forwardedByName': item.preview.firstOrNull?.name,
  };

  List<ActivityRow> _feed(String _) => [
    for (final item in items)
      // The pinned card already carries the events of its Request.
      if ((item.isPost || item.isQuiet || item.status != statusWaiting) &&
          _eventsOf(item).isNotEmpty)
        {
          ...attentionStreamRowWire(
            id: 'group-${item.id}',
            itemKind: 'requestActivity',
            beaconId: item.id,
            createdAt: _at,
            title: item.title,
            eventTotal: _eventsOf(item).length,
            eventUnseenCount: _eventsOf(item).length,
            eventsPreview: [
              for (final event in _eventsOf(item)) _event(item, event),
            ],
          ),
          'beaconKind': item.wireKind,
          'allowsForward': !item.isOver,
          'beaconAuthorId': item.isOwn ? accountA.id : maria.id,
          'postRootExcerpt': item.isPost ? item.title : null,
          'provenanceJson': _provenance(item),
        },
  ];

  static Map<String, dynamic> _event(ForwardedItem item, LiveEvent event) => {
    ...attentionStreamRowWire(
      id: event.id,
      itemKind: 'receipt',
      kind: event.kind,
      beaconId: item.id,
      createdAt: _at,
      title: event.text,
      beaconTitle: item.title,
      presentationPayloadJson: jsonEncode({
        'eventType': event.type,
        'personal': false,
        'excerpt': event.text,
      }),
    ),
    'body': event.text,
    'beaconKind': item.wireKind,
  };

  static String _provenance(ForwardedItem item) => jsonEncode({
    'senders': [
      for (final sender in item.preview)
        {
          'id': sender.id,
          'displayName': sender.name,
          'mr': 1,
          'imageId': null,
          'notePreview': '',
          'reasonSlugs': <String>[],
        },
    ],
    'totalDistinctSenders': item.distinctSenders,
    'strongestNotePreview': '',
  });

  Object? _inbox(PeerRequest request) {
    final wanted = switch (request.variables) {
      // Only what waits for the viewer is read by a list of ids.
      {'beaconIds': final List<dynamic> ids} => items.where(
        (item) => ids.contains(item.id) && item.status == statusWaiting,
      ),
      {'beaconId': final String id} => items.where((item) => item.id == id),
      _ => items,
    };
    return [
      for (final item in wanted)
        {
          '__typename': 'inbox_item',
          'beacon_id': item.id,
          'context': '',
          'forward_count': item.distinctSenders,
          'latest_forward_at': _at,
          'latest_note_preview': '',
          'status': item.status,
          'private_note': item.privateNote,
          'rejection_message': '',
          'before_response_terminal_at': null,
          'tombstone_dismissed_at': null,
          'inbox_provenance_data': _provenance(item),
          'beacon': _beacon(item),
        },
    ];
  }

  static Map<String, Object?> _beacon(ForwardedItem item) => {
    '__typename': 'beacon',
    'id': item.id,
    'cover_source': 0,
    'title': item.isPost ? '' : item.title,
    'description': '',
    'needs': '',
    'created_at': _at,
    'updated_at': _at,
    'status': 0,
    'tags': '',
    'beacon_images': const <Object?>[],
    'author': {
      '__typename': 'user',
      'id': maria.id,
      'display_name': maria.displayName,
      'description': '',
    },
    for (final aggregate in ['help_offers_aggregate', 'unanswered_help_offers'])
      aggregate: {'__typename': 'beacon_help_offer_aggregate'},
    'help_offers': const <Object?>[],
    'beacon_participants': const <Object?>[],
    'admitted_helpers_aggregate': {
      '__typename': 'beacon_admitted_helper_aggregate',
    },
    'is_discoverable': false,
    'kind': item.wireKind,
    'forward_policy': 1,
    'last_activity_at': _at,
    'viewer_can_forward': true,
    'can_read_content': true,
    'can_read_involvement': true,
    'can_read_admitted_helpers': true,
    'forward_edges': const <Object?>[],
  };
}

/// Runs [body] with the app open on [path], where the viewer has [items].
/// The callback `arrange` prepares the server and the signed-in app before that.
void forwardsTest(
  String description, {
  required List<ForwardedItem> Function() items,
  required Future<void> Function(Viewer viewer) body,
  String path = activityPath,
  Locale locale = const Locale('en'),
  Size size = tallPhone,
  double textScale = 1,
  List<Map<String, Object?>> quiets = const [],
  Future<void> Function(StatementApp app, ForwardsServer server)? arrange,
}) => statementTest(description, (tester, app) async {
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final semantics = tester.ensureSemantics();
  try {
    final server = ForwardsServer(app, items())..quiets = quiets;
    await arrange?.call(app, server);
    final viewer = Viewer._(tester, app, server, locale);
    await app.openAt(path, locale: locale);
    await body(viewer);
  } finally {
    semantics.dispose();
  }
});

/// The person using the app, by what they read and touch.
class Viewer {
  Viewer._(this.tester, this.app, this.server, this.locale);

  final WidgetTester tester;
  final StatementApp app;
  final ForwardsServer server;
  final Locale locale;

  L10n get l10n => lookupL10n(locale);

  bool get _russian => locale.languageCode == 'ru';
  String get notForMe => _russian ? 'Не для меня' : 'Not for me';
  String get undo => _russian ? 'Отменить' : 'Undo';
  String lessFrom(String name) =>
      _russian ? 'Реже от $name' : 'Less from $name';
  String get couldNotUndo => _russian ? 'Не удалось отменить' : 'Couldn’t undo';

  Finder title(ForwardedItem item) =>
      find.textContaining(item.title, findRichText: true);

  /// The × of the forwards on screen. A Post row has one × for everything, so
  /// it is found by itself and not by its label.
  Finder get remove => server.items.first.isPost
      ? find.byKey(PostAttentionRow.dismissKey)
      : find.byTooltip(l10n.inboxDismissTooltip);

  /// Text inside the snack bar, where a finger reaches it.
  Finder inBar(String text) => find
      .descendant(of: find.byType(SnackBar), matching: find.text(text))
      .hitTestable();

  Future<void> press(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await app.settle();
  }

  /// Two taps before the app can draw the result of the first.
  Future<void> pressTwice(Finder target) async {
    expect(target, findsOneWidget);
    await tester.ensureVisible(target);
    await tester.pump();
    final at = tester.getCenter(target);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await app.settle();
  }

  /// Presses the only × and waits for what the app then offers.
  Future<void> removeOnly() async {
    await press(remove);
    expect(inBar(notForMe), findsOneWidget, reason: 'the removal feedback');
  }

  void expectShown(ForwardedItem item, {String? reason}) =>
      expect(title(item).hitTestable(), findsWidgets, reason: reason);

  void expectGone(ForwardedItem item, {String? reason}) =>
      expect(title(item), findsNothing, reason: reason);

  void expectNoRemovalActions() {
    expect(find.text(notForMe), findsNothing);
    expect(
      find.textContaining(_russian ? 'Реже от' : 'Less from'),
      findsNothing,
    );
  }

  /// Until every passing message is gone.
  Future<void> letMessagesPass() async {
    for (var second = 0; second < 30; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await app.settle();
  }

  /// Leaves the page and comes back, so that everything is read again.
  Future<void> reload() async {
    app.realtime.emitCatchUp(
      accountId: accountA.id,
      reason: RealtimeCatchUpReason.appResumed,
    );
    await app.settle(rounds: 20);
  }
}

/// Hands the Activity feedback host a question that is not about a removal,
/// as the quiet offer will be.
///
/// The one place that names the host's integration point: a member
/// `offerQuiet({required String text, required List<({String label,
/// VoidCallback onPressed})> actions})` of something in the production DI
/// graph. It is looked up by that member, not imported, so the suites compile
/// (and fail on the missing behaviour) before it exists. A host that calls it
/// something else, or takes the question in another form, is adapted here only.
void offerQuietForwards({
  required String text,
  required List<({String label, VoidCallback onPressed})> actions,
}) {
  for (final dynamic candidate in GetIt.I.findAll<Object>(
    inAllScopes: true,
    instantiateLazySingletons: true,
  )) {
    final Object? offer;
    try {
      offer = candidate.offerQuiet;
    } on NoSuchMethodError {
      continue;
    }
    if (offer is! Function) continue;
    Function.apply(offer, const [], {#text: text, #actions: actions});
    return;
  }
  fail('Activity has no feedback host that takes a quiet offer yet');
}
