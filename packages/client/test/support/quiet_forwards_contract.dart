/// The spelling of the quiet-forwards operations and hints: the one place
/// where the server and the client tests take it from.
///
/// The names are free. Whoever builds the operations may spell them, their
/// arguments and their answers differently and changes them here only; every
/// suite asserts effects and never a name of its own. (The client's Dart
/// members are named in one place too: `QuietClient` in the client tests.)
///
/// Plain constants without package imports: the server tests may read a client
/// file only then.
library;

/// A V2 operation, the single argument it is given and the name of the
/// client's document for it.
typedef QuietCall = ({String operation, String? argument, String document});

abstract final class QuietWire {
  /// The viewer's own pending offers and active quiets. The only query.
  static const QuietCall read = (
    operation: 'silencedForwards',
    argument: null,
    document: 'SilencedForwards',
  );

  static const QuietCall accept = (
    operation: 'silencedForwardsAcceptOffer',
    argument: 'offerId',
    document: 'SilencedForwardsAcceptOffer',
  );
  static const QuietCall decline = (
    operation: 'silencedForwardsDeclineOffer',
    argument: 'offerId',
    document: 'SilencedForwardsDeclineOffer',
  );

  /// The viewer quiets a sender by hand.
  static const QuietCall quietManually = (
    operation: 'silencedForwardsSilenceSender',
    argument: 'senderId',
    document: 'SilencedForwardsSilenceSender',
  );
  static const QuietCall undoManual = (
    operation: 'silencedForwardsUndoSilenceSender',
    argument: 'changeId',
    document: 'SilencedForwardsUndoSilenceSender',
  );
  static const QuietCall showAsUsual = (
    operation: 'silencedForwardsShowAsUsual',
    argument: 'senderId',
    document: 'SilencedForwardsShowAsUsual',
  );

  static const List<QuietCall> mutations = [
    accept,
    decline,
    quietManually,
    undoManual,
    showAsUsual,
  ];
  static const List<QuietCall> all = [read, ...mutations];

  /// Of [read].
  static const offers = 'offers';
  static const quiets = 'silenced';

  /// Of one offer; [senderId] and [kind] also of one quiet.
  static const offerId = 'id';
  static const senderId = 'senderId';

  /// [request] or [post]. Null for a quiet that covers both; such a quiet may
  /// just as well be answered as one row per kind.
  static const kind = 'kind';
  static const request = 0;
  static const post = 1;

  /// Of one quiet: why it is quiet, and when it ends by itself (ISO 8601 with
  /// an offset; null when it does not).
  static const source = 'source';
  static const endsAt = 'endsAt';
  static const automatic = 'automatic';
  static const accepted = 'accepted';
  static const manual = 'manual';

  /// Of every mutation but [quietManually]: false when the offer is no longer
  /// open or there was nothing to undo.
  static const applied = 'applied';

  /// Of [accept]: the quiet it led to; null when not applied.
  static const quiet = 'silenced';

  /// Of [quietManually]: what [undoManual] takes back; may be null when the
  /// call changed nothing that could be taken back.
  static const changeId = 'changeId';

  static const _quietFields = '$senderId $kind $source $endsAt';

  static String _selection(QuietCall call) => switch (call) {
    read => '$offers { $offerId $senderId $kind } $quiets { $_quietFields }',
    accept => '$applied $quiet { $_quietFields }',
    quietManually => changeId,
    _ => applied,
  };

  /// [call] about [id], as a complete GraphQL document.
  static String text(QuietCall call, [String? id]) =>
      '${call == read ? 'query' : 'mutation'} { ${call.operation}'
      '${call.argument == null ? '' : '(${call.argument}: "$id")'} '
      '{ ${_selection(call)} } }';
}

/// The realtime hint that tells the viewer's sessions to read again. It says
/// that something changed and never what.
abstract final class QuietHintWire {
  /// About offers and quiets. Its id is the sender they are about.
  static const state = 'contact';

  /// About «quiet automatically».
  static const preference = 'contact';

  static const event = 'update';

  /// All a hint may carry on its way to the sockets.
  static const fields = {'entity', 'id', 'event', 'actor_user_id', 'user_ids'};

  /// What a socket of the viewer receives.
  static Map<String, Object?> frame({
    required String entity,
    required String id,
    required String? actor,
  }) => {
    'type': 'subscription',
    'path': 'entity_changes',
    'payload': {
      'entity': entity,
      'id': id,
      'event': event,
      'actor_user_id': actor,
    },
  };
}
