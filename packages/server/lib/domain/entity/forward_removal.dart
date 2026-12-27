/// Somebody whose forward a removal put aside.
typedef ForwardRemovalPerson = ({String id, String displayName});

/// One decision of a recipient to remove a forwarded item from Activity.
typedef ForwardRemoval = ({
  /// Opaque; names this decision and no later one.
  String decisionId,
  List<ForwardRemovalPerson> forwarders,
});
