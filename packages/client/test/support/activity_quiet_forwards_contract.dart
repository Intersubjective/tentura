/// The spelling of the viewer's Quiet read: the one place where the server and
/// the client tests take it from.
///
/// The operation, its two arguments and the fields of the page and its items
/// are fixed by the specification. How one sender is spelled is free: whoever
/// builds the read may name those fields differently and changes them here only.
///
/// Plain constants without package imports: the server tests may read a client
/// file only then.
library;

abstract final class QuietPageWire {
  /// The V2 query and the name of the client's document for it.
  static const operation = 'activityQuietForwards';
  static const document = 'ActivityQuietForwards';

  static const cursor = 'cursor';
  static const limit = 'limit';

  /// Of the page.
  static const items = 'items';
  static const totalCount = 'totalCount';
  static const nextCursor = 'nextCursor';

  /// Of one item.
  static const beaconId = 'beaconId';

  /// [request] or [post].
  static const kind = 'kind';
  static const request = 0;
  static const post = 1;

  /// When the item first reached the viewer (ISO 8601).
  static const listPositionAt = 'listPositionAt';
  static const senders = 'senders';
  static const totalDistinctSenders = 'totalDistinctSenders';

  /// Of one sender.
  static const senderId = 'id';
  static const senderName = 'displayName';

  static const selection =
      '$totalCount $nextCursor '
      '$items { $beaconId $kind $listPositionAt $totalDistinctSenders '
      '$senders { $senderId $senderName } }';
}
