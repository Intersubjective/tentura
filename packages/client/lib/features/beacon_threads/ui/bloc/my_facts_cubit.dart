import 'package:tentura/features/beacon_threads/domain/use_case/beacon_threads_case.dart';
import 'package:tentura/ui/bloc/state_base.dart';

import 'my_facts_state.dart';

export 'my_facts_state.dart';

/// The viewer's saved facts, newest first (plan D20).
class MyFactsCubit extends Cubit<MyFactsState> {
  MyFactsCubit({required BeaconThreadsCase threadsCase})
    : _case = threadsCase,
      super(const MyFactsState(status: StateStatus.isLoading));

  final BeaconThreadsCase _case;

  Future<void> load() async {
    try {
      final facts = await _case.savedFacts();
      if (!isClosed) emit(MyFactsState(facts: facts));
    } on Object {
      if (!isClosed) emit(const MyFactsState(failed: true));
    }
  }

  /// Throws when the server refuses; the row then stays.
  Future<void> unsave(String factCardId) async {
    await _case.unsaveFact(factCardId: factCardId);
    if (isClosed) return;
    emit(
      MyFactsState(
        facts: state.facts.where((f) => f.factCardId != factCardId).toList(),
      ),
    );
  }
}
