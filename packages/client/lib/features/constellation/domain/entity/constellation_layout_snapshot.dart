import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:tentura_root/domain/constellation/constellation_anchor.dart';

part 'constellation_layout_snapshot.freezed.dart';

/// Saved coordinates have no live revision and can be previewed without writes.
@freezed
abstract class ConstellationLayoutSnapshot with _$ConstellationLayoutSnapshot {
  const factory ConstellationLayoutSnapshot({
    required String id,
    required int kind,
    required String reason,
    required DateTime createdAt,
    required Map<ConstellationAnchorTarget, ConstellationAnchorPosition>
    anchors,
    required Map<String, ({double xUnits, double yUnits})> magnets,
  }) = _ConstellationLayoutSnapshot;
}

/// What a «Save as favourite» did.
sealed class FavouriteSaveOutcome {
  const FavouriteSaveOutcome();
}

/// The favourite was saved and read back.
final class FavouriteSaved extends FavouriteSaveOutcome {
  const FavouriteSaved();
}

/// The server acknowledged the save, but the read after it failed or showed
/// another favourite, so the result is not known.
final class FavouriteSaveUncertain extends FavouriteSaveOutcome {
  const FavouriteSaveUncertain();
}

/// Nothing was saved.
final class FavouriteSaveFailed extends FavouriteSaveOutcome {
  const FavouriteSaveFailed();
}

/// Nothing was saved: the favourite is [currentId] ('' for none), not the one
/// the viewer agreed to replace, so the viewer must confirm again.
final class FavouriteChanged extends FavouriteSaveOutcome {
  const FavouriteChanged(this.currentId);

  final String currentId;
}
