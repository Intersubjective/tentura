import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/domain/exception.dart';

const mcpHeroFields = {
  'hero_icon_id': {'type': 'string', 'enum': BeaconHeroPatch.icons},
  'hero_color_id': {'type': 'string', 'enum': BeaconHeroPatch.colors},
};
const mcpEditableHeroFields = {
  'hero_icon_id': {
    'type': 'string',
    'enum': [...BeaconHeroPatch.icons, 'none'],
  },
  'hero_color_id': {
    'type': 'string',
    'enum': [...BeaconHeroPatch.colors, 'none'],
  },
};

BeaconHeroPatch readMcpHero(
  Map<String, Object?> args, {
  bool editable = false,
}) {
  ({Object? value})? read(String key) {
    if (!args.containsKey(key)) return null;
    final value = args[key];
    if (value == null) throw const FormatException('Expected hero ID');
    return (value: editable && value == 'none' ? null : value);
  }

  try {
    return BeaconHeroPatch.parse(
      icon: read('hero_icon_id'),
      color: read('hero_color_id'),
    );
  } on BeaconCreateException {
    throw const FormatException('Invalid hero ID');
  }
}
