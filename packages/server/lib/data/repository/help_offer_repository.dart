import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:injectable/injectable.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/domain/entity/help_offer_entity.dart';
import 'package:tentura_server/domain/port/help_offer_repository_port.dart';

import '../database/tentura_db.dart';
import 'offer_accepted_dismissal_repository.dart';

@Injectable(
  as: HelpOfferRepositoryPort,
  env: [Environment.dev, Environment.prod],
  order: 1,
)
class HelpOfferRepository implements HelpOfferRepositoryPort {
  const HelpOfferRepository(this._database);

  final TenturaDb _database;

  @override
  Future<void> upsert({
    required String beaconId,
    required String userId,
    String message = '',
    List<String>? helpTypes,
    int status = 0,
    int offerKind = 0,
  }) => _database.withMutatingUser(userId, () async {
    final helpTypesJson = helpTypes?.isEmpty ?? true
        ? null
        : jsonEncode(helpTypes);
    final previous = await _database.managers.beaconHelpOffers
        .filter((e) => e.beaconId.id(beaconId) & e.userId.id(userId))
        .getSingleOrNull();
    await _database
        .into(_database.beaconHelpOffers)
        .insert(
          BeaconHelpOffersCompanion.insert(
            beaconId: beaconId,
            userId: userId,
            message: Value(message),
            helpType: Value(helpTypesJson),
            status: Value(status),
            offerKind: Value(offerKind),
          ),
          onConflict: DoUpdate(
            (_) => BeaconHelpOffersCompanion(
              message: Value(message),
              helpType: helpTypes == null
                  ? const Value.absent()
                  : Value(helpTypesJson),
              withdrawReason: status == 0
                  ? const Value(null)
                  : const Value.absent(),
              status: Value(status),
              offerKind: Value(offerKind),
              updatedAt: Value(PgDateTime(DateTime.timestamp())),
            ),
          ),
        );
    // A re-offer after a withdrawal (or deactivation) reuses the row; the
    // author's answer to the earlier offer must not file the new one (#399).
    if (status == 0 && previous != null && previous.status != 0) {
      await _database.managers.beaconHelpOfferCoordinations
          .filter(
            (e) => e.offerBeaconId.id(beaconId) & e.offerUserId.id(userId),
          )
          .delete();
    }
  });

  @override
  Future<void> withdraw({
    required String beaconId,
    required String userId,
    required String withdrawReason,
    String message = '',
    String? mutatingUserId,
  }) => _database.withMutatingUser(mutatingUserId ?? userId, () async {
    await _database.managers.beaconHelpOffers
        .filter(
          (e) => e.beaconId.id(beaconId) & e.userId.id(userId),
        )
        .update(
          (o) => o(
            status: const Value(1),
            message: Value(message),
            withdrawReason: Value(withdrawReason),
            updatedAt: Value(PgDateTime(DateTime.timestamp())),
          ),
        );
    await clearOfferAcceptedDismissal(
      _database,
      beaconId: beaconId,
      userId: userId,
    );
  });

  @override
  Future<void> deactivate({
    required String beaconId,
    required String userId,
  }) async {
    await _database.managers.beaconHelpOffers
        .filter((e) => e.beaconId.id(beaconId) & e.userId.id(userId))
        .update(
          (o) => o(
            status: const Value(1),
            updatedAt: Value(PgDateTime(DateTime.timestamp())),
          ),
        );
    await clearOfferAcceptedDismissal(
      _database,
      beaconId: beaconId,
      userId: userId,
    );
  }

  @override
  Future<void> reactivate({
    required String beaconId,
    required String userId,
  }) async {
    await _database.managers.beaconHelpOffers
        .filter(
          (e) =>
              e.beaconId.id(beaconId) &
              e.userId.id(userId) &
              e.status.equals(1) &
              e.withdrawReason.isNull(),
        )
        .update(
          (o) => o(
            status: const Value(0),
            updatedAt: Value(PgDateTime(DateTime.timestamp())),
          ),
        );
  }

