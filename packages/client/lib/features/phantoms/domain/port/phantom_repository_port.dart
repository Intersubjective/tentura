import 'package:tentura_root/domain/constellation/constellation_anchor.dart';
import 'package:tentura_root/domain/effective_limits.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import '../entity/joiner_review.dart';
import '../entity/phantom.dart';
import '../entity/phantom_import.dart';

abstract interface class PhantomRepositoryPort {
  Future<String> create({
    required String name,
    String? emoji,
    ConstellationAnchorPosition? position,
  });

  Future<List<PhantomImportOutcome>> createBatch({
    required List<PhantomImportContact> rows,
    required bool keepContacts,
    required String clientOpId,
  });

  Future<EffectiveLimits> myEffectiveLimits();

  Future<void> update({
    required String id,
    required String name,
    String? emoji,
  });

  Future<Uri> forwardRequest({
    required String phantomId,
    required String beaconId,
    String? note,
    bool preapprove = false,
  });

  Future<void> delete({required String id});
  Future<String> addToMyMap({required String id});
  Future<String> inviteFromShared({required String id});
  Future<void> requestRemoval({required String id});
  Future<void> hideSharedEntry({required String id});
  Future<void> unhideSharedEntry({required String id});
  Future<List<SharedPhantomHiddenEntry>> fetchHiddenSharedEntries();
  Future<String> inviteEnsure({required String id});
  Future<String> inviteRotate({required String id});

  Future<void> link({required String phantomId, required String userId});
  Future<void> unmerge({
    required String phantomId,
    bool confirmTrustLoss = false,
    String? mergeId,
  });
  Future<void> hintDismiss({required String phantomId, required String userId});

  Future<JoinerReview> fetchJoinerReview();

  /// Records on the account that [review] was shown; proposals stay pending.
  Future<void> acknowledgeJoinerReview(JoinerReview review);
  Future<void> answerLinkProposal({required String id, required bool confirm});
  Future<void> removeFromMaps();

  Future<void> deleteTie(String id);

  Future<String> createTie({
    required String fromId,
    required String toId,
    required PhantomTieKind kind,
  });
}
