import 'package:tentura_root/domain/entity/localizable.dart';

import 'package:tentura/domain/exception/generic_exception.dart';

/// Whether the server accepted the offer write, independently of reloading it.
sealed class HelpOfferSubmission {
  const HelpOfferSubmission();
}

final class HelpOfferAccepted extends HelpOfferSubmission {
  const HelpOfferAccepted();
}

final class HelpOfferRefused extends HelpOfferSubmission {
  const HelpOfferRefused({this.error, this.canRetry = true});

  static const closedError = RemoteApiException('beaconNotOpen', code: '1500');
  static const closed = HelpOfferRefused(error: closedError, canRetry: false);

  final LocalizableException? error;
  final bool canRetry;
}
