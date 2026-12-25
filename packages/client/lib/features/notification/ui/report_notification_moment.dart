import 'package:get_it/get_it.dart';

import '../domain/use_case/notification_offer_case.dart';

export '../domain/use_case/notification_offer_case.dart'
    show NotificationOfferTrigger;

/// Call once an action has succeeded and its own navigation is under way.
/// Does nothing where the app has not set up offers (isolated screens).
void reportNotificationMoment(NotificationOfferTrigger trigger) {
  if (GetIt.I.isRegistered<NotificationOfferCase>()) {
    GetIt.I<NotificationOfferCase>().report(trigger);
  }
}
