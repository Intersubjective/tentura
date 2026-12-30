import 'dart:convert';

import 'package:injectable/injectable.dart';
import 'package:drift_postgres/drift_postgres.dart'
    show PgDate, PgDateTime, PgTypes, UuidValue;
import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_post_lifetime.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'copied_fact_image_cleanup.dart';
import 'package:tentura_server/domain/entity/beacon_hero_patch.dart';
import 'package:tentura_server/consts.dart'
    show
        kAvatarPlaceholderUrl,
        kTitleMaxLength,
        kTitleMinLength,
        uploadedImageUrl;
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/consts/beacon_fact_card_consts.dart';
import 'package:tentura_server/consts/beacon_hierarchy_consts.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/entity/beacon_activity_event_entity.dart';
import 'package:tentura_server/domain/entity/beacon_entity.dart';
import 'package:tentura_server/domain/entity/post_summary.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/entity/beacon_media_state.dart';
import 'package:tentura_server/domain/entity/post_draft_attachment.dart';
import 'package:tentura_server/domain/entity/uploaded_room_attachment.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/utils/id.dart';

import '../database/query_row_timestamp.dart';
import '../database/tentura_db.dart';
import '../mapper/beacon_mapper.dart';
import 'participant_activity_sql.dart';
import 'post_availability_sql.dart';
import 'post_lock_repository.dart';

export 'package:tentura_server/domain/entity/beacon_entity.dart';

/// Matches Postgres `beacon_context_name_length`: NULL or length in
/// [kTitleMinLength, kTitleMaxLength] (see `m0001` beacon table).
String? _beaconContextForDb(String? raw) {
  if (raw == null) return null;
  final t = raw.trim();
  if (t.length < kTitleMinLength) return null;
  if (t.length > kTitleMaxLength) {
    return t.substring(0, kTitleMaxLength);
  }
  return t;
}

Value<String?> _heroValue(({String? value})? choice) =>
    choice == null ? const Value.absent() : Value(choice.value);

BeaconEntity _beaconRowToEntity(
  Beacon beacon, {
  required User author,
  List<Image>? images,
}) => beaconModelToEntity(
  beacon,
  author: author,
  images: images,
).copyWith(isDiscoverable: beacon.isDiscoverable);

@Injectable(
  as: BeaconRepositoryPort,
  env: [
    Environment.dev,
    Environment.prod,
  ],
  order: 1,
)
class BeaconRepository implements BeaconRepositoryPort {
  const BeaconRepository(this._database);

  final TenturaDb _database;

  @override
  Future<List<PostSummary>> myPosts(String viewerId) =>
      _postSummaries(viewerId: viewerId);

  @override
  Future<PostSummary?> postSummary({
    required String viewerId,
    required String beaconId,
  }) async => (await _postSummaries(
    viewerId: viewerId,
    beaconId: beaconId,
  )).firstOrNull;

  /// All of the viewer's Post rows, or only [beaconId]'s.
  Future<List<PostSummary>> _postSummaries({
    required String viewerId,
    String? beaconId,
  }) async {
    final rows = await _database
        .customSelect(
          // `post_my_posts` reports a mute's expiry only, which is null both
          // for «no mute» and for «muted for good»; the row tells them apart.
          '''
SELECT posts.*, b.hero_icon_id, b.hero_color_id, photos.image_ids, photos.image_authors, photos.root_image_count,
       -- Unpublished Posts have saves, not room activity.
       CASE WHEN b.status = 3 THEN b.updated_at ELSE posts.last_activity_at END
         AS summary_activity_at,
       COALESCE(posts.last_message_id = b.post_root_message_id, false)
         AS last_message_is_root,
       members.participant_count, members.not_opened_count,
       members.preview_participants,
       (SELECT count(*)::int FROM public.beacon_room_message m
        WHERE b.status <> 3 AND m.beacon_id = b.id AND m.thread_item_id IS NULL
          AND m.id IS DISTINCT FROM b.post_root_message_id
          AND m.system_message_kind IS NULL
          AND (m.semantic_marker IS NULL OR m.semantic_marker NOT IN (2, 3, 10, 11, 20))
       ) AS reply_count,
       (SELECT count(*)::int FROM public.beacon_forward_edge e
        WHERE e.beacon_id = posts.id AND e.sender_id = \$1
          AND e.recipient_rejected) AS my_declined_forward_count,
       forwarder.sender_id AS forwarded_by_id,
       forwarder.display_name AS forwarded_by_name,
       EXISTS (
         SELECT 1 FROM public.notification_beacon_mute m
         WHERE m.beacon_id = posts.id
           AND m.account_id = \$1
           AND m.muted_until IS NULL
       ) AS muted_forever
FROM public.post_my_posts(\$1) posts
JOIN public.beacon b ON b.id = posts.id
LEFT JOIN LATERAL (
  WITH activity AS MATERIALIZED (
    ${participantActivitySql(beaconIdsSql: 'ARRAY[posts.id]')}
  ), peers AS MATERIALIZED (
    SELECT bp.user_id, u.display_name, u.image_id, activity.active_at
    FROM public.beacon_participant bp
    JOIN public."user" u ON u.id = bp.user_id
    LEFT JOIN activity ON activity.beacon_id = bp.beacon_id
                      AND activity.user_id = bp.user_id
    WHERE bp.beacon_id = posts.id AND bp.room_access = 3
      AND bp.user_id <> \$1
      -- A member who declined is not one of the "N people".
      AND NOT EXISTS (
        SELECT 1 FROM public.beacon_forward_edge e
        WHERE e.beacon_id = bp.beacon_id AND e.recipient_id = bp.user_id
          AND e.recipient_rejected
      )
  )
  -- The author has no participant row, so a non-author viewer adds them.
  SELECT (count(*) + (posts.author_id <> \$1)::int)::int AS participant_count,
         (count(*) FILTER (WHERE active_at IS NULL))::int AS not_opened_count,
         (SELECT COALESCE(jsonb_agg(to_jsonb(preview) ORDER BY preview.active_at DESC NULLS LAST, preview.user_id), '[]'::jsonb)::text
          FROM (SELECT * FROM peers
                ORDER BY active_at DESC NULLS LAST, user_id LIMIT 4) preview)
           AS preview_participants
  FROM peers
) members ON true
LEFT JOIN LATERAL (
  SELECT e.sender_id, u.display_name
  FROM public.beacon_forward_edge e
  JOIN public."user" u ON u.id = e.sender_id
  WHERE e.beacon_id = posts.id AND e.recipient_id = \$1
    AND e.sender_id <> posts.author_id AND e.cancelled_at IS NULL
  ORDER BY e.created_at DESC, e.id DESC
  LIMIT 1
) forwarder ON true
LEFT JOIN LATERAL (
  SELECT count(*)::int AS root_image_count,
         COALESCE((array_agg(i.id::text ORDER BY a.position, a.id))[1:3], '{}') AS image_ids,
         COALESCE((array_agg(i.author_id::text ORDER BY a.position, a.id))[1:3], '{}') AS image_authors
  FROM (
    SELECT a.id, a.image_id, a.position
    FROM public.beacon_room_message_attachment a
    WHERE b.status <> 3 AND a.message_id = b.post_root_message_id AND a.kind = 1
    UNION ALL
    SELECT a.id, a.image_id, a.position
    FROM public.post_draft_attachment a
    WHERE b.status = 3 AND a.beacon_id = b.id AND a.kind = 1
  ) a
  JOIN public.image i ON i.id = a.image_id
) photos ON true
${beaconId == null ? '' : r'WHERE posts.id = $2'}''',
          variables: [
            Variable<String>(viewerId),
            if (beaconId != null) Variable<String>(beaconId),
          ],
        )
        .get();
    return rows.map((row) {
      DateTime? timestamp(String key) => row
          .readNullableWithType(PgTypes.timestampWithTimezone, key)
          ?.dateTime
          .toUtc();
      final authorId = row.read<String>('author_id');
      final imageId = row.readNullable<String>('author_image_id');
      final ids = row.readWithType(PgTypes.textArray, 'image_ids');
      final authors = row.readWithType(PgTypes.textArray, 'image_authors');
      final urls = [
        for (final (index, id) in ids.indexed)
          uploadedImageUrl(authors[index], id),
      ];
      return PostSummary(
        participantCount: row.read<int>('participant_count'),
        notOpenedCount: row.read<int>('not_opened_count'),
        myDeclinedForwardCount: row.read<int>('my_declined_forward_count'),
        previewParticipants: _parseParticipantPreviews(
          row.read<String>('preview_participants'),
        ),
        id: row.read<String>('id'),
        authorId: authorId,
        authorName: row.read<String>('author_name'),
        forwardedById: row.readNullable<String>('forwarded_by_id'),
        forwardedByName: row.readNullable<String>('forwarded_by_name'),
        authorAvatar: imageId == null
            ? kAvatarPlaceholderUrl
            : uploadedImageUrl(authorId, imageId),
        rootImageUrl: urls.firstOrNull,
        rootImageUrls: urls,
        rootImageCount: row.read<int>('root_image_count'),
        heroIconId: row.readNullable<String>('hero_icon_id'),
        heroColorId: row.readNullable<String>('hero_color_id'),
        rootExcerpt: row.readNullable<String>('root_excerpt'),
        lastMessageExcerpt: row.readNullable<String>('last_message_excerpt'),
        lastMessageIsRoot: row.read<bool>('last_message_is_root'),
        lastMessageAt: timestamp('last_message_at'),
        lastActivityAt: timestamp('summary_activity_at'),
        pinnedAt: timestamp('pinned_at'),
        mutedUntil: timestamp('muted_until'),
        mutedForever: row.read<bool>('muted_forever'),
        unreadCount: row.read<int>('unread_count'),
        replyCount: row.read<int>('reply_count'),
        isAuthor: row.read<bool>('is_author'),
        status: BeaconStatus.fromSmallint(row.read<int>('status')),
        expiresAt: timestamp('expires_at'),
      );
    }).toList();
  }

