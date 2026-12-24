import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:injectable/injectable.dart';
import 'package:minio/minio.dart' show MinioS3Error;
import 'package:uuid/uuid.dart';

import 'package:tentura_root/utils/jpeg_frame_size.dart';

import 'package:tentura_server/domain/entity/person_subject.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/port/private_avatar_repository_port.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';
import 'package:tentura_server/domain/port/upload_quota_repository_port.dart';
import 'package:tentura_server/domain/request_context.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/image_metadata.dart';
import 'package:tentura_server/utils/read_uint8_stream_with_limit.dart';

import '../database/db_pipeline_trace.dart';
import '../database/tentura_db.dart' show TenturaDb, UpdateKind, Variable;

@LazySingleton(as: PrivateAvatarRepositoryPort)
final class PrivateAvatarRepository implements PrivateAvatarRepositoryPort {
  const PrivateAvatarRepository(
    this._database,
    this._ownerGraph,
    this._storage,
    this._quota,
    this._env,
  );

  final TenturaDb _database;
  final OwnerGraphTransactionPort _ownerGraph;
  final RemoteStoragePort _storage;
  final UploadQuotaRepositoryPort _quota;
  final Env _env;

  @override
  Future<void> put({
    required String ownerId,
    required PersonSubject subject,
    required Stream<Uint8List> bytes,
    PrivateAvatarPublication? publication,
  }) => DbSpanDatabase.withoutStatementLogging(() async {
    if (subject.userId == ownerId) {
      throw const IdWrongException(
        description: 'Cannot add a private avatar for yourself',
      );
    }
    final buffered = await readUint8StreamCapped(bytes, kMaxImageUploadBytes);
    final (:hash, :height, :width) = describeImage(_decodeAvatar(buffered));
    final suffix = publication == null
        ? const Uuid().v4()
        : '${publication.retryKey}-${sha256.convert(buffered)}';
    final key = 'private/$ownerId/$suffix.jpg';
    final request = RequestContext.current;
    final avatarIdentity = [
      Variable.withString(ownerId),
      Variable<String>(subject.userId),
      Variable<String>(subject.phantomId),
      Variable.withString(key),
    ];

    Future<void> charge() => _quota.reserveUploadBytes(
      userId: ownerId,
      bytes: buffered.length,
      dailyCapBytes: _env.uploadDailyCapBytes,
    );

    // Record the candidate before PUT so a crash leaves a collectible key.
    // The grace period keeps normal uploads out of the collector's way.
    await _ownerGraph.run({ownerId}, ownerId, (_) async {
      if (publication == null) {
        await charge();
      } else if (await _quota.usedBytesToday(ownerId) + buffered.length >
          _env.uploadDailyCapBytes) {
        // Preflight only. The fenced publication charges in its own
        // transaction so an interrupted PUT never consumes quota twice.
        throw const RateLimitedException(
          description: 'Daily upload limit reached, try again tomorrow',
        );
      }
      final count = await _database.customUpdate(
        r'''
INSERT INTO public.private_object_gc (object_key, next_attempt_at)
SELECT $4, clock_timestamp() + interval '10 minutes'
'''
        '$_eligibleSubject'
        '''
ON CONFLICT (object_key) DO UPDATE SET next_attempt_at = EXCLUDED.next_attempt_at
WHERE private_object_gc.attempts = 0 AND private_object_gc.lease_owner IS NULL
''',
        variables: avatarIdentity,
      );
      if (count == 0) throw IdNotFoundException(id: subject.id);
    });

    try {
      request?.check();
      await _storage.putObject(
        key,
        Stream.value(buffered),
        metadata: {
          kHeaderContentType: kContentTypeJpeg,
          if (_env.kS3PutObjectAclValue != null) 'x-amz-acl': 'private',
        },
      );
      request?.check();

      await _ownerGraph.run({ownerId}, ownerId, (_) async {
        // Claim and publication compete for the queue row. Once a collector
        // has claimed it, this upload must never publish the key.
        final pending = await _database.customUpdate(
          r'''
DELETE FROM public.private_object_gc
WHERE object_key = $1 AND attempts = 0 AND lease_owner IS NULL
''',
          variables: [Variable.withString(key)],
          updateKind: UpdateKind.delete,
        );
        if (pending == 0) {
          throw const IdNotFoundException(
            description: 'The private avatar upload is no longer pending',
          );
        }
        if (publication != null) await charge();
        final count = await _database.customUpdate(
          r'''
INSERT INTO public.person_private_avatar
  (owner_id, subject_user_id, subject_phantom_id, object_key, blurhash, width, height)
SELECT $1, $2, $3, $4, $5, $6, $7
'''
          '$_eligibleSubject'
          '''
ON CONFLICT (owner_id, subject_user_id, subject_phantom_id) DO UPDATE
SET object_key = EXCLUDED.object_key, blurhash = EXCLUDED.blurhash,
    width = EXCLUDED.width, height = EXCLUDED.height, created_at = now()
''',
          variables: [
            ...avatarIdentity,
            Variable.withString(hash),
            Variable.withInt(width),
            Variable.withInt(height),
          ],
        );
        if (count == 0) throw IdNotFoundException(id: subject.id);
        if (publication != null) await publication.commit();
      });
    } catch (_) {
      // A retry can already be uploading the same content key. Keep the
      // pending entry (and its grace period) rather than retiring it early.
      if (publication == null) await _retireAttempt(key, request);
      rethrow;
    }
  });

