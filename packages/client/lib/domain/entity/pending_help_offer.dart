import 'package:tentura_root/domain/entity/beacon_status.dart';

const helpOfferBackupKind = 1;

/// The decision inputs shared by the desk and Request detail.
typedef HelpOfferDecision = ({
  bool backup,
  bool withdrawn,
  bool answered,
  bool admitted,
});

bool isActionablePendingOffer({
  required BeaconStatus status,
  required bool viewerCanAct,
  required HelpOfferDecision offer,
  required bool hasPendingBackupDecision,
}) =>
    viewerCanAct &&
    status.isOpenFamily &&
    !offer.withdrawn &&
    !offer.answered &&
    !offer.admitted &&
    (!offer.backup ||
        (hasPendingBackupDecision &&
            (status == BeaconStatus.open ||
                status == BeaconStatus.needsMoreHelp)));
