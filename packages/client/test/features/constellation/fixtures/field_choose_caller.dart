import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_selection_cubit.dart';
import 'package:tentura/features/constellation/ui/util/field_arranging_browser_back_sync.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

// Keep the new public contract at this boundary so all tests still load on a
// client without Choose. There is deliberately no fallback picker or result.
typedef FieldPicks = Set<ConstellationAnchorTarget>;

Future<FieldPicks?> beginFieldChoose(
  ConstellationSelectionCubit selection,
  FieldPicks initial,
) {
  try {
    return (selection as dynamic).beginChoose(initial) as Future<FieldPicks?>;
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    fail(
      'The Field cannot yet begin a cancellable Choose with caller targets.',
    );
  }
}

FieldPicks? pendingFieldPicks(ConstellationSelectionCubit selection) =>
    (selection.state as dynamic).chooseTargets as FieldPicks?;

void confirmFieldChoose(ConstellationSelectionCubit selection) {
  (selection as dynamic).confirmChoose();
}

// The VM adapter is a no-op. Drive the real sync from every emission, including
// those where a pop changes only the sector or Choose, not the Arrange flag.
void bindFieldHistory(
  ConstellationSelectionCubit selection,
  FieldArrangingBrowserBackSync sync, {
  required void Function() onPop,
}) {
  bool choosing(ConstellationMultiSelection state) {
    try {
      return (state as dynamic).chooseTargets != null;
      // Pre-Choose clients can still run the Arrange-only scenarios.
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      return false;
    }
  }

  void update(ConstellationMultiSelection state) => sync.sync(
    arranging: state.arranging || choosing(state),
    onPopWhileArranging: onPop,
  );
  update(selection.state);
  final subscription = selection.stream.listen(update);
  addTearDown(subscription.cancel);
}
