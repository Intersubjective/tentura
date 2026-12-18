import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/capability_tag.dart';
import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/capability/ui/widget/capability_tag_chip.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/capability_tag_presenter.dart';

import 'profile_screen_harness.dart';
import 'profile_tier_copy.dart';

const tierProfile = Profile(id: 'U-peer', displayName: 'Ada', myVote: 1);
const tierViewer = Profile(id: 'U-viewer', displayName: 'Viewer');

Finder helpHeading(L10n l10n) => find.text(l10n.profileCanHelpWith);

Finder helpCard(L10n l10n) => find.ancestor(
  of: helpHeading(l10n),
  matching: find.byType(TenturaTechCard),
);

final helpChips = find.byWidgetPredicate(
  (widget) => widget is CapabilityTagFilterChip || widget is PersonTagChip,
  description: 'existing capability chip',
);

Finder helpChip(L10n l10n, CapabilityTag tag) => inside(
  helpCard(l10n),
  find.ancestor(
    of: find.text(tag.labelOf(l10n), findRichText: true),
    matching: helpChips,
  ),
);

final detailsSheet = find.byType(BottomSheet);

Finder tierLabel(
  L10n l10n,
  Locale locale,
  CapabilityTag tag,
  ProjectionTier tier,
) => inside(helpChip(l10n, tag), tierLabelText(locale, tier));

Finder tierLabelText(Locale locale, ProjectionTier tier) => find.text(
  profileTierCopy[locale.languageCode]![tier]!.label,
  findRichText: true,
);

Finder tierSentence(Locale locale, ProjectionTier tier) => inside(
  detailsSheet,
  find.text(
    profileTierCopy[locale.languageCode]![tier]!.sentence,
    findRichText: true,
  ),
);

Finder personalViewNotice(Locale locale) => inside(
  detailsSheet,
  find.textContaining(
    RegExp('^${RegExp.escape(personalViewPrefix[locale.languageCode]!)}'),
    findRichText: true,
  ),
);

String renderedCopy(WidgetTester tester, Finder finder) =>
    tester.widget<RichText>(finder).text.toPlainText();
