import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/coordinates.dart';

import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/post_bud_result.dart';
import 'package:tentura/domain/port/op_id_port.dart';
import 'package:tentura/domain/port/post_bud_port.dart';

/// Budding a Request from a Post (plan C3/D1). Entry points that start a bud
/// check `kPostBuddingEnabled`; this case does not.
@singleton
final class PostBudCase {
  PostBudCase(this._port, this._opIds);

  final PostBudPort _port;

  final OpIdPort _opIds;

  /// One id per bud screen session, so repeated submits replay (plan D1).
  String newClientCommandId() => _opIds.newOpId();

  Future<PostBudResult> budFromPost({
    required String postId,
    required String clientCommandId,
    required String title,
    String? sourceMessageId,
    String? description,
    String? context,
    Coordinates? coordinates,
    DateTime? startAt,
    DateTime? endAt,
    String? tags,
    CoverIcon? heroIcon,
    CoverColor? heroColor,
    String? addressLabel,
    bool isDiscoverable = false,
    List<PostBudInvitee> invitees = const [],
    bool closePost = false,
    List<String> factIds = const [],
  }) => _port.budFromPost(
    postId: postId,
    sourceMessageId: sourceMessageId,
    clientCommandId: clientCommandId,
    title: title,
    description: description,
    context: context,
    coordinates: coordinates,
    startAt: startAt,
    endAt: endAt,
    tags: tags,
    heroIcon: heroIcon,
    heroColor: heroColor,
    addressLabel: addressLabel,
    isDiscoverable: isDiscoverable,
    invitees: invitees,
    closePost: closePost,
    factIds: factIds,
  );
}
