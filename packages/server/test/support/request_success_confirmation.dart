import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';

/// Null exercises legacy callers that omit the optional confirmation.
Future<void> closeRequest(
  ClosureCase closure, {
  required String authorId,
  required String beaconId,
  bool? successConfirmed,
}) {
  if (successConfirmed == null) {
    return closure.close(authorId: authorId, beaconId: beaconId);
  }
  return closure.close(
    authorId: authorId,
    beaconId: beaconId,
    successConfirmed: successConfirmed,
  );
}

typedef SuccessConfirmation = ({bool pending, bool published});

Future<SuccessConfirmation> readConfirmation(
  ClosureSuccessPort repository,
  String beaconId,
) => repository.successConfirmation(beaconId);
