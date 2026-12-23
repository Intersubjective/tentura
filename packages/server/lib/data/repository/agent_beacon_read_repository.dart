import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/agent_beacon_read_repository_port.dart';

import '../database/tentura_db.dart';
import 'constellation_field_repository.dart' show readCustomSelectTimestamptz;

final class AgentBeaconReadRepository implements AgentBeaconReadRepositoryPort {
  const AgentBeaconReadRepository(this._db);

  final TenturaDb _db;

  /// Only the immutable text that a member can release by restoring or
  /// quoting a revision. Used for the private-text check, never returned.
  Future<String?> factRevisionText(
    String user,
    String beacon,
    String fact,
    int seq,
  ) async {
    final row = await _db
        .customSelect(
          r'''
SELECT r.fact_text FROM public.beacon_fact_card_revision r
JOIN public.beacon_fact_card f ON f.id = r.fact_card_id
CROSS JOIN public.beacon_fact_access($2::text, $1::text) a
WHERE a.can_use_room AND NOT a.is_draft AND f.beacon_id = $2::text
  AND f.id = $3::text AND r.seq = $4::int AND f.status IN (0, 1)
''',
          variables: [
            Variable.withString(user),
            Variable.withString(beacon),
            Variable.withString(fact),
            Variable.withInt(seq),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('fact_text');
  }

  @override
  Future<List<String>?> admittedHelpers({
    required String viewerId,
    required String beaconId,
    required String? after,
    required int limit,
    bool acquaintancesOnly = false,
  }) async {
    final rows = await _db
        .customSelect(
          r'''
SELECT h.user_id FROM public.beacon b
LEFT JOIN public.beacon_admitted_helper h ON h.beacon_id = b.id
  AND NOT public.block_hides($1, h.user_id)
  AND ($3::text IS NULL OR h.user_id COLLATE "C" > $3)
  AND (NOT $5::boolean OR EXISTS (
    SELECT FROM public."user" u, json_build_object('x-hasura-user-id', $1::text) AS session
    WHERE u.id = h.user_id AND (public.user_get_my_vote(u, session) > 0
      OR public.user_get_shares_episode_with_viewer(u, session))))
WHERE b.id = $2 AND b.kind = 0 AND public.beacon_can_read_admitted_helpers(b.id, $1)
ORDER BY h.user_id COLLATE "C" LIMIT $4
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable<String>(after),
            Variable.withInt(limit),
            Variable.withBool(acquaintancesOnly),
          ],
        )
        .get();
    if (rows.isEmpty) return null;
    return [for (final row in rows) ?row.readNullable<String>('user_id')];
  }

  @override
  Future<List<({String userId, int status})>?> helpOffers({
    required String viewerId,
    required String beaconId,
    required String? after,
    required int limit,
  }) async {
    final rows = await _db
        .customSelect(
          r'''
SELECT h.user_id, h.status FROM public.beacon b
LEFT JOIN public.beacon_help_offer h ON h.beacon_id = b.id
  AND NOT public.block_hides($1, h.user_id)
  AND ($3::text IS NULL OR h.user_id COLLATE "C" > $3)
WHERE b.id = $2 AND b.kind = 0 AND public.beacon_can_read_involvement(b.id, $1)
ORDER BY h.user_id COLLATE "C" LIMIT $4
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable<String>(after),
            Variable.withInt(limit),
          ],
        )
        .get();
    if (rows.isEmpty) return null;
    return [
      for (final row in rows)
        if (row.readNullable<String>('user_id') case final id?)
          (userId: id, status: row.read<int>('status')),
    ];
  }

  @override
  Future<bool> hasLeftPost({
    required String viewerId,
    required String postId,
  }) async {
    final row = await _db
        .customSelect(
          r'''
SELECT 1 FROM public.beacon_participant bp
JOIN public.beacon b ON b.id = bp.beacon_id
WHERE bp.user_id = $1 AND bp.beacon_id = $2 AND bp.role = $3
  AND bp.room_access = $4 AND b.kind = 1 AND b.status IN (0, 6)
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(postId),
            Variable.withInt(BeaconParticipantRoleBits.addressee),
            Variable.withInt(RoomAccessBits.left),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<List<String>?> firstResponders({
    required String viewerId,
    required String postId,
    required String? after,
    required int limit,
  }) async {
    // Keep an empty authorized page distinct from an unavailable Post.
    final rows = await _db
        .customSelect(
          r'''
SELECT r.user_id FROM public.post_my_posts($1) p
LEFT JOIN public.post_first_response r ON r.beacon_id = p.id
  AND ($3::text IS NULL OR r.user_id COLLATE "C" > $3)
WHERE p.id = $2 AND p.is_author
ORDER BY r.user_id COLLATE "C" LIMIT $4
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(postId),
            Variable<String>(after),
            Variable.withInt(limit),
          ],
        )
        .get();
    if (rows.isEmpty) return null;
    return [for (final row in rows) ?row.readNullable<String>('user_id')];
  }

