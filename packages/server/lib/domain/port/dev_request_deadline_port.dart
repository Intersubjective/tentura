import 'package:tentura_root/domain/entity/beacon_status.dart';

typedef DevDeadlineRequest = ({
  String authorId,
  BeaconStatus status,
  DateTime? endAt,
});
typedef DevDeadlineNotice = ({
  String accountId,
  String kind,
  String? sourceEventKey,
});

abstract interface class DevRequestDeadlinePort {
  Future<DevDeadlineRequest?> lockRequest(String id);
  Future<void> setEndAt(String id, DateTime endAt);
  Future<List<DevDeadlineNotice>> notifications(String id);
}
