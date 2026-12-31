import 'package:tentura/features/phantoms/domain/entity/phantom.dart';

import '../entity/constellation_anchor_projection.dart';
import '../entity/constellation_field.dart';

mixin ConstellationRepositoryPort {
  Future<ConstellationField> fetch({
    ConstellationFieldMembershipFilters membershipFilters =
        ConstellationFieldMembershipFilters.defaults,
    ConstellationProjection projection = ConstellationProjection.full,
  });
}

/// A field read after a write must not join an already-dispatched read.
abstract interface class ConstellationFreshReadPort {
  Future<ConstellationField> fetchFresh();
}

extension VisibleSharedPhantomLookup on ConstellationRepositoryPort {
  /// Uses the current viewer's Field projection as the visibility boundary.
  Future<SharedPhantom?> findSharedPhantom(String id) async {
    final field = await fetch();
    return field.foreignPhantoms.where((person) => person.id == id).firstOrNull;
  }
}