  @override
  Future<List<HelpOfferEntity>> fetchByBeaconId(String beaconId) async =>
      (await fetchByBeaconIds([beaconId]))[beaconId] ?? [];

  @override
  Future<Map<String, List<HelpOfferEntity>>> fetchByBeaconIds(
    Iterable<String> beaconIds,
  ) async {
    final ids = beaconIds.toSet().toList();
    if (ids.isEmpty) return {};
    final rows = await _database.managers.beaconHelpOffers
        .filter((e) => e.beaconId.id.isIn(ids) & e.status.equals(0))
        .get();
    final out = <String, List<HelpOfferEntity>>{};
    for (final offer in rows.map(_toEntity)) {
      out.putIfAbsent(offer.beaconId, () => []).add(offer);
    }
    return out;
  }

  /// Active and withdrawn rows (status 0 and 1). Used for forward involvement.
  @override
  Future<List<HelpOfferEntity>> fetchAllByBeaconId(String beaconId) =>
      fetchAllByBeaconIds([beaconId]);

  Future<List<HelpOfferEntity>> fetchAllByBeaconIds(
    Iterable<String> beaconIds,
  ) => _database.managers.beaconHelpOffers
      .filter((e) => e.beaconId.id.isIn(beaconIds))
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<List<HelpOfferEntity>> fetchByUserId(String userId) => _database
      .managers
      .beaconHelpOffers
      .filter((e) => e.userId.id(userId) & e.status.equals(0))
      .orderBy((e) => e.updatedAt.desc())
      .get()
      .then((rows) => rows.map(_toEntity).toList());

  @override
  Future<bool> hasActiveHelpOffer({
    required String beaconId,
    required String userId,
  }) async {
    final row = await _database.managers.beaconHelpOffers
        .filter(
          (e) =>
              e.beaconId.id(beaconId) &
              e.userId.id(userId) &
              e.status.equals(0),
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<List<String>> fetchActiveHelpTypes({
    required String beaconId,
    required String userId,
  }) async {
    final row = await _database.managers.beaconHelpOffers
        .filter(
          (e) =>
              e.beaconId.id(beaconId) &
              e.userId.id(userId) &
              e.status.equals(0),
        )
        .getSingleOrNull();
    if (row == null) {
      return const [];
    }
    return decodeHelpOfferTypes(row.helpType);
  }

  @override
  Future<void> setRoleLabel({
    required String beaconId,
    required String offerUserId,
    required String actorUserId,
    required String? roleLabel,
  }) => _database.withMutatingUser(actorUserId, () async {
    await _database.managers.beaconHelpOffers
        .filter(
          (e) =>
              e.beaconId.id(beaconId) &
              e.userId.id(offerUserId) &
              e.status.equals(0),
        )
        .update(
          (o) => o(
            roleLabel: Value(roleLabel),
            updatedAt: Value(PgDateTime(DateTime.timestamp())),
          ),
        );
  });

  static HelpOfferEntity _toEntity(BeaconHelpOffer row) => HelpOfferEntity(
    beaconId: row.beaconId,
    userId: row.userId,
    message: row.message,
    status: row.status,
    offerKind: row.offerKind,
    stakeState: row.stakeState,
    helpType: row.helpType,
    roleLabel: row.roleLabel,
    withdrawReason: row.withdrawReason,
    createdAt: row.createdAt.dateTime,
    updatedAt: row.updatedAt.dateTime,
  );
}

/// Stored offers use a JSON array or a single legacy help-type slug.
List<String> decodeHelpOfferTypes(String? storedHelpType) {
  final value = storedHelpType?.trim() ?? '';
  if (value.isEmpty) return const [];
  if (!value.startsWith('[')) return [value];
  final decoded = jsonDecode(value);
  if (decoded is! List) {
    return const [];
  }
  return [for (final item in decoded) item.toString()];
}
