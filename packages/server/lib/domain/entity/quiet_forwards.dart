import 'beacon_kind.dart';

/// Why somebody's forwards are quiet.
enum QuietSource {
  /// "Quiet automatically" was on when they kept going unnoticed.
  automatic,

  /// The viewer said yes to a `QuietOffer`.
  acceptedOffer,

  /// The viewer's own doing. Only they end it.
  manual,
}

/// The question whether to deliver the forwards of one `kind` from `senderId`
/// quietly.
typedef QuietOffer = ({String id, String senderId, BeaconKind kind});

/// Forwards of `senderId` the viewer now gets quietly. A manual quiet covers
/// every kind (null) and has no end.
typedef ActiveQuiet = ({
  String senderId,
  BeaconKind? kind,
  QuietSource source,
  DateTime startedAt,
  DateTime? endsAt,
});

/// What one viewer may know about their quiet forwards. Nobody else may.
typedef QuietForwards = ({List<QuietOffer> offers, List<ActiveQuiet> quiets});
