import 'package:tentura_server/domain/attention/attention_models.dart';

abstract interface class AttentionChannelDeliveryPort {
  Future<List<AttentionChannelDelivery>> claimDue({
    required String workerId,
    required DateTime now,
    required int limit,
  });

  /// Checks a claimed job against what its recipient may see right now. False
  /// ends the job for good, so it is neither sent nor retried.
  Future<bool> authorizeSend({
    required AttentionChannelDelivery job,
    required String workerId,
  });

  Future<void> markDelivered({required String id, required String workerId});

  Future<void> retryOrDeadLetter({
    required String id,
    required String workerId,
    required DateTime now,
    required Object error,
  });
}
