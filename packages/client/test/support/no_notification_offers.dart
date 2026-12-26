import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';

/// Never offers notifications. The app's notification offer host needs an
/// offer case even in tests that are about something else.
class NoNotificationOffers extends Fake implements NotificationOfferCase {
  @override
  Stream<NotificationOfferTrigger> get moments => const Stream.empty();

  @override
  Future<bool> startSession({required String accountId}) async => false;

  @override
  void report(NotificationOfferTrigger trigger) {}
}
