import 'package:tentura/domain/entity/person_visibility_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/util/availability_presets.dart';
import 'package:tentura/features/profile/domain/exception.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import '../../domain/entity/person_forward_row.dart';

export 'package:tentura/ui/bloc/state_base.dart';

part 'person_forward_state.freezed.dart';

@freezed
abstract class PersonForwardState extends StateBase with _$PersonForwardState {
  const factory PersonForwardState({
    @Default('') String personId,
    Profile? person,
    @Default([]) List<PersonForwardRow> rows,
    String? selectedBeaconId,
    @Default('') String note,
    @Default(false) bool noteSkipped,
    String? lastDeliveredBeaconId,
    @Default(StateIsLoading()) StateStatus status,
    Object? loadError,
  }) = _PersonForwardState;

  const PersonForwardState._();

  PersonForwardRow? get selectedRow => selectedBeaconId == null
      ? null
      : rows.where((r) => r.beacon.id == selectedBeaconId).firstOrNull;

  bool get isPersonReachable {
    final recipient = person;
    return recipient != null && isReachable(recipient);
  }

  bool canSendOn(DateTime todayUtc) =>
      isPersonReachable &&
      (selectedRow?.isEligible ?? false) &&
      !(person?.availability.blocksNewRequestsOn(todayUtc) ?? false);

  bool get canSend => canSendOn(availabilityTodayUtc());

  bool get isPersonNotFound =>
      person == null && loadError is ProfileFetchException;

  bool get isRetryableLoadFailure =>
      person == null &&
      loadError != null &&
      loadError is! ProfileFetchException;
}