  @override
  Future<List<String>> deadlineReminderCandidateIds({
    required DateTime nextUtcDayStart,
    required DateTime followingUtcDayStart,
  }) async {
    final rows = await _database
        .customSelect(
          r'''SELECT id FROM public.beacon WHERE kind = 0 AND status = 0 AND end_at >= $1 AND end_at < $2''',
          variables: [
            Variable(
              PgDateTime(nextUtcDayStart),
              PgTypes.timestampWithTimezone,
            ),
            Variable(
              PgDateTime(followingUtcDayStart),
              PgTypes.timestampWithTimezone,
            ),
          ],
        )
        .get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  static const _postExpiryWarningWhere =
      r'''kind = 1 AND status = 0 AND expiry_warning_eligible AND expires_at > now() AND expires_at <= now() + make_interval(secs => $1)''';

  static const _postExpiryDueWhere =
      'kind = 1 AND status = 0 AND expires_at <= now()';

  @override
  Future<List<String>> postExpiryDueIds({int limit = 100}) async {
    final rows = await _database
        .customSelect(
          'SELECT id FROM public.beacon WHERE $_postExpiryDueWhere '
          r'ORDER BY expires_at LIMIT $1',
          variables: [Variable<int>(limit)],
        )
        .get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  @override
  Future<bool> isPostExpiryDue(String beaconId) async {
    final rows = await _database
        .customSelect(
          r'SELECT 1 FROM public.beacon WHERE id = $1 AND '
          '$_postExpiryDueWhere',
          variables: [Variable<String>(beaconId)],
        )
        .get();
    return rows.isNotEmpty;
  }

  @override
  Future<List<String>> postExpiryWarningCandidateIds({
    required Duration window,
  }) async {
    final rows = await _database
        .customSelect(
          'SELECT id FROM public.beacon WHERE $_postExpiryWarningWhere',
          variables: [Variable<double>(window.inSeconds.toDouble())],
        )
        .get();
    return rows.map((row) => row.read<String>('id')).toList();
  }

  @override
  Future<String?> lockPostForExpiryWarning({
    required String beaconId,
    required Duration window,
  }) async {
    final rows = await _database
        .customSelect(
          r'SELECT user_id FROM public.beacon WHERE id = $2 AND '
          '$_postExpiryWarningWhere FOR UPDATE',
          variables: [
            Variable<double>(window.inSeconds.toDouble()),
            Variable<String>(beaconId),
          ],
        )
        .get();
    return rows.isEmpty ? null : rows.single.read<String>('user_id');
  }

  @override
  Future<BeaconEntity?> lockOpenBeaconForDeadlineReminder({
    required String beaconId,
    required DateTime nextUtcDayStart,
    required DateTime followingUtcDayStart,
  }) async {
    final rows = await _database
        .customSelect(
          r'''SELECT id FROM public.beacon WHERE id = $1 AND kind = 0 AND status = 0 AND end_at >= $2 AND end_at < $3 FOR UPDATE''',
          variables: [
            Variable<String>(beaconId),
            Variable(
              PgDateTime(nextUtcDayStart),
              PgTypes.timestampWithTimezone,
            ),
            Variable(
              PgDateTime(followingUtcDayStart),
              PgTypes.timestampWithTimezone,
            ),
          ],
        )
        .get();
    return rows.isEmpty ? null : getBeaconById(beaconId: beaconId);
  }

  @override
  Future<BeaconEntity> createBeacon({
    required String authorId,
    required String title,
    String? description,
    String? context,
    List<String>? imageIds,
    double? latitude,
    double? longitude,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    Set<String>? tags,
    Set<String>? needs,
    int ticker = 0,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? coverImageId,
    BeaconCoverSource coverSource = BeaconCoverSource.photo,
    BeaconStatus? status,
    String? addressLabel,
    String? lineageParentBeaconId,
    String? lineageRootBeaconId,
    bool? isDiscoverable,
    BeaconKind kind = BeaconKind.request,
    BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
    String? clientOpId,
  }) => _database.withMutatingUser(authorId, () async {
    if (clientOpId != null) {
      // Serialize retries that share a client operation id so the second
      // call sees the first's committed draft instead of racing its INSERT
      // and tripping `beacon_author_client_op_id_key` on the UPDATE below.
      await _database
          .customSelect(
            r'SELECT pg_advisory_xact_lock(hashtext($1), hashtext($2))',
            variables: [
              Variable<String>(authorId),
              Variable<String>(clientOpId),
            ],
          )
          .get();
      final existing = await _database
          .customSelect(
            r'SELECT id, status FROM public.beacon WHERE user_id = $1 AND client_op_id = $2',
            variables: [
              Variable<String>(authorId),
              Variable<String>(clientOpId),
            ],
          )
          .get();
      if (existing.isNotEmpty) {
        final row = existing.first;
        final id = row.read<String>('id');
        // A published beacon is returned as-is (idempotent retry); a draft
        // picks up the fields the retry carries (When range, requirements).
        if (BeaconStatus.fromSmallint(row.read<int>('status')) ==
            BeaconStatus.draft) {
          return updateDraftBeacon(
            beaconId: id,
            userId: authorId,
            title: title,
            description: description ?? '',
            context: context,
            tags: tags,
            needs: needs,
            primaryNeedSlug: primaryNeedSlug,
            hero: hero,
            latitude: latitude,
            longitude: longitude,
            startAt: startAt,
            endAt: endAt,
            deadlineDate: deadlineDate,
            addressLabel: addressLabel,
            isDiscoverable: isDiscoverable,
            isDiscoverableProvided: isDiscoverable != null,
          );
        }
        return getBeaconById(beaconId: id);
      }
    }
    final effectiveStatus = status ?? BeaconStatus.open;
    final publishedAt = effectiveStatus == BeaconStatus.draft
        ? null
        : DateTime.timestamp();
    var beacon = await _database.managers.beacons.createReturning(
      (o) => o(
        userId: Value(authorId),
        title: title,
        context: Value(_beaconContextForDb(context)),
        description: Value(description ?? ''),
        ticker: Value(ticker),
        lat: Value(latitude),
        long: Value(longitude),
        startAt: Value(startAt == null ? null : PgDateTime(startAt)),
        endAt: Value(endAt == null ? null : PgDateTime(endAt)),
        deadlineDate: Value(
          deadlineDate == null ? null : PgDate.fromDateTime(deadlineDate),
        ),
        tags: Value.absentIfNull(tags?.join(',')),
        needs: Value(needs == null || needs.isEmpty ? '' : needs.join(',')),
        primaryNeedSlug: Value(primaryNeedSlug),
        heroIconId: _heroValue(hero.icon),
        heroColorId: _heroValue(hero.color),
        coverSource: Value(coverSource.wireValue),
        status: Value(effectiveStatus.smallintValue),
        publishedAt: Value(
          publishedAt == null ? null : PgDateTime(publishedAt),
        ),
        addressLabel: Value(addressLabel),
        lineageParentBeaconId: Value(lineageParentBeaconId),
        lineageRootBeaconId: Value(lineageRootBeaconId),
        isDiscoverable: Value(isDiscoverable ?? true),
        kind: Value(kind.value),
        forwardPolicy: Value(forwardPolicy.value),
      ),
    );

    if (clientOpId != null) {
      await _database.customUpdate(
        r'''UPDATE public.beacon SET client_op_id = $2 WHERE id = $1''',
        variables: [
          Variable<String>(beacon.id),
          Variable<String>(clientOpId),
        ],
      );
    }

    if (imageIds != null && imageIds.isNotEmpty) {
      // Individual inserts: Drift batch() is forbidden on TenturaDb.
      for (var i = 0; i < imageIds.length; i++) {
        await _database.managers.beaconImages.create(
          (o) => o(
            beaconId: beacon.id,
            imageId: UuidValue.fromString(imageIds[i]),
            position: Value(i),
          ),
        );
      }
      // Set cover last so the composite membership FK sees the attachment
      // row inserted just above (same transaction, same-tx visibility).
      final effectiveCover = coverImageId ?? imageIds.first;
      await _database.managers.beacons
          .filter((e) => e.id.equals(beacon.id))
          .update(
            (o) => o(coverImageId: Value(UuidValue.fromString(effectiveCover))),
          );
      beacon = await _database.managers.beacons
          .filter((e) => e.id.equals(beacon.id))
          .getSingle();
    }

    if (effectiveStatus == BeaconStatus.open) {
      await _insertBeaconPublishedEvent(
        beaconId: beacon.id,
        actorId: authorId,
        title: title,
      );
    }

    final author = await _database.managers.users
        .filter((e) => e.id.equals(authorId))
        .getSingle();

    final images = await _getBeaconImages(beacon.id);

    return _beaconRowToEntity(
      beacon,
      author: author,
      images: images,
    );
  });

  @override
  Future<BeaconEntity> createChildBeacon({
    required String authorId,
    required String parentBeaconId,
    required String title,
    required String description,
    required bool draft,
    String? context,
    double? latitude,
    double? longitude,
    DateTime? startAt,
    DateTime? endAt,
    Set<String>? tags,
    Set<String>? needs,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool isDiscoverable = true,
  }) => _database.withMutatingUser(authorId, () async {
    final effectiveStatus = draft ? BeaconStatus.draft : BeaconStatus.open;
    final publishedAt = draft ? null : DateTime.timestamp();
    var beacon = await _database.managers.beacons.createReturning(
      (o) => o(
        userId: Value(authorId),
        title: title,
        parentBeaconId: Value(parentBeaconId),
        publishedAt: Value(
          publishedAt == null ? null : PgDateTime(publishedAt),
        ),
        context: Value(_beaconContextForDb(context)),
        description: Value(description),
        lat: Value(latitude),
        long: Value(longitude),
        startAt: Value(startAt == null ? null : PgDateTime(startAt)),
        endAt: Value(endAt == null ? null : PgDateTime(endAt)),
        tags: Value.absentIfNull(tags?.join(',')),
        needs: Value(needs == null || needs.isEmpty ? '' : needs.join(',')),
        primaryNeedSlug: Value(primaryNeedSlug),
        heroIconId: _heroValue(hero.icon),
        heroColorId: _heroValue(hero.color),
        status: Value(effectiveStatus.smallintValue),
        addressLabel: Value(addressLabel),
        isDiscoverable: Value(isDiscoverable),
      ),
    );

    if (effectiveStatus == BeaconStatus.open) {
      await _insertBeaconPublishedEvent(
        beaconId: beacon.id,
        actorId: authorId,
        title: title,
      );
    }

    final author = await _database.managers.users
        .filter((e) => e.id.equals(authorId))
        .getSingle();

    return _beaconRowToEntity(
      beacon,
      author: author,
      images: const [],
    );
  });

  @override
  Future<BeaconEntity> getBeaconById({
    required String beaconId,
    String? filterByUserId,
  }) async {
    // Avoid managers.withReferences(...).getSingle(): Drift wraps prefetch in
    // a nested transaction (SAVEPOINT). Over a postgres Pool that can surface
    // as 25P01 CouldNotRollBackException (TENTURA-SERVER-H).
    final beacon = await _database.managers.beacons
        .filter(
          filterByUserId == null
              ? (e) => e.id.equals(beaconId)
              : (e) =>
                    e.id.equals(beaconId) & e.userId.id.equals(filterByUserId),
        )
        .getSingleOrNull();
    if (beacon == null) throw IdNotFoundException(id: beaconId);

    final ownerId = beacon.userId;
    if (ownerId == null) {
      final isRequest = beacon.kind == BeaconKind.request.value;
      if (beacon.status == BeaconStatus.deleted.smallintValue) {
        throw isRequest
            ? DeletedOwnerlessRequestException(
                beaconId: beaconId,
                title: beacon.title,
              )
            : BeaconStructuralOnlyException(beaconId: beaconId);
      }
      throw isRequest
          ? OwnerlessRequestNotFoundException(
              beaconId: beaconId,
              title: beacon.title,
            )
          : IdNotFoundException(
              id: beaconId,
              description: 'Request owner missing for [$beaconId]',
            );
    }

    final images = await _getBeaconImages(beaconId);
    final authorRow = await _database.managers.users
        .filter((e) => e.id.equals(ownerId))
        .getSingleOrNull();
    if (authorRow == null) throw IdNotFoundException(id: beaconId);

    return _beaconRowToEntity(
      beacon,
      author: authorRow,
      images: images,
    );
  }

  @override
  Future<BeaconEntity> updateDraftBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) => _database.withMutatingUser(userId, () async {
    final row = await _database.managers.beacons
        .filter(
          (e) => e.id.equals(beaconId) & e.userId.id.equals(userId),
        )
        .withReferences((p) => p(userId: true))
        .getSingleOrNull();

    if (row == null) {
      throw const BeaconCreateException(
        description: 'Request is not an editable draft',
      );
    }
    final (existing, _) = row;

    if (existing.status != BeaconStatus.draft.smallintValue) {
      throw const BeaconCreateException(
        description: 'Request is not an editable draft',
      );
    }

    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update(
          (o) => o(
            title: Value(title),
            description: Value(description),
            context: Value(_beaconContextForDb(context)),
            tags: Value(
              tags == null || tags.isEmpty ? '' : tags.join(','),
            ),
            lat: Value(latitude),
            long: Value(longitude),
            startAt: Value(startAt == null ? null : PgDateTime(startAt)),
            endAt: Value(endAt == null ? null : PgDateTime(endAt)),
            deadlineDate: Value(
              deadlineDate == null ? null : PgDate.fromDateTime(deadlineDate),
            ),
            heroIconId: _heroValue(hero.icon),
            heroColorId: _heroValue(hero.color),
            addressLabel: Value(addressLabel),
            isDiscoverable: isDiscoverableProvided
                ? Value(isDiscoverable!)
                : const Value.absent(),
          ),
        );

    return getBeaconById(beaconId: beaconId, filterByUserId: userId);
  });

  @override
  Future<BeaconEntity> updateBeacon({
    required String beaconId,
    required String userId,
    required String title,
    required String description,
    String? context,
    Set<String>? tags,
    Set<String>? needs,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? deadlineDate,
    double? latitude,
    double? longitude,
    String? primaryNeedSlug,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    String? addressLabel,
    bool? isDiscoverable,
    bool isDiscoverableProvided = false,
  }) => _database.withMutatingUser(userId, () async {
    // Serialize editable state transitions before reading the old deadline.
    await _database
        .customSelect(
          r'''SELECT 1 FROM public.beacon WHERE id = $1 AND user_id = $2 FOR UPDATE''',
          variables: [Variable<String>(beaconId), Variable<String>(userId)],
        )
        .get();
    final row = await _database.managers.beacons
        .filter(
          (e) => e.id.equals(beaconId) & e.userId.id.equals(userId),
        )
        .getSingleOrNull();

    if (row == null) {
      throw const BeaconCreateException(
        description: 'Request not found or not owned by user',
      );
    }

    final current = BeaconStatus.fromSmallint(row.status);
    if (!current.allowsEdit) {
      throw const BeaconCreateException(
        description: 'Only open or wrapping-up requests can be edited',
      );
    }

    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update(
          (o) => o(
            title: Value(title),
            description: Value(description),
            context: Value(_beaconContextForDb(context)),
            tags: Value(
              tags == null || tags.isEmpty ? '' : tags.join(','),
            ),
            lat: Value(latitude),
            long: Value(longitude),
            startAt: Value(startAt == null ? null : PgDateTime(startAt)),
            endAt: Value(endAt == null ? null : PgDateTime(endAt)),
            deadlineDate: Value(
              deadlineDate == null ? null : PgDate.fromDateTime(deadlineDate),
            ),
            heroIconId: _heroValue(hero.icon),
            heroColorId: _heroValue(hero.color),
            addressLabel: Value(addressLabel),
            isDiscoverable: isDiscoverableProvided
                ? Value(isDiscoverable!)
                : const Value.absent(),
          ),
        );

    return getBeaconById(
      beaconId: beaconId,
      filterByUserId: userId,
    );
  });

  @override
  Future<void> deleteBeaconById(
    String id, {
    required String userId,
  }) => _database.withMutatingUser(userId, () async {
    // A draft's copied facts own duplicated images; drop them with it.
    await _database.customStatement(
      'WITH ${copiedFactImageCleanupCtes(factFilter: r'f.beacon_id = $1::text', actorParam: r'$2')} '
      'SELECT 1',
      [id, userId],
    );
    await _database.managers.beacons.filter((e) => e.id.equals(id)).delete();
  });

  @override
  Future<List<String>> copiedFactFileKeys(String beaconId) async => [
    for (final row
        in await _database
            .customSelect(
              'WITH ${copiedFactFilesCte(factFilter: r'f.beacon_id = $1::text')} '
              'SELECT file_key FROM copied_files',
              variables: [Variable<String>(beaconId)],
            )
            .get())
      row.read<String>('file_key'),
  ];

  @override
  Future<T> runInBeaconStateTransaction<T>({
    required String beaconId,
    required String userId,
    required Future<T> Function(BeaconEntity locked) fn,
  }) => _database.withMutatingUser(userId, () async {
    final row = await _database
        .customSelect(
          r'SELECT id FROM public.beacon WHERE id = $1 FOR UPDATE',
          variables: [Variable<String>(beaconId)],
        )
        .getSingleOrNull();
    if (row == null) throw IdNotFoundException(id: beaconId);

    final locked = await getBeaconById(beaconId: beaconId);
    return fn(locked);
  });

  // Not a constructor dependency: a DI edge to the lock reorders registration
  // of the singletons that depend on this repository.
  @override
  Future<void> lockPostForMutation(String beaconId) =>
      PostLockRepository(_database).lockForPostMutation(beaconId);

  @override
  Future<void> setForwardPolicy({
    required String beaconId,
    required BeaconForwardPolicyValue policy,
  }) async {
    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update((o) => o(forwardPolicy: Value(policy.value)));
  }

  @override
  Future<void> updatePostDraft({
    required String beaconId,
    required String userId,
    required String description,
    required BeaconForwardPolicyValue forwardPolicy,
    BeaconHeroPatch hero = const BeaconHeroPatch(),
    int? lifetimeHours,
  }) => _database.withMutatingUser(userId, () async {
    final affected = await _database.customUpdate(
      r'''
UPDATE public.beacon
SET description = $3,
    forward_policy = $4,
    post_lifetime_hours = $5,
    hero_icon_id = CASE WHEN $6 THEN $7 ELSE hero_icon_id END,
    hero_color_id = CASE WHEN $8 THEN $9 ELSE hero_color_id END,
    updated_at = now()
WHERE id = $1
  AND user_id = $2
  AND (status = 3 OR (status = 0 AND post_root_message_id IS NULL))
  AND kind = 1''',
      variables: [
        Variable<String>(beaconId),
        Variable<String>(userId),
        Variable<String>(description),
        Variable<int>(forwardPolicy.value),
        Variable<int>(lifetimeHours),
        Variable<bool>(hero.icon != null),
        Variable<String>(hero.icon?.value),
        Variable<bool>(hero.color != null),
        Variable<String>(hero.color?.value),
      ],
      updates: {_database.beacons},
    );
    if (affected == 0) {
      throw const BeaconCreateException(
        description: 'Post is not an editable draft',
      );
    }
  });

  @override
  Future<int?> postDraftLifetimeHours(String beaconId) async {
    final row = await _database
        .customSelect(
          r'SELECT post_lifetime_hours FROM public.beacon WHERE id = $1',
          variables: [Variable<String>(beaconId)],
          readsFrom: {_database.beacons},
        )
        .getSingleOrNull();
    return row?.read<int?>('post_lifetime_hours');
  }

  @override
  Future<void> clearPostDraftComposerFields(String beaconId) =>
      _database.customUpdate(
        r'''
UPDATE public.beacon
SET description = '',
    post_lifetime_hours = NULL
WHERE id = $1 AND kind = 1''',
        variables: [Variable<String>(beaconId)],
        updates: {_database.beacons},
      );

  static const _draftAttachmentColumns =
      'id, image_id::text AS image_id, file_url, mime, size_bytes, file_name';

  static PostDraftAttachment _draftAttachment(QueryRow row) => (
    id: row.read<String>('id'),
    upload: (
      imageId: row.read<String?>('image_id'),
      storagePath: row.read<String?>('file_url'),
      mime: row.read<String>('mime'),
      sizeBytes: row.read<int>('size_bytes'),
      displayName: row.read<String>('file_name'),
    ),
  );

  @override
  Future<List<PostDraftAttachment>> postDraftAttachments(
    String beaconId,
  ) async {
    final rows = await _database
        .customSelect(
          'SELECT $_draftAttachmentColumns '
          'FROM public.post_draft_attachment '
          r'WHERE beacon_id = $1 ORDER BY position, id',
          variables: [Variable<String>(beaconId)],
        )
        .get();
    return rows.map(_draftAttachment).toList();
  }

  @override
  Future<({String body, List<UploadedRoomAttachment> attachments})> postContent(
    String beaconId,
  ) async {
    // Publishing moves the text and the attachments to the root message and
    // clears the draft's.
    final post = await _database
        .customSelect(
          r'''
SELECT COALESCE(root.body, b.description) AS body
FROM public.beacon b
LEFT JOIN public.beacon_room_message root ON root.id = b.post_root_message_id
WHERE b.id = $1 AND b.kind = 1''',
          variables: [Variable<String>(beaconId)],
        )
        .getSingle();
    final attachments = await _database
        .customSelect(
          '''
SELECT $_draftAttachmentColumns
FROM (
  SELECT a.id, a.image_id, a.file_url, a.mime, a.size_bytes, a.file_name,
         a.position
  FROM public.beacon b
  JOIN public.beacon_room_message_attachment a
    ON a.message_id = b.post_root_message_id
  WHERE b.id = \$1
  UNION ALL
  SELECT a.id, a.image_id, a.file_url, a.mime, a.size_bytes, a.file_name,
         a.position
  FROM public.post_draft_attachment a
  WHERE a.beacon_id = \$1
) a
WHERE image_id IS NOT NULL OR file_url IS NOT NULL
ORDER BY position, id''',
          variables: [Variable<String>(beaconId)],
        )
        .get();
    return (
      body: post.read<String>('body'),
      attachments: [
        for (final row in attachments) _draftAttachment(row).upload,
      ],
    );
  }

  @override
  Future<String> insertPostDraftAttachment({
    required String beaconId,
    required UploadedRoomAttachment upload,
  }) async {
    final row = await _database
        .customSelect(
          r'''
INSERT INTO public.post_draft_attachment
  (beacon_id, kind, image_id, file_url, mime, size_bytes, file_name, position)
SELECT $1, $2, $3::uuid, $4, $5, $6, $7,
       COALESCE(MAX(position) + 1, 0)
FROM public.post_draft_attachment
WHERE beacon_id = $1
RETURNING id''',
          variables: [
            Variable<String>(beaconId),
            Variable<int>(
              upload.imageId == null
                  ? BeaconRoomMessageAttachmentKind.file
                  : BeaconRoomMessageAttachmentKind.image,
            ),
            Variable<String>(upload.imageId),
            Variable<String>(upload.storagePath),
            Variable<String>(upload.mime),
            Variable<int>(upload.sizeBytes),
            Variable<String>(upload.displayName),
          ],
        )
        .getSingle();
    return row.read<String>('id');
  }

  @override
  Future<PostDraftAttachment?> deletePostDraftAttachment({
    required String beaconId,
    required String attachmentId,
  }) async {
    final row = await _database
        .customSelect(
          'DELETE FROM public.post_draft_attachment '
          r'WHERE beacon_id = $1 AND id = $2 '
          'RETURNING $_draftAttachmentColumns',
          variables: [
            Variable<String>(beaconId),
            Variable<String>(attachmentId),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _draftAttachment(row);
  }

  @override
  Future<void> deletePostDraftAttachments(String beaconId) =>
      _database.customStatement(
        r'DELETE FROM public.post_draft_attachment WHERE beacon_id = $1',
        [beaconId],
      );

  @override
  Future<void> setPostLifetime({
    required String beaconId,
    required Duration lifetime,
  }) => _database.customUpdate(
    r'''
UPDATE public.beacon
SET expires_at = published_at + make_interval(secs => $2),
    expiry_warning_eligible = $3
WHERE id = $1 AND kind = 1 AND status = 0''',
    variables: [
      Variable<String>(beaconId),
      Variable<double>(lifetime.inSeconds.toDouble()),
      Variable<bool>(lifetime > BeaconPostLifetime.warnBefore),
    ],
    updates: {_database.beacons},
  );

  @override
  Future<void> postClosedMessage({
    required String postId,
    required String reason,
    String? childBeaconId,
    String? title,
  }) => _database.customInsert(
    r'''
INSERT INTO public.beacon_room_message
  (beacon_id, body, system_message_kind, system_payload, created_at)
VALUES ($1, '', $2, jsonb_strip_nulls(jsonb_build_object(
    'reason', $3::text, 'childBeaconId', $4::text, 'title', $5::text)),
  -- After the bud's «made the request» notice of the same transaction
  -- (whose default is now(), the transaction start): equal stamps would
  -- order the two by random id (#666).
  clock_timestamp())
''',
    variables: [
      Variable<String>(postId),
      Variable<int>(BeaconRoomSystemMessageKind.postClosed),
      Variable<String>(reason),
      Variable<String>(childBeaconId),
      Variable<String>(title),
    ],
  );

  @override
  Future<void> endPostNow(String postId) => _database.customUpdate(
    r'''
UPDATE public.beacon SET expires_at = least(expires_at, now())
WHERE id = $1 AND kind = 1''',
    variables: [Variable<String>(postId)],
    updates: {_database.beacons},
  );

  @override
  Future<Map<String, String>> postPendingInviteCodes({
    required String postId,
    required String authorId,
  }) async {
    final rows = await _database
        .customSelect(
          '''
SELECT f.phantom_id, i.id
FROM public.phantom_pending_forward f
JOIN public.invitation i ON i.phantom_id = f.phantom_id AND i.user_id = f.sender_id
JOIN public.beacon b ON b.id = f.beacon_id
WHERE f.beacon_id = \$1 AND f.sender_id = \$2 AND f.state = 'pending'
  AND i.invited_id IS NULL AND $postIsOpenSql
''',
          variables: [
            Variable.withString(postId),
            Variable.withString(authorId),
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('phantom_id'): row.read<String>('id'),
    };
  }

  @override
  Future<DateTime?> postExpiresAt(String postId) async {
    // `timestamptz` through customSelect: read the text, Drift would misdecode.
    final rows = await _database
        .customSelect(
          'SELECT expires_at::text AS expires_at FROM public.beacon '
          r'WHERE id = $1',
          variables: [Variable<String>(postId)],
          readsFrom: {_database.beacons},
        )
        .get();
    final text = rows.isEmpty ? null : rows.single.read<String?>('expires_at');
    return text == null ? null : DateTime.parse(text).toUtc();
  }

  @override
  Future<void> setPostExpiresAt({
    required String postId,
    required DateTime expiresAt,
  }) => _database.customUpdate(
    r'''
UPDATE public.beacon SET expires_at = $2
WHERE id = $1 AND kind = 1 AND status = 0''',
    variables: [
      Variable<String>(postId),
      Variable(PgDateTime(expiresAt.toUtc()), PgTypes.timestampWithTimezone),
    ],
    updates: {_database.beacons},
  );

  @override
  Future<void> setPostRootMessage({
    required String beaconId,
    required String messageId,
  }) async {
    final linked = await _database
        .customSelect(
          'UPDATE public.beacon SET post_root_message_id = \$2 '
          'WHERE id = \$1 AND post_root_message_id IS NULL '
          'RETURNING user_id',
          variables: [Variable<String>(beaconId), Variable<String>(messageId)],
        )
        .getSingleOrNull();
    // The Post becomes visible with its root message: the facts copied into
    // its draft are announced right after it, once.
    if (linked != null) {
      await _announceCopiedFacts(
        beaconId: beaconId,
        actorId: linked.read<String>('user_id'),
      );
    }
  }

  @override
  Future<bool> isPostAddressee({
    required String beaconId,
    required String userId,
  }) async {
    final rows = await _database
        .customSelect(
          r'SELECT 1 FROM public.beacon_participant bp '
          r'JOIN public.beacon b ON b.id = bp.beacon_id '
          r'WHERE bp.beacon_id = $1 AND bp.user_id = $2 AND bp.role = 6 '
          r'AND b.user_id <> bp.user_id',
          variables: [Variable<String>(beaconId), Variable<String>(userId)],
        )
        .get();
    return rows.isNotEmpty;
  }

  @override
  Future<void> leavePostAsAddressee({
    required String beaconId,
    required String userId,
  }) async {
    // Before the status, which alone means a plain dismissal. Leaving is no
    // answer to whoever forwarded the Post.
    await _database.customStatement(
      r'SELECT public.contact_record_cant_help($1, $2, false)',
      [beaconId, userId],
    );
    await _database.customStatement(
      r'UPDATE public.inbox_item SET status = 2 '
      r'WHERE beacon_id = $1 AND user_id = $2',
      [beaconId, userId],
    );
    await _database.customStatement(
      r'UPDATE public.beacon_participant '
      r'SET room_access = 5, updated_at = now() '
      r'WHERE beacon_id = $1 AND user_id = $2',
      [beaconId, userId],
    );
  }

  @override
  Future<void> returnToPostAsAddressee({
    required String beaconId,
    required String userId,
  }) async {
    await _database.customStatement(
      r'UPDATE public.inbox_item SET status = 1 '
      r'WHERE beacon_id = $1 AND user_id = $2',
      [beaconId, userId],
    );
    await _database.customStatement(
      r'UPDATE public.beacon_participant '
      r'SET room_access = 0, updated_at = now() '
      r'WHERE beacon_id = $1 AND user_id = $2',
      [beaconId, userId],
    );
    await _database.customStatement(
      r'SELECT public.post_reconcile_admission($1, $2)',
      [beaconId, userId],
    );
  }

  @override
  Future<void> recordBeaconStatusTransition({
    required String beaconId,
    required BeaconStatus fromStatus,
    required BeaconStatus toStatus,
    required String reason,
    required String? actorId,
  }) => _database.withJoinedTransaction(() async {
    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update(
          (o) => o(
            status: Value(toStatus.smallintValue),
            statusChangedAt: Value(PgDateTime(DateTime.timestamp())),
          ),
        );
    await _insertBeaconLifecycleEvent(
      beaconId: beaconId,
      fromStatus: fromStatus,
      toStatus: toStatus,
      reason: reason,
      actorId: actorId,
    );
    await _insertStatusChangedRoomLine(
      beaconId: beaconId,
      fromStatus: fromStatus,
      toStatus: toStatus,
      reason: reason,
      actorId: actorId,
    );
  }, actorUserId: actorId);

  /// U090 — the discussion says when a Request's status changed, so a member
  /// coming back sees it there instead of a header that silently changed.
  ///
  /// A system line (`system_message_kind` set): it bumps no activity and
  /// counts as no unread message, like the other system lines. Requests
  /// only — a Post has its own closed notice — and not for a deletion.
  Future<void> _insertStatusChangedRoomLine({
    required String beaconId,
    required BeaconStatus fromStatus,
    required BeaconStatus toStatus,
    required String reason,
    required String? actorId,
  }) async {
    if (fromStatus == toStatus || toStatus == BeaconStatus.deleted) return;
    await _database.customInsert(
      r'''
INSERT INTO public.beacon_room_message
  (beacon_id, author_id, body, system_message_kind, system_payload)
SELECT b.id, $2, '', $3, $4::text::jsonb
FROM public.beacon b
WHERE b.id = $1 AND b.kind = 0
''',
      variables: [
        Variable<String>(beaconId),
        Variable<String>(actorId),
        const Variable<int>(BeaconRoomSystemMessageKind.statusChanged),
        Variable<String>(
          jsonEncode({
            'version': 1,
            'fromStatus': fromStatus.smallintValue,
            'toStatus': toStatus.smallintValue,
            'reason': reason,
          }),
        ),
      ],
    );
  }

  @override
  Future<void> addImage({
    required String beaconId,
    required String imageId,
    required int position,
  }) => _database.managers.beaconImages.create(
    (o) => o(
      beaconId: beaconId,
      imageId: UuidValue.fromString(imageId),
      position: Value(position),
    ),
  );

  @override
  Future<void> removeImage({
    required String beaconId,
    required String imageId,
  }) => _database.managers.beaconImages
      .filter(
        (e) =>
            e.beaconId.id.equals(beaconId) &
            e.imageId.id(UuidValue.fromString(imageId)),
      )
      .delete();

  @override
  Future<int> getImageCount(String beaconId) => _database.managers.beaconImages
      .filter((e) => e.beaconId.id.equals(beaconId))
      .count();

  @override
  Future<int> countRecentByAuthor({
    required String userId,
    required Duration window,
  }) async {
    final since = DateTime.timestamp().subtract(window);
    final rows = await _database
        .customSelect(
          r'''
SELECT COUNT(*)::int AS c
FROM public.beacon
WHERE user_id = $1 AND created_at >= $2
''',
          variables: [
            Variable<String>(userId),
            Variable(TypedValue(Type.timestampTz, since)),
          ],
        )
        .getSingle();
    return rows.read<int>('c');
  }

  @override
  Future<void> reorderImages({
    required String beaconId,
    required List<String> imageIds,
  }) async {
    for (var i = 0; i < imageIds.length; i++) {
      await _database.managers.beaconImages
          .filter(
            (e) =>
                e.beaconId.id.equals(beaconId) &
                e.imageId.id(UuidValue.fromString(imageIds[i])),
          )
          .update((o) => o(position: Value(i)));
    }
  }

  @override
  Future<BeaconEntity> publishDraft({
    required String id,
    required String actorId,
  }) => _database.withMutatingUser(actorId, () async {
    return (() async {
      await _lockHierarchyThenBeacon(id);
      final existing = await _database.managers.beacons
          .filter(
            (e) => e.id.equals(id) & e.userId.id.equals(actorId),
          )
          .getSingleOrNull();

      if (existing == null) {
        throw const BeaconCreateException(
          description: 'Request not found or not owned',
        );
      }

      if (existing.status != BeaconStatus.draft.smallintValue) {
        return getBeaconById(beaconId: id, filterByUserId: actorId);
      }

      final publishedAt = DateTime.timestamp();
      await _database.managers.beacons
          .filter((e) => e.id.equals(id))
          .update(
            (o) => o(
              status: Value(BeaconStatus.open.smallintValue),
              statusChangedAt: Value(PgDateTime(publishedAt)),
              publishedAt: Value(PgDateTime(publishedAt)),
              expiresAt: existing.kind == BeaconKind.post.value
                  ? Value(PgDateTime(publishedAt.add(BeaconPostLifetime.max)))
                  : const Value.absent(),
              expiryWarningEligible: existing.kind == BeaconKind.post.value
                  ? const Value(true)
                  : const Value.absent(),
            ),
          );

      await _insertBeaconPublishedEvent(
        beaconId: id,
        actorId: actorId,
        title: existing.title,
      );
      // A Post announces its copied facts after its root message.
      if (existing.kind != BeaconKind.post.value) {
        await _announceCopiedFacts(beaconId: id, actorId: actorId);
      }

      return getBeaconById(beaconId: id, filterByUserId: actorId);
    })();
  });

  @override
  Future<BeaconEntity> publishChildDraft({
    required String childBeaconId,
    required String actorId,
  }) => _database.withMutatingUser(actorId, () async {
    return (() async {
      await _lockHierarchyThenBeacon(childBeaconId);
      final existing = await _database.managers.beacons
          .filter(
            (e) => e.id.equals(childBeaconId) & e.userId.id.equals(actorId),
          )
          .getSingleOrNull();

      if (existing == null) {
        throw const BeaconCreateException(
          description: 'Request not found or not owned',
        );
      }

      if (existing.status != BeaconStatus.draft.smallintValue) {
        return getBeaconById(beaconId: childBeaconId, filterByUserId: actorId);
      }

      final publishedAt = DateTime.timestamp();
      await _database.managers.beacons
          .filter((e) => e.id.equals(childBeaconId))
          .update(
            (o) => o(
              status: Value(BeaconStatus.open.smallintValue),
              statusChangedAt: Value(PgDateTime(publishedAt)),
              publishedAt: Value(PgDateTime(publishedAt)),
            ),
          );

      await _insertBeaconPublishedEvent(
        beaconId: childBeaconId,
        actorId: actorId,
        title: existing.title,
      );
      await _announceCopiedFacts(beaconId: childBeaconId, actorId: actorId);

      return getBeaconById(beaconId: childBeaconId, filterByUserId: actorId);
    })();
  });

  /// Lock order hierarchy scope -> beacon row, the same as deletion/erasure;
  /// the draft status is checked only after both are held.
  Future<void> _lockHierarchyThenBeacon(String beaconId) async {
    await _database
        .customSelect(
          "SELECT pg_advisory_xact_lock(hashtextextended('tentura.beacon_hierarchy.v1', 0))",
        )
        .get();
    await _database
        .customSelect(
          r'SELECT id FROM public.beacon WHERE id = $1 FOR UPDATE',
          variables: [Variable<String>(beaconId)],
        )
        .get();
  }

  /// Current text of the copied facts that publication announces.
  Future<List<String>> copiedFactTextsForPublication(String beaconId) async => [
    for (final row in await _copiedFactsForPublication(beaconId))
      row.read<String>('fact_text'),
  ];

  Future<List<QueryRow>> _copiedFactsForPublication(String beaconId) =>
      _database
          .customSelect(
            '''
SELECT f.id, f.fact_text
FROM public.beacon_fact_card f
JOIN public.beacon_fact_card_revision r
  ON r.fact_card_id = f.id AND r.seq = 1
WHERE f.beacon_id = \$1::text
  AND f.origin_fact_card_id IS NOT NULL
  AND f.status <> ${BeaconFactCardStatusBits.removed}
ORDER BY r.created_at, f.id
''',
            variables: [Variable<String>(beaconId)],
          )
          .get();

  /// One «facts brought» line (marker 20) by [actorId] for the beacon's live
  /// copied facts, and one `factPinned` event per fact pointing at it — the
  /// announcement a copy into a published beacon writes at once. Facts
  /// copied into a draft wait for it until the draft becomes visible. The
  /// line is stamped after every message already in the room.
  Future<void> _announceCopiedFacts({
    required String beaconId,
    required String actorId,
  }) async {
    final facts = await _copiedFactsForPublication(beaconId);
    if (facts.isEmpty) return;
    final factIds = [for (final r in facts) r.read<String>('id')];
    await _database.customUpdate(
      '''
WITH input AS (
  SELECT i.fact_id, i.event_id, i.ord, f.fact_text, f.origin_beacon_kind
  FROM unnest(\$3::text[], \$4::text[]) WITH ORDINALITY
       AS i(fact_id, event_id, ord)
  JOIN public.beacon_fact_card f ON f.id = i.fact_id
),
line AS (
  INSERT INTO public.beacon_room_message
    (id, beacon_id, author_id, body, semantic_marker, system_payload,
     mention_spans, created_at)
  SELECT \$5::text, \$1::text, \$2::text, '',
         ${BeaconRoomSemanticMarker.factsBrought},
         jsonb_build_object(
           'factCardIds', jsonb_agg(i.fact_id ORDER BY i.ord),
           'count', count(*),
           'originBeaconKind',
             CASE WHEN min(i.origin_beacon_kind) = max(i.origin_beacon_kind)
                  THEN min(i.origin_beacon_kind) END
         ) || CASE WHEN count(*) = 1
                   THEN jsonb_build_object(
                     'factText', left(min(i.fact_text), 160))
                   ELSE '{}'::jsonb END,
         '[]'::jsonb,
         GREATEST(
           clock_timestamp(),
           (SELECT max(m.created_at) + interval '1 microsecond'
            FROM public.beacon_room_message m
            WHERE m.beacon_id = \$1::text))
  FROM input i
  RETURNING id
)
INSERT INTO public.beacon_activity_event
  (id, beacon_id, visibility, type, actor_id, source_message_id, diff,
   fact_card_id)
SELECT i.event_id, \$1::text, ${BeaconActivityEventVisibilityBits.room},
       ${BeaconActivityEventTypeBits.factPinned}, \$2::text, l.id,
       jsonb_build_object('factCardId', i.fact_id, 'factText', i.fact_text),
       i.fact_id
FROM input i CROSS JOIN line l
''',
      variables: [
        Variable<String>(beaconId),
        Variable<String>(actorId),
        Variable(TypedValue(Type.textArray, factIds)),
        Variable(
          TypedValue(Type.textArray, [
            for (final _ in factIds) BeaconActivityEventEntity.newId,
          ]),
        ),
        Variable<String>(generateId('R')),
      ],
      updates: {
        _database.beaconRoomMessages,
        _database.beaconActivityEvents,
      },
    );
  }

  Future<void> _insertBeaconPublishedEvent({
    required String beaconId,
    required String actorId,
    String? title,
  }) async {
    final diff = <String, Object?>{};
    final trimmedTitle = title?.trim();
    if (trimmedTitle != null && trimmedTitle.isNotEmpty) {
      diff['title'] = trimmedTitle;
    }

    await _database.managers.beaconActivityEvents.create(
      (o) => o(
        id: Value(BeaconActivityEventEntity.newId),
        beaconId: beaconId,
        visibility: BeaconActivityEventVisibilityBits.public,
        type: BeaconActivityEventTypeBits.beaconPublished,
        actorId: Value(actorId),
        diff: diff.isEmpty ? const Value(null) : Value(diff),
        createdAt: const Value.absent(),
      ),
    );
  }

  Future<void> _insertBeaconLifecycleEvent({
    required String beaconId,
    required BeaconStatus fromStatus,
    required BeaconStatus toStatus,
    required String reason,
    required String? actorId,
  }) async {
    await _database.managers.beaconActivityEvents.create(
      (o) => o(
        id: Value(BeaconActivityEventEntity.newId),
        beaconId: beaconId,
        visibility: BeaconActivityEventVisibilityBits.public,
        type: BeaconActivityEventTypeBits.beaconLifecycleChanged,
        actorId: actorId == null ? const Value(null) : Value(actorId),
        diff: Value(<String, Object?>{
          'fromState': fromStatus.smallintValue,
          'toState': toStatus.smallintValue,
          'fromStatus': fromStatus.smallintValue,
          'toStatus': toStatus.smallintValue,
          'reason': reason,
        }),
        createdAt: const Value.absent(),
      ),
    );
  }

  Future<List<Image>> _getBeaconImages(String beaconId) async {
    final beaconImageRows = await _database.managers.beaconImages
        .filter((e) => e.beaconId.id.equals(beaconId))
        .orderBy((e) => e.position.asc())
        .get();

    if (beaconImageRows.isEmpty) return const [];

    final imageIds = beaconImageRows.map((e) => e.imageId).toList();
    final imageRows = await _database.managers.images
        .filter((e) => e.id.isIn(imageIds))
        .get();

    final imageMap = {for (final img in imageRows) img.id: img};
    return [
      for (final bi in beaconImageRows) ?imageMap[bi.imageId],
    ];
  }

  @override
  Future<BeaconMediaSnapshot> getMediaSnapshot(String beaconId) async {
    final attachedRows = await _database.managers.beaconImages
        .filter((e) => e.beaconId.id.equals(beaconId))
        .orderBy((e) => e.position.asc())
        .get();
    final stagedRows = await _database.managers.beaconImageStages
        .filter((e) => e.beaconId.id.equals(beaconId))
        .get();
    return BeaconMediaSnapshot(
      attachedImageIds: [for (final row in attachedRows) row.imageId.uuid],
      stagedImageIds: {for (final row in stagedRows) row.imageId.uuid},
    );
  }

  @override
  Future<void> insertStage({
    required String beaconId,
    required String imageId,
  }) => _database.managers.beaconImageStages.create(
    (o) => o(beaconId: beaconId, imageId: UuidValue.fromString(imageId)),
  );

  @override
  Future<void> deleteStage({required String imageId}) => _database
      .managers
      .beaconImageStages
      .filter((e) => e.imageId.id(UuidValue.fromString(imageId)))
      .delete();

  @override
  Future<void> setCover({
    required String beaconId,
    required String? coverImageId,
    required BeaconCoverSource coverSource,
  }) => _database.managers.beacons
      .filter((e) => e.id.equals(beaconId))
      .update(
        (o) => o(
          coverImageId: coverImageId == null
              ? const Value(null)
              : Value(UuidValue.fromString(coverImageId)),
          coverSource: Value(coverSource.wireValue),
          coverThumbImageId: const Value(null),
        ),
      );

  @override
  Future<List<String>> replaceMedia({
    required String beaconId,
    required List<String> imageIds,
    required String? coverImageId,
    required BeaconCoverSource coverSource,
    String? coverThumbImageId,
  }) async {
    final currentAttachedIds =
        (await _database.managers.beaconImages
                .filter((e) => e.beaconId.id.equals(beaconId))
                .get())
            .map((e) => e.imageId.uuid)
            .toSet();
    final currentStagedIds =
        (await _database.managers.beaconImageStages
                .filter((e) => e.beaconId.id.equals(beaconId))
                .get())
            .map((e) => e.imageId.uuid)
            .toSet();

    final desired = imageIds.toSet();
    final toDetach = currentAttachedIds.difference(desired);
    // A staged cover thumbnail is promoted below, not discarded: the caller
    // garbage-collects every id returned here (B006).
    final toDiscardStage = currentStagedIds.difference({
      ...desired,
      ?coverThumbImageId,
    });

    for (final imageId in toDetach) {
      await _database.managers.beaconImages
          .filter(
            (e) =>
                e.beaconId.id.equals(beaconId) &
                e.imageId.id(UuidValue.fromString(imageId)),
          )
          .delete();
    }
    for (final imageId in toDiscardStage) {
      await _database.managers.beaconImageStages
          .filter((e) => e.imageId.id(UuidValue.fromString(imageId)))
          .delete();
    }

    // Deferrable `beacon_image_position_uq` permits transient duplicate
    // positions here; it is enforced at commit.
    for (var i = 0; i < imageIds.length; i++) {
      final imageId = imageIds[i];
      if (currentAttachedIds.contains(imageId)) {
        await _database.managers.beaconImages
            .filter(
              (e) =>
                  e.beaconId.id.equals(beaconId) &
                  e.imageId.id(UuidValue.fromString(imageId)),
            )
            .update((o) => o(position: Value(i)));
      } else {
        await _database.managers.beaconImageStages
            .filter((e) => e.imageId.id(UuidValue.fromString(imageId)))
            .delete();
        await _database.managers.beaconImages.create(
          (o) => o(
            beaconId: beaconId,
            imageId: UuidValue.fromString(imageId),
            position: Value(i),
          ),
        );
      }
    }

    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update(
          (o) => o(
            coverImageId: coverImageId == null
                ? const Value(null)
                : Value(UuidValue.fromString(coverImageId)),
            coverSource: Value(coverSource.wireValue),
            coverThumbImageId: coverThumbImageId == null
                ? const Value(null)
                : Value(UuidValue.fromString(coverThumbImageId)),
          ),
        );

    if (coverThumbImageId != null &&
        currentStagedIds.contains(coverThumbImageId)) {
      await deleteStage(imageId: coverThumbImageId);
    }

    return [...toDetach, ...toDiscardStage];
  }

  @override
  Future<int> reviewReopenCount(String beaconId) async {
    final row = await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .getSingle();
    return row.reviewReopenCount;
  }

  @override
  Future<void> incrementReviewReopenCount(String beaconId) async {
    final row = await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .getSingle();
    await _database.managers.beacons
        .filter((e) => e.id.equals(beaconId))
        .update(
          (o) => o(reviewReopenCount: Value(row.reviewReopenCount + 1)),
        );
  }

  @override
  Future<List<BeaconStageRow>> staleStages({
    required DateTime olderThan,
    int limit = 100,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT s.beacon_id, s.image_id, s.staged_at, b.user_id AS author_id
FROM public.beacon_image_stage AS s
JOIN public.beacon AS b ON b.id = s.beacon_id
WHERE s.staged_at <= $1
ORDER BY s.staged_at, s.beacon_id, s.image_id
LIMIT $2
''',
          variables: [
            Variable(TypedValue(Type.timestampTz, olderThan.toUtc())),
            Variable(TypedValue(Type.integer, limit)),
          ],
        )
        .get();
    return [
      for (final row in rows)
        BeaconStageRow(
          beaconId: row.read<String>('beacon_id'),
          imageId: _readUuid(row, 'image_id'),
          authorId: row.read<String>('author_id'),
          stagedAt: readRowTimestamp(row, 'staged_at')!.toUtc(),
        ),
    ];
  }

  static String _readUuid(QueryRow row, String column) {
    final value = row.data[column];
    return value is UuidValue ? value.uuid : value.toString();
  }
}

List<PostParticipantPreview> _parseParticipantPreviews(String json) {
  final decoded = jsonDecode(json);
  if (decoded is! List) {
    throw const FormatException('Expected Post participant previews');
  }
  return [
    for (final value in decoded)
      switch (value) {
        {
          'user_id': final String id,
          'display_name': final String name,
          'image_id': final String? imageId,
        } =>
          PostParticipantPreview(
            id: id,
            displayName: name,
            avatar: imageId == null
                ? kAvatarPlaceholderUrl
                : uploadedImageUrl(id, imageId),
          ),
        _ => throw const FormatException('Invalid Post participant preview'),
      },
  ];
}