  static const _eligibleSubject = r'''
WHERE EXISTS (SELECT 1 FROM public."user" WHERE id = $2)
   OR EXISTS (SELECT 1 FROM public.phantom WHERE id = $3 AND owner_id = $1)
''';

  Future<void> _retireAttempt(String key, RequestContext? request) async {
    // Make even a late PUT collectible again. Invalidate an earlier GC
    // lease so its acknowledgement cannot discard this cleanup.
    Future<void> enqueue() => _database.customStatement(
      r'''
INSERT INTO public.private_object_gc (object_key) VALUES ($1)
ON CONFLICT (object_key) DO UPDATE
SET next_attempt_at = clock_timestamp(), attempts = 0,
    lease_owner = NULL, lease_until = NULL, last_error = NULL
''',
      [key],
    );
    if (request == null) return enqueue();
    // Cleanup gets its own budget even if the uploader disconnected.
    final cleanup = RequestContext(requestId: request.requestId)
      ..actor = request.actor;
    try {
      await cleanup.run(enqueue);
    } finally {
      cleanup.dispose();
    }
  }

  @override
  Future<bool> remove({
    required String ownerId,
    required PersonSubject subject,
  }) => DbSpanDatabase.withoutStatementLogging(
    () => _ownerGraph.run({ownerId}, ownerId, (_) async {
      // The row trigger retires the object.
      final count = await _database.customUpdate(
        r'''
DELETE FROM public.person_private_avatar
WHERE owner_id = $1
  AND subject_user_id IS NOT DISTINCT FROM $2
  AND subject_phantom_id IS NOT DISTINCT FROM $3
''',
        variables: [
          Variable.withString(ownerId),
          Variable<String>(subject.userId),
          Variable<String>(subject.phantomId),
        ],
        updateKind: UpdateKind.delete,
      );
      return count != 0;
    }),
  );

  @override
  Future<Uint8List> get({
    required String viewerId,
    required String objectKey,
  }) async {
    if (!await _hasReference(viewerId, objectKey)) {
      throw const UnauthorizedException();
    }
    try {
      return await _storage.getObject(objectKey);
    } on MinioS3Error catch (error) {
      if (error.error?.code == 'NoSuchKey') {
        throw const IdNotFoundException();
      }
      rethrow;
    }
  }

  Future<bool> _hasReference(String ownerId, String objectKey) =>
      DbSpanDatabase.withoutStatementLogging(() async {
        final row = await _database
            .customSelect(
              r'''
SELECT 1 FROM public.person_private_avatar
WHERE owner_id = $1 AND object_key = $2 LIMIT 1
''',
              variables: [
                Variable.withString(ownerId),
                Variable.withString(objectKey),
              ],
            )
            .getSingleOrNull();
        return row != null;
      });
}

img.Image _decodeAvatar(Uint8List bytes) {
  const invalidJpeg = IdWrongException(description: 'Invalid JPEG image');
  final size = readJpegFrameSize(bytes);
  if (size == null) throw invalidJpeg;
  if (size.width * size.height > kMaxPrivateAvatarPixels) {
    throw const IdWrongException(description: kPrivateAvatarDimensionsError);
  }
  try {
    return img.decodeJpg(bytes) ?? (throw invalidJpeg);
  } catch (error) {
    // The decoder can read past the available bytes in a truncated JPEG scan.
    if (error case img.ImageException() || RangeError()) throw invalidJpeg;
    rethrow;
  }
}
