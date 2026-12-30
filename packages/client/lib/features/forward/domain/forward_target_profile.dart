/// Which forward affordances apply to the beacon being forwarded.
enum ForwardTargetProfile {
  request,
  post,

  /// Inviting Post members to a Request budded from that Post: the picker
  /// lists the Post's invitable members only.
  postBudInvite;

  bool get _isRequest => this == request;

  bool get _isPostBudInvite => this == postBudInvite;

  bool get showsPersonalNotes => _isRequest || _isPostBudInvite;

  /// Notes are written on the rows; elsewhere in the send form.
  bool get showsNotesOnRows => _isPostBudInvite;

  bool get showsLineage => _isRequest;

  bool get showsAttribution => _isRequest;

  bool get nudgesOfferHelp => _isRequest;

  /// Saving a personal contact is independent of inviting to the publication.
  bool get offersAddPerson => !_isPostBudInvite;

  /// Only standalone Request forwarding accepts people without accounts.
  bool canSelectNewContact({required bool embedded}) => _isRequest && !embedded;

  bool get showsInviteNewPersonBar => !_isPostBudInvite;

  bool get showsTagChips => !_isPostBudInvite;

  /// The chain row and its view.
  bool get showsChain => !_isPostBudInvite;

  /// Whether suggested people leave the main list for their own section. The
  /// invite step has none, so it lists every member.
  bool get setsAsideLineage => !_isPostBudInvite;

  /// The picker's send footer and form.
  bool get showsSharedComposer => !_isPostBudInvite;
}
