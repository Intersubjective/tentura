/// Someone whose forward the viewer removed.
typedef ForwardRemovalPerson = ({String id, String displayName});

/// The server's answer about one removal of a forwarded item from Activity.
typedef ForwardRemoval = ({
  /// False when something newer has overtaken the removal: nothing changed.
  bool applied,

  /// Names this removal in a later «Not for me» or Undo.
  String? decisionId,

  /// Who forwarded the item to the viewer.
  List<ForwardRemovalPerson> forwarders,
});