  static const _readableRequest = r'''
b.kind = 0 AND b.status NOT IN (2, 3) AND b.published_at IS NOT NULL
  AND public.beacon_can_read_content(b.id, $1)
''';

  /// The viewer's own Request draft, which only its author may read.
  static const _ownDraft = r'b.kind = 0 AND b.status = 3 AND b.user_id = $1';

  @override
  Future<List<AgentBeaconListItem>> listRequests({
    required String viewerId,
    required String? after,
    required int limit,
    AgentRequestSearch? search,
  }) async {
    final rows = await _db
        .customSelect(
          r'''
WITH members AS (
  -- Requests whose hierarchy the viewer may read (m0319
  -- beacon_can_read_content: contextChild and contextAncestor).
  SELECT id FROM public.beacon WHERE user_id = $1
  UNION
  SELECT beacon_id FROM public.beacon_steward WHERE user_id = $1
  UNION
  SELECT beacon_id FROM public.beacon_participant
  WHERE user_id = $1 AND (role = $9 OR room_access = $4)
), relations AS (
  SELECT id, 0 AS priority FROM public.beacon WHERE user_id = $1
  UNION ALL
  SELECT beacon_id, 1 FROM public.beacon_participant
  WHERE user_id = $1 AND room_access = $4
  UNION ALL
  SELECT beacon_id, 2 FROM public.beacon_forward_edge
  WHERE recipient_id = $1 AND cancelled_at IS NULL
  UNION ALL
  SELECT beacon_id, 3 FROM public.beacon_steward WHERE user_id = $1
  UNION ALL
  SELECT beacon_id, 4 FROM public.beacon_help_offer
  WHERE user_id = $1 AND status = 0
  UNION ALL
  SELECT child.id, 5 FROM members
  JOIN public.beacon child ON child.parent_beacon_id = members.id
  UNION ALL
  SELECT a.ancestor_id, 5 FROM members
  JOIN public.beacon_ancestor a ON a.beacon_id = members.id
), involved AS (
  SELECT id, min(priority) AS priority FROM relations GROUP BY id
)
SELECT b.id, b.title, b.user_id, u.display_name, b.status, involved.priority
FROM involved
JOIN public.beacon b ON b.id = involved.id
LEFT JOIN public."user" u ON u.id = b.user_id
'''
          'WHERE ($_readableRequest OR (\$5 AND $_ownDraft))'
          r'''
  AND ($2::text IS NULL OR b.id COLLATE "C" > $2)
  AND ($6::int IS NULL OR b.status = $6)
  AND ($7::int IS NULL OR involved.priority = $7)
  AND NOT EXISTS (
    SELECT 1 FROM unnest($8::text[]) word
    WHERE strpos(replace(lower(b.title || ' ' || b.description), 'ё', 'е'),
                 word) = 0
  )
ORDER BY b.id COLLATE "C"
LIMIT $3
''',
          variables: [
            Variable.withString(viewerId),
            Variable<String>(after),
            Variable.withInt(limit),
            Variable.withInt(RoomAccessBits.admitted),
            Variable.withBool(search != null),
            Variable<int>(search?.status?.smallintValue),
            Variable<int>(search?.relation?.index),
            Variable(
              TypedValue(Type.textArray, search?.words ?? const <String>[]),
            ),
            Variable.withInt(BeaconParticipantRoleBits.helper),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          id: row.read<String>('id'),
          title: row.read<String>('title'),
          authorId: row.readNullable<String>('user_id'),
          authorName: row.readNullable<String>('display_name'),
          status: BeaconStatus.fromSmallint(row.read<int>('status')),
          relation: AgentBeaconRelation.values[row.read<int>('priority')],
        ),
    ];
  }

