import 'package:tentura/domain/entity/image_entity.dart';
import 'package:tentura_root/domain/constellation/constellation_field_event.dart';

/// The authorized transition read supplied by the Field's remote adapter.
final class ConstellationFieldEventsPort {
  const ConstellationFieldEventsPort(this.fetch);

  final Future<ConstellationFieldEvents<ImageEntity>> Function() fetch;
}
