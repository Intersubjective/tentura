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

  Future<void>? _loading;

  /// The answer now awaited may be out of date; ask again after it.
  bool _outdated = false;

  /// Loads or refreshes the list. A list already shown stays until the new one
  /// arrives, and survives a failed refresh.
  Future<void> load() {
    // One request at a time: the transport answers an identical request made
    // meanwhile with the pending, older answer.
    _outdated = true;
    return _loading ??= _fetch();
  }

  Future<void> _fetch() async {
    if (state.error != null) {
      emit(const MyFactsState(status: StateStatus.isLoading));
    }
    while (_outdated && !isClosed) {
      _outdated = false;
      try {
        final facts = await _case.savedFacts();
        if (!_outdated && !isClosed) emit(MyFactsState(facts: facts));
      } on Object catch (e) {
        if (!_outdated && !isClosed && state.facts.isEmpty) {
          emit(MyFactsState(error: e));
        }
      }
    }
    _loading = null;
  }

  /// Throws when the server refuses; the row then stays.
  Future<void> unsave(String factCardId) async {
    await _case.unsaveFact(factCardId: factCardId);
    if (isClosed) return;
    // A list asked for before the removal may still name the fact.
    if (_loading != null) _outdated = true;
    emit(
      MyFactsState(
        facts: state.facts.where((f) => f.factCardId != factCardId).toList(),
      ),
    );
  }
}
