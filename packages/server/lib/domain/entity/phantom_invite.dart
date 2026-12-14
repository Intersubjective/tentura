const kPhantomInviteBatchLimit = 50;

enum PhantomInviteSkip { joining, merged, notFound }

typedef PhantomInviteShare = ({
  String id,
  String title,
  String authorId,
  String author,
});

final class PhantomInvite {
  const PhantomInvite.ready(
    this.phantomId,
    String inviteCode, {
    required this.created,
    this.share,
  }) : code = inviteCode,
       reason = null;

  const PhantomInvite.skipped(this.phantomId, PhantomInviteSkip skip)
    : code = null,
      reason = skip,
      created = false,
      share = null;

  final String phantomId;
  final String? code;
  final PhantomInviteSkip? reason;
  final bool created;
  final PhantomInviteShare? share;
}
