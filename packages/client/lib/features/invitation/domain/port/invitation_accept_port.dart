import '../entity/invite_preview.dart';

enum ExistingInviteAcceptance { accepted, requestLapsed }

/// Invite preview + accept-as-existing for authenticated users.
abstract class InvitationAcceptPort {
  Future<InvitePreview> fetchInvitePreview(String code);

  Future<ExistingInviteAcceptance> acceptExistingInvite(String code);
}

/// Authenticated previews for invitations with an attached Request.
abstract interface class RequestInvitePreviewPort
    implements InvitationAcceptPort {
  Future<InvitePreview> fetchRequestInvitePreview(
    String code,
    String requestId,
  );

  /// Records that the signed-in account opened the closed-Request dialog,
  /// which uses the invite up on the server.
  Future<void> recordClosedRequestOpened(String code, {String? requestId});
}
