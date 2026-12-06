import '../preview.dart';
import 'package:tentura/design_system/components/tentura_avatar.dart';
import 'package:tentura/domain/entity/profile.dart';

@Preview(
  name: 'TenturaAvatar (medium)',
  group: commonWidgetsGroup,
  theme: previewThemeData,
)
Widget sampleTenturaAvatarMedium() => const TenturaAvatar.medium(
  profile: Profile(id: '1', displayName: 'Alex Rivera'),
);

@Preview(
  name: 'TenturaAvatar (big)',
  group: commonWidgetsGroup,
  theme: previewThemeData,
)
Widget sampleTenturaAvatarBig() => const TenturaAvatar.big(
  profile: Profile(id: '1', displayName: 'Alex Rivera'),
);
