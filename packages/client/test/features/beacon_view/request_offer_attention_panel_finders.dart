import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';

Finder inOverview(Finder matching) => find.descendant(
  of: find.byType(BeaconNowSurface),
  matching: matching,
);

Finder get overviewOffer => inOverview(find.byType(HelpOfferTile));

Finder overviewText(String text) =>
    inOverview(find.text(text, findRichText: true));

Finder overviewButton(String label, {bool? enabled}) => find.ancestor(
  of: overviewText(label),
  matching: inOverview(
    find.byWidgetPredicate(
      (widget) =>
          widget is ButtonStyleButton &&
          (enabled == null || widget.enabled == enabled),
    ),
  ),
);

// The new panel copy is not in the generated localizations on the baseline.
// Match the exact user-facing count, allowing the eyebrow's visual casing.
Finder overviewOfferEyebrow(int count) => inOverview(
  find.textContaining(
    RegExp('^Offers? to review · $count\$', caseSensitive: false),
    findRichText: true,
  ),
);

Finder get overviewOfferCount => inOverview(
  find.textContaining(
    RegExp(r'^Offer(?:s)? to review\s*·', caseSensitive: false),
    findRichText: true,
  ),
);

Finder get overviewMoreOffers => inOverview(
  find.textContaining(
    RegExp(r'^\+?\d+ more · Review all$', caseSensitive: false),
    findRichText: true,
  ),
);
