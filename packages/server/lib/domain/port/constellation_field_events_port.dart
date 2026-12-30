import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';

/// Public events on Requests still available to the viewer.
abstract interface class ConstellationFieldEventsPort {
  static const window = Duration(days: 7);

  /// Legacy rolling, capped transitions, independent of Dashboard marks.
  Future<ConstellationFieldEvents<ImagePublicRecord>> fetchFieldEvents({
    required String viewerId,
  });

  /// All unread joinable publications and eligible transitions for the actor.
  Future<List<ConstellationFieldEvent<ImagePublicRecord>>>
  fetchUnreadDashboardEvents();
}
