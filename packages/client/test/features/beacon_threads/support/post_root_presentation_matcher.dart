import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/beacon_threads/ui/widget/post_root_pin_card.dart';

Matcher hasPostRootPresentation(String name) => isA<PostRootPinCard>().having(
  (card) => card.presentation.name,
  'presentation name',
  name,
);
