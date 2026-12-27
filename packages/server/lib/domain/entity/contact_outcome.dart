/// How a forward contact ended: `beacon_forward_edge.contact_outcome`. The
/// codes are stored and written by SQL triggers too, so they never change.
/// Private to the server: a sender must not learn which one was recorded.
enum ContactOutcome {
  /// Offered help, forwarded on or answered in the Post.
  engaged(1),

  /// Said «Can't help», declined an author invitation or left the Post.
  cantHelp(2),

  /// Let the deadline pass. Historical: the deadline sweep now records one of
  /// the last three outcomes instead.
  ignored(3),

  /// Dismissed the Request without naming a reason.
  removed(4),
  notForMe(5),

  /// Opened the Request by the deadline and did not answer.
  openedAndSilent(6),

  /// Did not open it, but opened another item somebody else had forwarded.
  passedOver(7),

  /// Any other silence, and every silence about an opened Post.
  noEvidence(8);

  const ContactOutcome(this.code);

  final int code;
}
