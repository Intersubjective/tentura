import 'package:tentura/features/beacon_threads/data/repository/beacon_fact_card_repository.dart';
import 'package:tentura/ui/bloc/state_base.dart';

class MyFactsState extends StateBase {
  const MyFactsState({
    this.facts = const [],
    this.failed = false,
    super.status,
  });

  final List<BeaconSavedFact> facts;

  /// The list could not be loaded.
  final bool failed;
}
