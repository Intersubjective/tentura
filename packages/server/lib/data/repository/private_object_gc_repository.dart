import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/domain/entity/leased_job_retry.dart';
import 'package:tentura_server/domain/port/private_object_gc_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';

import '../database/tentura_db.dart';
import 'room_media_references_sql.dart';

@LazySingleton(as: PrivateObjectGcPort)
final class PrivateObjectGcRepository implements PrivateObjectGcPort {
  const PrivateObjectGcRepository(this._database, this._storage);

  final TenturaDb _database;
  final RemoteStoragePort _storage;

  @override
  Future<List<PrivateObjectGcLease>> claim({
    required String leaseOwner,
    required DateTime now,
    int limit = 32,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
WITH expired_uploads AS (
  DELETE FROM public.room_file_upload WHERE expires_at <= clock_timestamp()
),
due AS (
  SELECT gc.object_key
  FROM public.private_object_gc gc
  WHERE attempts < $4
    AND NOT EXISTS (
      SELECT 1 FROM public.room_file_upload u
      WHERE u.object_key = gc.object_key AND u.expires_at > clock_timestamp()
    )
    AND next_attempt_at <= $1
    AND (lease_until IS NULL OR lease_until <= $1)
  ORDER BY next_attempt_at, enqueued_at, object_key
  FOR UPDATE SKIP LOCKED
  LIMIT $3
)
UPDATE public.private_object_gc AS gc
SET lease_owner = $2,
    lease_until = $1 + interval '2 minutes',
    attempts = gc.attempts + 1
FROM due
WHERE gc.object_key = due.object_key
RETURNING gc.object_key, gc.attempts
''',
          variables: [
            Variable(TypedValue(Type.timestampTz, now.toUtc())),
            Variable.withString(leaseOwner),
            Variable(TypedValue(Type.integer, limit)),
            Variable(TypedValue(Type.integer, kLeasedJobMaxAttempts)),
          ],
        )
        .get();
    return [
      for (final row in rows)
        PrivateObjectGcLease(
          objectKey: row.read<String>('object_key'),
          attempts: row.read<int>('attempts'),
        ),
    ];
  }

  @override
  Future<void> collect({
    required String objectKey,
    required String leaseOwner,
  }) async {
    final shouldRemove = await _database.withTransaction(() async {
      // Producers take this lock so removal of the last reference cannot lose
      // its enqueue while we acknowledge a still-referenced key.
      await _database.customStatement(
        r'SELECT public.lock_private_object_gc_key($1)',
        [objectKey],
      );
      final lease = await _database
          .customSelect(
            'SELECT EXISTS (SELECT 1 FROM public.person_private_avatar '
            r'WHERE object_key = $1) OR '
            '(${roomFileReferenceSql(r'$1::text')}) AS referenced, '
            'EXISTS (SELECT 1 FROM public.room_file_upload '
            r'WHERE object_key = $1 AND expires_at > clock_timestamp()) AS uploading '
            r'FROM public.private_object_gc WHERE object_key = $1 AND lease_owner = $2',
            variables: [
              Variable.withString(objectKey),
              Variable.withString(leaseOwner),
            ],
          )
          .getSingleOrNull();
      if (lease == null) return false;
      if (lease.read<bool>('referenced')) {
        await complete(objectKey: objectKey, leaseOwner: leaseOwner);
        return false;
      }
      if (lease.read<bool>('uploading')) {
        // The claim can race a reservation whose insert had not committed.
        // Release without charging a storage attempt; no I/O was performed.
        await _database.customStatement(
          r'''
UPDATE public.private_object_gc
SET lease_owner = NULL, lease_until = NULL, attempts = attempts - 1
WHERE object_key = $1 AND lease_owner = $2
''',
          [objectKey, leaseOwner],
        );
        return false;
      }
      return true;
    });
    if (!shouldRemove) return;

    // Storage I/O stays outside the transaction. New uploads avoid this key
    // until the lease is acknowledged (or released on failure).
    await _storage.removeObject(objectKey);
    await complete(objectKey: objectKey, leaseOwner: leaseOwner);
  }

  @override
  Future<bool> complete({
    required String objectKey,
    required String leaseOwner,
  }) async {
    final affected = await _database.customUpdate(
      r'''
DELETE FROM public.private_object_gc
WHERE object_key = $1 AND lease_owner = $2
''',
      variables: [
        Variable.withString(objectKey),
        Variable.withString(leaseOwner),
      ],
      updateKind: UpdateKind.delete,
    );
    return affected > 0;
  }

  @override
  Future<bool> fail({
    required String objectKey,
    required String leaseOwner,
    required DateTime retryAt,
    required String error,
  }) async {
    final affected = await _database.customUpdate(
      r'''
UPDATE public.private_object_gc
SET last_error = left($4, 1000),
    next_attempt_at = $3,
    lease_owner = NULL,
    lease_until = NULL
WHERE object_key = $1 AND lease_owner = $2
''',
      variables: [
        Variable.withString(objectKey),
        Variable.withString(leaseOwner),
        Variable(TypedValue(Type.timestampTz, retryAt.toUtc())),
        Variable.withString(error),
      ],
    );
    return affected > 0;
  }
}
