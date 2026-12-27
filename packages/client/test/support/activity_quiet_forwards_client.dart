// The viewer's Quiet list as the interface will meet it: the attention case
// over the real repository and Ferry chain, with only HTTP faked. The names on
// the wire come from QuietPageWire, shared with the server tests; the Dart
// members are named in [ActivityQuietClient] alone.

// The read is called dynamically: see [ActivityQuietClient].
// ignore_for_file: avoid_dynamic_calls

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';

import 'activity_quiet_forwards_contract.dart';

/// One item of a Quiet page as the client's domain tells it.
typedef KnownQuietItem = ({
  String beaconId,
  BeaconKind kind,
  DateTime at,
  List<({String id, String name})> senders,
  int totalDistinctSenders,
});

typedef KnownQuietPage = ({
  List<KnownQuietItem> items,
  int totalCount,
  String? nextCursor,
});

/// The one place that names the Dart members of the Quiet read, which mirror
/// those of the pinned zone:
///
/// * `AttentionCase.activityQuietForwards({cursor, limit})`, handed on to the
///   repository method of the same name
/// * the page: `items`, `totalCount`, `nextCursor`
/// * an item: `beaconId`, `kind`, `listPositionAt`, `senders`,
///   `totalDistinctSenders`
/// * a sender: `id`, `displayName`
///
/// It is called dynamically, so the suites compile (and fail on the missing
/// behaviour) before it exists. A client that calls them something else is
/// adapted here only.
class ActivityQuietClient {
  ActivityQuietClient(AttentionCase attention) : _it = attention;

  final dynamic _it;

  Future<KnownQuietPage> page({String? cursor, int? limit}) async {
    final Object? read;
    try {
      read = _it.activityQuietForwards;
    } on NoSuchMethodError {
      fail('the client cannot read the Quiet list yet');
    }
    final dynamic page =
        await (Function.apply(read! as Function, const [], {
              #cursor: ?cursor,
              #limit: ?limit,
            })
            as Future);
    return (
      items: [
        for (final dynamic item in page.items as Iterable)
          (
            beaconId: item.beaconId as String,
            kind: item.kind as BeaconKind,
            at: (item.listPositionAt as DateTime).toUtc(),
            senders: [
              for (final dynamic sender in item.senders as Iterable)
                (id: sender.id as String, name: sender.displayName as String),
            ],
            totalDistinctSenders: item.totalDistinctSenders as int,
          ),
      ],
      totalCount: page.totalCount as int,
      nextCursor: page.nextCursor as String?,
    );
  }
}

/// One item as the server words it; [senders] maps ids to names.
Map<String, Object?> wireQuietItem(
  String beaconId, {
  int kind = QuietPageWire.request,
  String at = '2026-12-20T08:00:00.000Z',
  Map<String, String> senders = const {'Usam000000001': 'Sam'},
  int? totalDistinctSenders,
}) => {
  '__typename': 'v2_ActivityQuietForward',
  QuietPageWire.beaconId: beaconId,
  QuietPageWire.kind: kind,
  QuietPageWire.listPositionAt: at,
  QuietPageWire.senders: [
    for (final MapEntry(key: id, value: name) in senders.entries)
      {
        '__typename': 'v2_ActivityQuietForwardSender',
        QuietPageWire.senderId: id,
        QuietPageWire.senderName: name,
      },
  ],
  QuietPageWire.totalDistinctSenders: totalDistinctSenders ?? senders.length,
};

/// The `data` of one answer to the Quiet read.
Map<String, dynamic> wireQuietPage(
  List<Map<String, Object?>> items, {
  int? totalCount,
  String? nextCursor,
}) => {
  '__typename': 'query_root',
  QuietPageWire.operation: {
    '__typename': 'v2_ActivityQuietForwardPage',
    QuietPageWire.totalCount: totalCount ?? items.length,
    QuietPageWire.nextCursor: nextCursor,
    QuietPageWire.items: items,
  },
};
