// A rejected acknowledgement write (for example the three-tag cap already
// used by a co-committer) must never block Finish now.

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/confirmation_attribution.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';

final class _RejectingAckRepository implements ClosureRepository {
  final closeNowEpochs = <int>[];
  final ackHelpers = <String>[];

  @override
  Future<Map<String, List<String>>> fetchActiveOfferTags(
    String beaconId,
  ) async => const {
    'Uhelper1': ['a', 'b', 'c'],
    'Uhelper2': ['d'],
  };

  @override
  Future<void> saveAcknowledgements({
    required String beaconId,
    required int expectedEpoch,
    required String helperId,
    required List<String> slugs,
    required ConfirmationAttribution attribution,
  }) async {
    ackHelpers.add(helperId);
    throw Exception('Too many distinct acknowledgement tags for this helper');
  }

  @override
  Future<void> closeNow({
    required String beaconId,
    required int expectedEpoch,
  }) async => closeNowEpochs.add(expectedEpoch);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'closeNow still closes when acknowledgement writes are rejected',
    () async {
      final repo = _RejectingAckRepository();
      await ClosureCase(repo).closeNow(
        beaconId: 'Bbeacon',
        expectedEpoch: 3,
        doneHelperIds: const ['Uhelper1', 'Uhelper2'],
        attribution: ConfirmationAttribution.named,
      );
      expect(repo.ackHelpers, ['Uhelper1', 'Uhelper2']);
      expect(repo.closeNowEpochs, [3]);
    },
  );
}
