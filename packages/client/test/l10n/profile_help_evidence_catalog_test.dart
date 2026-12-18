@TestOn('vm')
@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../support/profile_tier_copy.dart';

void main() {
  for (final language in ['en', 'ru']) {
    test(
      '$language catalog and generated localizations expose each help evidence message',
      () {
        final catalog =
            jsonDecode(File('l10n/app_$language.arb').readAsStringSync())
                as Map<String, dynamic>;
        final expected = <String, Matcher>{
          for (final tier in ProjectionTier.values) ...{
            '${_tierKey(tier)}Label': equals(
              profileTierCopy[language]![tier]!.label,
            ),
            '${_tierKey(tier)}Sentence': equals(
              profileTierCopy[language]![tier]!.sentence,
            ),
          },
          'profileHelpEvidencePrivacy': startsWith(
            personalViewPrefix[language]!,
          ),
        };
        final generated = _generatedMessages(lookupL10n(Locale(language)));
        for (final MapEntry(:key, value: match) in expected.entries) {
          expect(catalog[key], match, reason: 'app_$language.arb: $key');
          expect(
            generated[key],
            catalog[key],
            reason: 'Generated $language: $key',
          );
        }
      },
    );
  }
}

String _tierKey(ProjectionTier tier) =>
    'profileHelpTier${tier.name[0].toUpperCase()}${tier.name.substring(1)}';

Map<String, String> _generatedMessages(L10n l10n) => {
  'profileHelpTierOwnOutcomeLabel': l10n.profileHelpTierOwnOutcomeLabel,
  'profileHelpTierOwnOutcomeSentence': l10n.profileHelpTierOwnOutcomeSentence,
  'profileHelpTierNetworkOutcomeLabel': l10n.profileHelpTierNetworkOutcomeLabel,
  'profileHelpTierNetworkOutcomeSentence':
      l10n.profileHelpTierNetworkOutcomeSentence,
  'profileHelpTierOwnRoutingLabel': l10n.profileHelpTierOwnRoutingLabel,
  'profileHelpTierOwnRoutingSentence': l10n.profileHelpTierOwnRoutingSentence,
  'profileHelpTierNetworkSeedLabel': l10n.profileHelpTierNetworkSeedLabel,
  'profileHelpTierNetworkSeedSentence': l10n.profileHelpTierNetworkSeedSentence,
  'profileHelpEvidencePrivacy': l10n.profileHelpEvidencePrivacy,
};
