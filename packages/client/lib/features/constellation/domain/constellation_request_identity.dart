import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';

import 'entity/constellation_field.dart';

/// The Request's cover for its marker on the Field; without one the marker is
/// neutral, whatever the Request needs.
Beacon constellationRequestAsIdentityBeacon(ConstellationRequest request) {
  final coverImage = request.coverImage;
  return Beacon.empty.copyWith(
    id: request.id,
    title: request.title,
    author: Profile(id: request.authorId),
    coverSource: request.coverSource,
    coverThumb: request.coverThumb,
    coverImageId: coverImage?.key,
    images: [?coverImage],
    heroIcon: CoverIcon.values.asNameMap()[request.heroIconId],
    heroColor: CoverColor.values.asNameMap()[request.heroColorId],
  );
}
