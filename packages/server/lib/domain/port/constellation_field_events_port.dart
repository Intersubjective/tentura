import 'package:tentura_root/domain/constellation/constellation_field_event.dart';
import 'package:tentura_server/domain/entity/gql_public/image_public_record.dart';

/// Recent public transitions on Requests still available to the viewer.
abstract interface class ConstellationFieldEventsPort {
  static const window = Duration(days: 7);

  Future<ConstellationFieldEvents<ImagePublicRecord>> fetchFieldEvents({
    required String viewerId,
  });
}
