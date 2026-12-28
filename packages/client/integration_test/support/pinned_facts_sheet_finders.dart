import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';

/// Looks only in the full facts sheet, not in Overview behind the route.
Finder inPinnedFactsSheet(L10n l10n, Finder matching) => find.descendant(
  of: find.ancestor(
    of: find.text(l10n.beaconFactsSheetTitle),
    matching: find.byType(TenturaSheetBody),
  ),
  matching: matching,
);
