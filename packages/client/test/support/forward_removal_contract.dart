/// The spelling of the removal operations: the one place where the server and
/// the client tests take it from.
///
/// The names are free. Whoever builds the operations may spell them, their
/// arguments and their answers differently and changes them here only; every
/// suite asserts effects and never a name of its own. (The client's Dart
/// methods are called in one place too: `RemovalClient` in the client tests.)
///
/// Plain constants without package imports: the server tests may read a client
/// file only then.
library;

/// A V2 mutation and the single argument it is given.
typedef RemovalCall = ({String operation, String argument});

/// An MCP tool and the single argument it is given beside `operation_id`.
typedef RemovalTool = ({String tool, String argument});

abstract final class RemovalWire {
  /// Takes a forwarded Request or Post out of Activity.
  static const RemovalCall remove = (
    operation: 'forwardRemove',
    argument: 'beaconId',
  );

  /// Removes and says «Not for me» in one step.
  static const RemovalCall notForMe = (
    operation: 'forwardNotForMe',
    argument: 'beaconId',
  );

  /// Turns one removal into «Not for me».
  static const RemovalCall upgrade = (
    operation: 'forwardNotForMe',
    argument: 'decisionId',
  );

  /// Takes one removal back.
  static const RemovalCall undo = (
    operation: 'forwardRemovalUndo',
    argument: 'decisionId',
  );

  /// «Return to inbox» in the list of removed items.
  static const RemovalCall returnToInbox = (
    operation: 'forwardRemovalReturn',
    argument: 'beaconId',
  );

  static const List<RemovalCall> all = [
    remove,
    notForMe,
    upgrade,
    undo,
    returnToInbox,
  ];

  /// The optional second argument of [remove]: the viewer's private note.
  /// Left out (or null), the note stored before stays.
  static const note = 'privateNote';

  /// Answer: true when done, now or by an identical earlier call; false when
  /// something newer has overtaken the removal.
  static const applied = 'applied';

  /// Answer: the identity of the removal.
  static const decision = 'decisionId';

  /// Answer: the people whose forward was removed, for the snackbar.
  static const forwarders = 'forwarders';
  static const personId = 'id';
  static const personName = 'displayName';

  /// What [call] is asked for: only what its caller needs to know.
  static String selection(RemovalCall call) => switch (call) {
    remove ||
    notForMe => '$applied $decision $forwarders { $personId $personName }',
    upgrade => '$applied $decision',
    _ => applied,
  };

  /// [call] about [id], written out as a selection of the mutation root.
  /// A [note] is for [remove] only.
  static String field(RemovalCall call, String id, {String? note}) =>
      '${call.operation}(${call.argument}: "$id"'
      '${note == null ? '' : ', ${RemovalWire.note}: "$note"'}) '
      '{ ${selection(call)} }';

  /// [call] about [id], as a complete GraphQL document.
  static String text(RemovalCall call, String id) =>
      'mutation { ${field(call, id)} }';
}

/// The removal through MCP itself is `tentura_inbox_set_status`.
abstract final class RemovalTools {
  static const RemovalTool notForMe = (
    tool: 'tentura_inbox_not_for_me',
    argument: 'request_id',
  );
  static const RemovalTool upgrade = (
    tool: 'tentura_inbox_not_for_me',
    argument: 'decision_id',
  );
  static const RemovalTool undo = (
    tool: 'tentura_inbox_removal_undo',
    argument: 'decision_id',
  );

  static const List<RemovalTool> all = [notForMe, upgrade, undo];

  /// Output of a removal: its identity.
  static const decision = 'decisionId';
}