  @override
  Future<AgentBeaconSummary?> readRequest({
    required String beaconId,
    required String viewerId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT b.id, b.title, b.description, b.user_id, u.display_name
FROM public.beacon b
LEFT JOIN public."user" u ON u.id = b.user_id
WHERE b.id = \$2 AND ($_readableRequest OR $_ownDraft)
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    return (
      id: row.read<String>('id'),
      title: row.read<String>('title'),
      description: row.read<String>('description'),
      authorId: row.readNullable<String>('user_id'),
      authorName: row.readNullable<String>('display_name'),
    );
  }

  /// The caller's own Request saved under [clientOpId], if any.
  Future<String?> ownRequestByClientOp(
    String userId,
    String clientOpId,
  ) async {
    final row = await _db
        .customSelect(
          r'SELECT id FROM public.beacon WHERE user_id = $1 AND client_op_id = $2',
          variables: [
            Variable.withString(userId),
            Variable.withString(clientOpId),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  /// Use the same visibility predicate as Request state. A visible row
  /// counts as success even when the caller's archive already matches.
  Future<bool> setArchived(
    String viewerId,
    String beaconId, {
    required bool archived,
  }) async {
    final row = await _db
        .customSelect(
          '''
WITH visible AS (
  SELECT b.id FROM public.beacon b
  WHERE b.id = \$2 AND ($_readableRequest OR $_ownDraft)
), added AS (
  INSERT INTO public.beacon_archived (user_id, beacon_id)
  SELECT \$1, id FROM visible WHERE \$3
  ON CONFLICT DO NOTHING
), removed AS (
  DELETE FROM public.beacon_archived
  WHERE NOT \$3 AND user_id = \$1 AND beacon_id IN (SELECT id FROM visible)
)
SELECT id FROM visible
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
            Variable.withBool(archived),
          ],
        )
        .getSingleOrNull();
    return row != null;
  }

  @override
  Future<AgentRequestState?> readRequestState({
    required String beaconId,
    required String viewerId,
  }) async {
    final row = await _db
        .customSelect(
          '''
SELECT b.id, b.status, b.created_at, b.updated_at, b.status_changed_at,
  b.start_at, b.end_at, b.deadline_date::text AS deadline_date, b.needs,
  b.primary_need_slug, b.cover_image_id::text AS cover_image_id, b.cover_source,
  c.epoch, c.closes_at, c.extensions_used,
  public.beacon_access_level(b.id, \$1) AS access_level,
  public.beacon_access_reasons(b.id, \$1) AS access_reasons,
  public.beacon_get_viewer_can_forward(
    b, json_build_object('x-hasura-user-id', \$1)
  ) AS viewer_can_forward
FROM public.beacon b
LEFT JOIN public.beacon_closure c ON c.beacon_id = b.id AND c.status = 0
  AND b.user_id = \$1 AND b.status = ${BeaconStatus.reviewOpen.smallintValue}
WHERE b.id = \$2 AND ($_readableRequest OR $_ownDraft)
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(beaconId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    // Drift cannot read<DateTime> a customSelect timestamptz.
    DateTime? instant(String column) =>
        readCustomSelectTimestamptz(row.data[column]);
    DateTime required(String column) =>
        DateTime.parse(row.read<String>(column)).toUtc();
    return (
      id: row.read<String>('id'),
      status: BeaconStatus.fromSmallint(row.read<int>('status')),
      accessLevel: BeaconAccessLevel.fromInt(
        row.readNullable<int>('access_level'),
      ),
      accessReasons: BeaconAccessReason.decode(
        row.readNullable<int>('access_reasons') ?? 0,
      ),
      viewerCanForward: row.read<bool>('viewer_can_forward'),
      coverImageId: row.readNullable<String>('cover_image_id'),
      coverSource: BeaconCoverSource.fromWireOrPhoto(
        row.read<int>('cover_source'),
      ),
      finalCheck: switch (row.readNullable<int>('epoch')) {
        null => null,
        final epoch => (
          epoch: epoch,
          closesAt: required('closes_at'),
          extensionsUsed: row.read<int>('extensions_used'),
        ),
      },
      createdAt: required('created_at'),
      updatedAt: required('updated_at'),
      statusChangedAt: instant('status_changed_at'),
      startAt: instant('start_at'),
      endAt: instant('end_at'),
      deadlineDate: row.readNullable<String>('deadline_date'),
      needs: [
        for (final slug in row.read<String>('needs').split(','))
          if (slug.isNotEmpty) slug,
      ],
      primaryNeedSlug: row.readNullable<String>('primary_need_slug'),
    );
  }

  @override
  Future<List<AgentRequestImage>> listRequestImages({
    required String beaconId,
    required String viewerId,
    required AgentRequestImageKey? after,
    required int limit,
  }) async {
    final rows = await _db
        .customSelect(
          '''
SELECT bi.position, i.id::text AS id, i.width, i.height
FROM public.beacon_image bi
JOIN public.image i ON i.id = bi.image_id
JOIN public.beacon b ON b.id = bi.beacon_id
WHERE bi.beacon_id = \$5 AND ($_readableRequest OR $_ownDraft)
'''
          r'''
  AND ($2::int IS NULL
    OR (bi.position, bi.image_id::text) > ($2::int, $3::text))
ORDER BY bi.position, bi.image_id::text
LIMIT $4
''',
          variables: [
            Variable.withString(viewerId),
            Variable<int>(after?.position),
            Variable<String>(after?.id),
            Variable.withInt(limit),
            Variable.withString(beaconId),
          ],
        )
        .get();
    return [
      for (final row in rows)
        (
          key: (
            position: row.read<int>('position'),
            id: row.read<String>('id'),
          ),
          width: row.read<int>('width'),
          height: row.read<int>('height'),
        ),
    ];
  }

  @override
  Future<String?> postOfDraftAttachment(String attachmentId) async {
    final row = await _db
        .customSelect(
          r'SELECT beacon_id FROM public.post_draft_attachment WHERE id = $1',
          variables: [Variable.withString(attachmentId)],
        )
        .getSingleOrNull();
    return row?.read<String>('beacon_id');
  }
}
