import 'package:meta/meta.dart';
import 'package:tentura_root/domain/contact_import_limits.dart';
import 'package:tentura_root/domain/effective_limits.dart';

abstract base class EffectiveLimitsService {
  const EffectiveLimitsService();

  Future<EffectiveLimits> forOwner(String userId) async {
    final override = await readOverride(userId);
    return (
      activePhantomCap:
          override?.activePhantomCap ?? kMaxActivePhantomsPerOwner,
      contactCheckDaily: override?.contactCheckDaily ?? 200,
    );
  }

  @protected
  Future<({int? activePhantomCap, int? contactCheckDaily})?> readOverride(
    String userId,
  );
}
