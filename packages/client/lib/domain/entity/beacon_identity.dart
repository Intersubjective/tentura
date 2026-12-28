import 'beacon.dart';
import 'image_entity.dart';

/// Resolved visual identity of a request: a photo, or else the neutral tile
/// carrying the author's cover choice.
sealed class BeaconIdentity {
  const BeaconIdentity();
}

final class BeaconIdentityPhoto extends BeaconIdentity {
  const BeaconIdentityPhoto(this.image);

  final ImageEntity image;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BeaconIdentityPhoto && image == other.image;

  @override
  int get hashCode => image.hashCode;
}

final class BeaconIdentityNeutral extends BeaconIdentity {
  const BeaconIdentityNeutral({this.icon, this.color});

  final CoverIcon? icon;
  final CoverColor? color;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BeaconIdentityNeutral &&
          icon == other.icon &&
          color == other.color;

  @override
  int get hashCode => Object.hash(icon, color);
}
