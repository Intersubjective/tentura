import '../exception.dart';
import 'beacon_entity.dart';

/// An absent field leaves the stored choice alone. A present null clears it.
final class BeaconHeroPatch {
  const BeaconHeroPatch() : icon = null, color = null;

  const BeaconHeroPatch._(this.icon, this.color);

  BeaconHeroPatch.copy(BeaconEntity source)
    : icon = (value: source.heroIconId),
      color = (value: source.heroColorId);

  static const icons = ['gear', 'sparkle', 'sun', 'heart', 'music'];
  static const colors = ['blue', 'green', 'orange', 'purple', 'yellow'];

  final ({String? value})? icon;
  final ({String? value})? color;

  factory BeaconHeroPatch.parse({
    ({Object? value})? icon,
    ({Object? value})? color,
  }) {
    ({String? value})? choice(({Object? value})? input, List<String> ids) {
      if (input == null) return null;
      final id = input.value;
      if (id is String? && (id == null || ids.contains(id))) return (value: id);
      throw const BeaconCreateException(description: 'Invalid hero choice');
    }

    return BeaconHeroPatch._(choice(icon, icons), choice(color, colors));
  }
}
