import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'package:tentura/domain/capability/projection_tier.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';
import 'package:tentura/ui/l10n/l10n_ru.dart';

String probeTierLabel(Locale locale, ProjectionTier tier) =>
    '[${locale.languageCode} ${tier.name} label]';

String probeTierSentence(Locale locale, ProjectionTier tier) =>
    '[${locale.languageCode} ${tier.name} sentence]';

String probePrivacyNotice(Locale locale) =>
    '[${locale.languageCode} personal-view notice]';

// Declared here so the probe can override the expected API both before and
// after gen-l10n adds the new getters.
abstract interface class _HelpEvidenceTranslations {
  String get profileHelpTierOwnOutcomeLabel;
  String get profileHelpTierOwnOutcomeSentence;
  String get profileHelpTierNetworkOutcomeLabel;
  String get profileHelpTierNetworkOutcomeSentence;
  String get profileHelpTierOwnRoutingLabel;
  String get profileHelpTierOwnRoutingSentence;
  String get profileHelpTierNetworkSeedLabel;
  String get profileHelpTierNetworkSeedSentence;
  String get profileHelpEvidencePrivacy;
}

mixin _HelpEvidenceCopy on L10n implements _HelpEvidenceTranslations {
  Locale get _locale => Locale(localeName);

  @override
  String get profileHelpTierOwnOutcomeLabel =>
      probeTierLabel(_locale, ProjectionTier.ownOutcome);

  @override
  String get profileHelpTierOwnOutcomeSentence =>
      probeTierSentence(_locale, ProjectionTier.ownOutcome);

  @override
  String get profileHelpTierNetworkOutcomeLabel =>
      probeTierLabel(_locale, ProjectionTier.networkOutcome);

  @override
  String get profileHelpTierNetworkOutcomeSentence =>
      probeTierSentence(_locale, ProjectionTier.networkOutcome);

  @override
  String get profileHelpTierOwnRoutingLabel =>
      probeTierLabel(_locale, ProjectionTier.ownRouting);

  @override
  String get profileHelpTierOwnRoutingSentence =>
      probeTierSentence(_locale, ProjectionTier.ownRouting);

  @override
  String get profileHelpTierNetworkSeedLabel =>
      probeTierLabel(_locale, ProjectionTier.networkSeed);

  @override
  String get profileHelpTierNetworkSeedSentence =>
      probeTierSentence(_locale, ProjectionTier.networkSeed);

  @override
  String get profileHelpEvidencePrivacy => probePrivacyNotice(_locale);
}

class _English extends L10nEn with _HelpEvidenceCopy {}

class _Russian extends L10nRu with _HelpEvidenceCopy {}

class ProfileTierCopyDelegate extends LocalizationsDelegate<L10n> {
  const ProfileTierCopyDelegate();

  @override
  bool isSupported(Locale locale) => ['en', 'ru'].contains(locale.languageCode);

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture<L10n>(
    locale.languageCode == 'ru' ? _Russian() : _English(),
  );

  @override
  bool shouldReload(ProfileTierCopyDelegate old) => false;
}
