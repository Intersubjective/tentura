import 'package:injectable/injectable.dart';

import '../../data/repository/closure_repository.dart';
import '../entity/closure_outcome.dart';
import '../entity/closure_result.dart';
import '../entity/closure_state.dart';
import '../entity/confirmation_attribution.dart';

@singleton
final class ClosureCase {
  ClosureCase(this._repository);

  final ClosureRepository _repository;

  Future<ClosureState> fetchState(String beaconId) =>
      _repository.fetchState(beaconId);

  Future<ClosureResult?> fetchResultForViewer(String beaconId) =>
      _repository.fetchResultForViewer(beaconId);

  Future<void> saveOutcome({
    required String beaconId,
    required int expectedEpoch,
    required String helperId,
    required ClosureOutcome? outcome,
  }) => _repository.saveOutcome(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
    helperId: helperId,
    outcome: outcome,
  );

  Future<void> saveAuthorSplit({
    required String beaconId,
    required int expectedEpoch,
    required Map<String, int>? split,
  }) => _repository.saveAuthorSplit(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
    split: split,
  );

  Future<String?> toggleSupport({
    required String beaconId,
    required int expectedEpoch,
    required String targetId,
    required bool on,
  }) => _repository.toggleSupport(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
    targetId: targetId,
    on: on,
  );

  Future<void> done({required String beaconId, required int expectedEpoch}) =>
      _repository.done(beaconId: beaconId, expectedEpoch: expectedEpoch);

  Future<void> skip({required String beaconId, required int expectedEpoch}) =>
      _repository.skip(beaconId: beaconId, expectedEpoch: expectedEpoch);

  Future<void> setMark({
    required String beaconId,
    required int expectedEpoch,
    required String targetId,
    required bool on,
  }) => _repository.setMark(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
    targetId: targetId,
    on: on,
  );

  Future<void> saveStory({
    required String beaconId,
    required int expectedEpoch,
    required String body,
  }) => _repository.saveStory(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
    body: body,
  );

  Future<void> close(String beaconId) => _repository.close(beaconId);

  Future<void> closeNow({
    required String beaconId,
    required int expectedEpoch,
    required List<String> doneHelperIds,
    required ConfirmationAttribution attribution,
  }) async {
    if (doneHelperIds.isNotEmpty) {
      final offerTags = await _repository.fetchActiveOfferTags(beaconId);
      for (final helperId in doneHelperIds) {
        // ADR 0012 D12: keep the offer's order and send at most three tags.
        final slugs = (offerTags[helperId] ?? const <String>[])
            .toSet()
            .take(3)
            .toList();
        if (slugs.isEmpty) continue;
        try {
          await _repository.saveAcknowledgements(
            beaconId: beaconId,
            expectedEpoch: expectedEpoch,
            helperId: helperId,
            slugs: slugs,
            attribution: attribution,
          );
        } on Object {
          // Acknowledgements are optional: a rejected set (for example the
          // helper's three-tag cap already used by a co-committer) must never
          // block Finish now; closeNow below still surfaces real failures.
        }
      }
    }
    await _repository.closeNow(
      beaconId: beaconId,
      expectedEpoch: expectedEpoch,
    );
  }

  Future<void> extendClosure({
    required String beaconId,
    required int expectedEpoch,
  }) => _repository.extendClosure(
    beaconId: beaconId,
    expectedEpoch: expectedEpoch,
  );

  Future<void> reopen({
    required String beaconId,
    required int expectedEpoch,
  }) => _repository.reopen(beaconId: beaconId, expectedEpoch: expectedEpoch);
}
