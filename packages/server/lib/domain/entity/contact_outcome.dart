/// How a forward contact ended: `beacon_forward_edge.contact_outcome`. The
/// codes are stored and written by SQL triggers too, so they never change.
/// Private to the server: a sender must not learn which one was recorded.
enum ContactOutcome {
  /// Offered help, forwarded on or answered in the Post.
  engaged(1),

  /// Said «Can't help», declined an author invitation or left the Post.
  cantHelp(2),

  /// Let the deadline pass.
  ignored(3),

  /// Dismissed the Request without naming a reason.
  removed(4),
  notForMe(5),
  openedAndSilent(6),
  passedOver(7),
  noEvidence(8);

  const ContactOutcome(this.code);

  final int code;
}
