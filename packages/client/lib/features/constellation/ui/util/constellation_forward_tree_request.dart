import 'package:flutter/foundation.dart';

import 'constellation_viewer_request.dart';

/// One-shot request to open the Field in forward-tree mode (#774 31ve.6).
final class ConstellationForwardTreeRequest
    extends ConstellationViewerRequest<ConstellationForwardTreeRequestPayload> {
  ConstellationForwardTreeRequest._();

  static final instance = ConstellationForwardTreeRequest._();

  ConstellationForwardTreeRequestPayload? get pendingPayload => pending.value;

  set pendingPayload(ConstellationForwardTreeRequestPayload payload) =>
      request(payload);
}

/// Parameters for [ConstellationForwardTreeRequest.pendingPayload].
@immutable
final class ConstellationForwardTreeRequestPayload {
  const ConstellationForwardTreeRequestPayload({
    required this.beaconId,
    this.helpOffererId,
  });

  final String beaconId;

  /// When set, edges on paths to this help offerer use the thick help-path style
  /// (`ConstellationEdgeKind.helpBranch` on the scene).
  final String? helpOffererId;
}
