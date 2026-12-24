@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_topo_backdrop.dart';

void main() {
  for (final (renderer, isWeb, usesSkwasm, callerOwnsImage) in const [
    ('native', false, false, true),
    ('CanvasKit', true, false, false),
    ('Skwasm', true, true, true),
  ]) {
    test(
      '$renderer: the ${callerOwnsImage ? 'caller' : 'shader'} owns the backdrop image',
      () {
        expect(
          backdropImageOwnedByCaller(isWeb: isWeb, usesSkwasm: usesSkwasm),
          callerOwnsImage,
        );
      },
    );
  }
}
