import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/field_search_result.dart';
import 'package:tentura_server/domain/entity/field_hidden_item.dart';
import 'package:tentura_server/domain/entity/person_field_items_page.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/field_search_repository_port.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';

import '../database/db_pipeline_trace.dart';
import '../database/tentura_db.dart';
import 'constellation_field_repository.dart';
import 'field_population_sql.dart';
import 'person_visibility_repository.dart';

/// Closed Requests are those the Field lists only when closed ones are on.
final _closedRequestStatuses = kConstellationShowClosedFieldBeaconStatuses
    .difference(kConstellationDefaultFieldBeaconStatuses)
    .join(', ');

/// Uses the Field's existing population and read policies, without its display
/// caps, hide exclusion or active-only filters. Readability is one set operation
/// before ranking, never one database round trip per candidate or result.
@LazySingleton(as: FieldSearchRepositoryPort)
final class FieldSearchReader implements FieldSearchRepositoryPort {
  const FieldSearchReader(this._database);

  final TenturaDb _database;

  Future<PersonFieldItemsPage> readPersonItems({
    required String viewerId,
    required String personId,
    required PersonFieldBucket bucket,
    required List<String> words,
    PersonFieldCursor? cursor,
  }) => _withFrozenVisibility(viewerId, '', () async {
    final rows = await _database
        .customSelect(
          '''
WITH candidates AS MATERIALIZED (
  SELECT b.id, b.user_id AS author_id, b.kind::int, b.title, b.status::int,
    $constellationLastActivitySql AS activity_at, b.expires_at,
    left(COALESCE(root.body, ''), $kConstellationPostExcerptLength) AS root_excerpt
  FROM public.beacon b
  LEFT JOIN public.beacon_room_message root
    ON root.id = b.post_root_message_id AND root.beacon_id = b.id
  WHERE b.user_id = \$2 AND b.published_at IS NOT NULL
    AND NOT public.block_hides(\$1, b.user_id)
    AND ((b.kind = 0 AND b.status IN (${kConstellationShowClosedFieldBeaconStatuses.join(', ')}))
      OR (b.kind = 1 AND b.status IN (0, 6)))
    AND ${_matches("CASE WHEN b.kind = 0 THEN b.title ELSE left(COALESCE(root.body, ''), $kConstellationPostExcerptLength) END")}
), readable AS MATERIALIZED (
  SELECT public.beacon_readable_ids(\$1, ARRAY(SELECT id FROM candidates)) AS id
), bucketed AS MATERIALIZED (
  SELECT c.*, public.field_item_hidden(\$1, c.kind, c.id) AS hidden,
    CASE WHEN public.field_item_hidden(\$1, c.kind, c.id) THEN 'hidden'
      WHEN (c.kind = 0 AND c.status IN ($_closedRequestStatuses))
        OR (c.kind = 1 AND (c.status = 6 OR c.expires_at <= now())) THEN 'closed'
      ELSE 'active' END AS bucket
  FROM candidates c WHERE c.id IN (SELECT id FROM readable)
), totals AS (
  SELECT count(*) FILTER (WHERE bucket = 'active')::int AS active_count,
    count(*) FILTER (WHERE bucket = 'closed')::int AS closed_count,
    count(*) FILTER (WHERE bucket = 'hidden')::int AS hidden_count
  FROM bucketed
), page AS (
  SELECT * FROM bucketed
  WHERE bucket = \$4 AND (\$5::timestamptz IS NULL
    OR (activity_at, id) < (\$5::timestamptz, \$6::text))
  ORDER BY activity_at DESC, id DESC LIMIT 21
)
SELECT totals.*, page.id, page.author_id, page.kind, page.title, page.status,
  page.root_excerpt, page.hidden, page.activity_at::text AS activity_at,
  public.field_can_hide(\$1, page.kind, page.id, page.author_id) AS can_hide,
  page.expires_at::text AS expires_at
FROM totals LEFT JOIN page ON true
ORDER BY page.activity_at DESC, page.id DESC
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(personId),
            Variable(TypedValue(Type.textArray, words)),
            Variable.withString(bucket.name),
            Variable<String>(cursor?.activityAt.toUtc().toIso8601String()),
            Variable<String>(cursor?.id),
          ],
        )
        .get();
    final items = <PersonFieldItem>[
      for (final row in rows)
        if (row.readNullable<String>('id') case final String id)
          (
            id: id,
            kind: FieldTargetKind.parse(row.read<int>('kind')),
            authorId: row.read<String>('author_id'),
            title: row.read<String>('title'),
            rootExcerpt: row.read<String>('root_excerpt'),
            status: row.read<int>('status'),
            hidden: row.read<bool>('hidden'),
            canHide: row.read<bool>('can_hide'),
            lastActivityAt: DateTime.parse(
              row.read<String>('activity_at'),
            ).toUtc(),
            expiresAt: switch (row.readNullable<String>('expires_at')) {
              final String at => DateTime.parse(at).toUtc(),
              null => null,
            },
          ),
    ];
    final page = items.take(20).toList();
    return (
      items: page,
      nextCursor: items.length > page.length
          ? (activityAt: page.last.lastActivityAt, id: page.last.id)
          : null,
      counts: (
        active: rows.first.read<int>('active_count'),
        closed: rows.first.read<int>('closed_count'),
        hidden: rows.first.read<int>('hidden_count'),
      ),
    );
  });

  /// One page by wording alone. A person found by a statement would need its
  /// quote, which this result cannot carry, so people match by name only.
  Future<FieldSearchResult> read({
    required String viewerId,
    required String context,
    required List<String> words,
    int offset = 0,
    int limit = 20,
  }) async {
    final found = await _match(
      viewerId: viewerId,
      context: context,
      query: words.join(' '),
      words: words,
      offset: offset,
      limit: limit,
      searchStatements: false,
    );
    return (
      people: [for (final hit in found.people) hit.item],
      requests: [for (final hit in found.requests) hit.item],
      posts: [for (final hit in found.posts) hit.item],
    );
  }

  @override
  Future<FieldSearchMatches> search({
    required String viewerId,
    required String context,
    required String query,
    required List<String> words,
    required int offset,
    required int limit,
    List<double>? queryVector,
  }) => _match(
    viewerId: viewerId,
    context: context,
    query: query,
    words: words,
    offset: offset,
    limit: limit,
    searchStatements: true,
    queryVector: queryVector,
  );

  @override
  Future<List<FieldSearchPersonMatch>> recipients({
    required String viewerId,
    required String beaconId,
    required String context,
    required String query,
    required List<String> words,
    required int limit,
    List<double>? queryVector,
  }) async => (await _match(
    viewerId: viewerId,
    context: context,
    query: query,
    words: words,
    offset: 0,
    limit: limit,
    searchStatements: true,
    queryVector: queryVector,
    recipientsOf: beaconId,
  )).people;

  @override
  Future<FieldSearchEmptyReason> emptyReason({
    required String viewerId,
    required String context,
  }) => _withFrozenVisibility(viewerId, context, () async {
    final people = await _database
        .customSelect(
          '''
WITH $fieldPopulationCtesSql
SELECT EXISTS (
  SELECT 1 FROM population p JOIN public."user" u ON u.id = p.id
  WHERE p.id <> \$1 AND NOT public.block_hides(\$1, p.id)
) AS present
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(context),
          ],
        )
        .getSingle();
    if (!people.read<bool>('present')) {
      return FieldSearchEmptyReason.noVisiblePeople;
    }
    final statements = await PersonVisibilityRepository(_database)
        .discoverableStatements(
          viewerId: viewerId,
          context: context,
          withEmbeddings: false,
        );
    return statements.isEmpty
        ? FieldSearchEmptyReason.noVisibleStatements
        : FieldSearchEmptyReason.noMatches;
  });

  /// As in the Field snapshot reader, fills visibility before READ ONLY, then
  /// keeps people, items and their readability decisions in one MVCC snapshot.
  Future<T> _withFrozenVisibility<T>(
    String viewerId,
    String context,
    Future<T> Function() action,
  ) => _database.withConnectionScope(
    () async {
      await _database
          .customSelect(
            r'SELECT public.person_visible_peer_ids_tx($1, $2)',
            variables: [
              Variable.withString(viewerId),
              Variable.withString(context),
            ],
          )
          .get();
      return _database.withReadSnapshot(() async {
        await _database.freezeVisibilityMemo();
        return action();
      });
    },
    actorUserId: viewerId,
  );

  /// With [recipientsOf], only people to whom that Request can be forwarded.
  Future<FieldSearchMatches> _match({
    required String viewerId,
    required String context,
    required String query,
    required List<String> words,
    required int offset,
    required int limit,
    required bool searchStatements,
    List<double>? queryVector,
    String? recipientsOf,
  }) => _withFrozenVisibility(viewerId, context, () async {
    await DbSpanDatabase.suppressPrivateTextLogging(_database);
    return DbSpanDatabase.withoutStatementLogging(() async {
      final visibility = PersonVisibilityRepository(_database);
      final keyword = searchStatements
          ? await visibility.searchStatements(
              viewerId: viewerId,
              context: context,
              query: query,
            )
          : const <StatementSearchHit>[];
      final semantic = [
        if (searchStatements && queryVector != null)
          for (final row in await visibility.discoverableStatements(
            viewerId: viewerId,
            context: context,
            withEmbeddings: true,
          ))
            ...row.embeddings,
      ];
      final variables = [
        Variable.withString(viewerId),
        Variable.withString(context),
        Variable(TypedValue(Type.textArray, words)),
      ];
      final people = await _database
          .customSelect(
            '''
WITH $fieldPopulationCtesSql, profiles AS (
  SELECT u.id, u.display_name, contact.contact_name,
    CASE WHEN u.id = \$1 OR u.id IN (SELECT id FROM visible UNION SELECT id FROM bond UNION SELECT id FROM temporary)
      THEN u.handle END AS handle
  FROM public."user" u
  LEFT JOIN public.user_contact contact ON contact.viewer_id = \$1 AND contact.subject_id = u.id
  WHERE u.id IN (SELECT id FROM population)
    AND NOT public.block_hides(\$1, u.id)
    ${recipientsOf == null ? '' : _canReceiveSql}
), matches AS (
  SELECT p.*, ${_matches("concat_ws(' ', display_name, handle, contact_name)")} AS literal_hit
  FROM profiles p
)
SELECT id, display_name, handle, literal_hit FROM matches
WHERE literal_hit OR id = ANY(\$4::text[])
ORDER BY lower(display_name), id
''',
            variables: [
              ...variables,
              Variable(
                TypedValue(
                  Type.textArray,
                  {
                    for (final hit in keyword) hit.statement.subjectId,
                    for (final hit in semantic) hit.statement.subjectId,
                  }.toList(),
                ),
              ),
              if (recipientsOf != null) Variable.withString(recipientsOf),
            ],
          )
          .get();
      final statuses = constellationFieldBeaconStatuses(
        showClosed: true,
      ).toList()..sort();
      final items = recipientsOf != null
          ? const <QueryRow>[]
          : await _database
                .customSelect(
                  '''
WITH visible AS MATERIALIZED (
  SELECT unnest(public.person_visible_peer_ids_tx(\$1, \$2)) AS id
), eligible AS (
  SELECT b.id, b.kind::int, b.title, $constellationLastActivitySql AS activity_at,
    b.field_content_revision,
    CASE WHEN b.kind = 0 THEN b.description ELSE root.body END AS body,
    left(COALESCE(root.body, ''), $kConstellationPostExcerptLength) AS root_excerpt
  FROM public.beacon b
  LEFT JOIN public.beacon_room_message root
    ON root.id = b.post_root_message_id AND root.beacon_id = b.id
  WHERE b.published_at IS NOT NULL AND NOT public.block_hides(\$1, b.user_id)
    AND (
      (b.kind = 0 AND b.status = ANY(\$4::int[]) AND (
        b.user_id = \$1
        OR (b.is_discoverable AND b.user_id IN (SELECT id FROM visible))
        OR EXISTS (SELECT 1 FROM public.beacon_forward_edge f
                   WHERE f.beacon_id = b.id AND f.recipient_id = \$1 AND f.cancelled_at IS NULL)
        OR EXISTS (SELECT 1 FROM public.constellation_anchor a
                   WHERE a.viewer_id = \$1 AND a.beacon_id = b.id AND a.tombstone_at IS NULL)
      ))
      OR (b.kind = 1 AND b.status IN (0, 6) AND (
        b.user_id = \$1
        OR EXISTS (SELECT 1 FROM public.beacon_participant p
                   WHERE p.beacon_id = b.id AND p.user_id = \$1 AND p.role = 6 AND p.room_access = 3)
      ))
    )
), matches AS (
  SELECT e.*, ${_matches('CASE WHEN e.kind = 0 THEN e.title ELSE e.root_excerpt END')} AS literal_hit
  FROM eligible e
), candidates AS MATERIALIZED (
  -- A literal hit keeps its place whatever else it matches, so only a page
  -- that shows it needs to look closer.
  SELECT m.*, CASE WHEN NOT m.literal_hit AND l.beacon_id IS NOT NULL
      THEN concat_ws(' ', m.title, m.body) END AS text,
    CASE WHEN NOT m.literal_hit THEN v.vector END AS vector
  FROM matches m
  LEFT JOIN ($fieldContentMatchesSql) l
    ON l.beacon_id = m.id AND l.source_revision = m.field_content_revision
  LEFT JOIN public.current_search_index_vectors() v ON \$6::boolean
    AND v.encoder_version = '$kEncoderVersion' AND v.background_version = '$kBackgroundVersion'
    AND v.source_type = public.search_index_content_type(m.kind::smallint)
    AND v.source_id = m.id AND v.source_revision = m.field_content_revision::text
  WHERE m.literal_hit OR l.beacon_id IS NOT NULL OR v.vector IS NOT NULL
), readable AS MATERIALIZED (
  SELECT public.beacon_readable_ids(\$1, ARRAY(SELECT id FROM candidates)) AS id
)
SELECT c.id, c.kind, c.literal_hit, c.text, c.vector, k.*
FROM candidates c CROSS JOIN (SELECT \$5::text AS query) q
LEFT JOIN LATERAL ($_wordingSql) k ON c.text IS NOT NULL
WHERE c.id IN (SELECT id FROM readable)
ORDER BY c.kind, c.literal_hit DESC, c.activity_at DESC, c.id
''',
                  variables: [
                    ...variables,
                    Variable(TypedValue(Type.integerArray, statuses)),
                    Variable.withString(query),
                    Variable.withBool(queryVector != null),
                  ],
                )
                .get();
      // Whoever may not be listed takes no place in the ranking either.
      final profiles = {
        for (final row in people) row.read<String>('id'): row,
      };
      final direct = [
        for (final row in people)
          if (row.read<bool>('literal_hit')) row.read<String>('id'),
      ];
      List<String> literal(int kind) => [
        for (final row in items)
          if (row.read<int>('kind') == kind && row.read<bool>('literal_hit'))
            row.read<String>('id'),
      ];
      final others = [
        for (final row in items)
          if (!row.read<bool>('literal_hit')) row,
      ];
      final requests = _contentEvidence(others, kind: 0);
      final posts = _contentEvidence(others, kind: 1);
      final ranked = rankSearchResults(
        query: query,
        people: (
          direct: direct,
          keyword: [
            for (final hit in keyword)
              if (profiles.containsKey(hit.statement.subjectId)) hit,
          ],
          semantic: [
            for (final hit in semantic)
              if (profiles.containsKey(hit.statement.subjectId)) hit,
          ],
        ),
        requests: requests,
        posts: posts,
        queryVector: queryVector,
        matchesByForm: await _matchesByForm(query, [
          for (final hit in keyword)
            (text: hit.statement.text, highlights: hit.highlights),
          for (final hit in [...requests.keyword, ...posts.keyword])
            (text: hit.text, highlights: hit.highlights),
        ]),
        limit: people.length + items.length,
      );
      // The policy orders direct hits by their other evidence. Here names keep
      // the order that name search always had, as titles do below.
      final rest = {for (final hit in ranked.people) hit.id: hit};
      final allPeople = [
        for (final id in direct) ?rest.remove(id),
        ...rest.values,
      ];
      final reasons = {
        for (final hit in [...ranked.requests, ...ranked.posts])
          hit.id: hit.reason,
      };
      final allRequests = [
        ...literal(0),
        for (final hit in ranked.requests) hit.id,
      ];
      final allPosts = [...literal(1), for (final hit in ranked.posts) hit.id];
      Iterable<T> page<T>(List<T> group) => group.skip(offset).take(limit);
      final content = await _contentPage(viewerId, query, [
        ...page(allRequests),
        ...page(allPosts),
      ], reasons);
      return (
        people: [
          for (final hit in page(allPeople))
            (
              item: (
                id: hit.id,
                displayName: profiles[hit.id]!.readNullable<String>(
                  'display_name',
                ),
                handle: profiles[hit.id]!.readNullable<String>('handle'),
              ),
              reason: hit.reason,
              quote: hit.quote,
            ),
        ],
        requests: [
          for (final id in page(allRequests))
            if (content[id] case (:final row, :final reason))
              (item: _request(row), reason: reason),
        ],
        posts: [
          for (final id in page(allPosts))
            if (content[id] case (:final row, :final reason))
              (item: _post(row), reason: reason),
        ],
        order: [
          for (final hit in allPeople)
            'person ${hit.id} ${hit.quote?.statement.revisionId}',
          for (final id in allRequests) 'request $id',
          for (final id in allPosts) 'post $id',
        ],
        hasMore: [
          allPeople,
          allRequests,
          allPosts,
        ].any((group) => group.length > offset + limit),
      );
    });
  });

  /// The rows of [ids], already found readable in this snapshot. A hit without
  /// one of the [reasons] is literal: the policy says whether its whole text
  /// explains it better.
  Future<Map<String, ({QueryRow row, SearchMatchReason reason})>> _contentPage(
    String viewerId,
    String query,
    List<String> ids,
    Map<String, SearchMatchReason> reasons,
  ) async {
    if (ids.isEmpty) return const {};
    final rows = await _database
        .customSelect(
          '''
WITH page AS MATERIALIZED (
  SELECT b.id, b.user_id AS author_id, b.kind::int, b.title, b.status::int, b.expires_at,
    $constellationLastActivitySql AS activity_at,
    CASE WHEN b.kind = 0 THEN b.description ELSE root.body END AS body,
    left(COALESCE(root.body, ''), $kConstellationPostExcerptLength) AS root_excerpt
  FROM public.beacon b
  LEFT JOIN public.beacon_room_message root
    ON root.id = b.post_root_message_id AND root.beacon_id = b.id
  WHERE b.id = ANY(\$2::text[])
), candidates AS (
  SELECT p.*, CASE WHEN p.id = ANY(\$3::text[]) THEN concat_ws(' ', p.title, p.body) END AS text
  FROM page p
)
SELECT c.id, c.author_id, c.kind, c.title, c.status, c.root_excerpt,
       c.activity_at::text AS activity_at, c.expires_at::text AS expires_at,
       public.field_item_hidden(\$1, c.kind, c.id) AS hidden,
       c.text, NULL::bytea AS vector, k.*
FROM candidates c CROSS JOIN (SELECT \$4::text AS query) q
LEFT JOIN LATERAL ($_wordingSql) k ON c.text IS NOT NULL
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, ids)),
            Variable(
              TypedValue(Type.textArray, [
                for (final id in ids)
                  if (!reasons.containsKey(id)) id,
              ]),
            ),
            Variable.withString(query),
          ],
        )
        .get();
    final evidence = _contentEvidence(rows);
    final literal = rankSearchResults(
      query: query,
      people: const (direct: [], keyword: [], semantic: []),
      requests: evidence,
      posts: const (direct: [], keyword: [], semantic: []),
      matchesByForm: await _matchesByForm(query, [
        for (final hit in evidence.keyword)
          (text: hit.text, highlights: hit.highlights),
      ]),
      limit: rows.length,
    ).requests;
    final all = {
      ...reasons,
      for (final hit in literal) hit.id: hit.reason,
    };
    return {
      for (final row in rows)
        row.read<String>('id'): (
          row: row,
          reason: all[row.read<String>('id')] ?? SearchMatchReason.direct,
        ),
    };
  }

  static ContentSearchInput _contentEvidence(
    List<QueryRow> rows, {
    int? kind,
  }) {
    final own = [
      for (final row in rows)
        if (kind == null || row.read<int>('kind') == kind) row,
    ];
    return (
      direct: const [],
      keyword: [
        for (final row in own)
          if ((row.readNullable<int>('matched_terms') ?? 0) > 0)
            (
              id: row.read<String>('id'),
              text: row.read<String>('text'),
              matchedTerms: row.read<int>('matched_terms'),
              totalTerms: row.read<int>('total_terms'),
              exactPhrase: row.read<bool>('exact_phrase'),
              highlights: PersonVisibilityRepository.highlightsFromRow(row),
            ),
      ],
      semantic: [
        for (final row in own)
          if (PersonVisibilityRepository.vectorFromRow(row) case final vector?)
            (id: row.read<String>('id'), vector: vector),
      ],
    );
  }

  /// The query terms behind each highlighted spelling, for the ranking policy.
  Future<Map<String, Set<QueryTermMatch>>> _matchesByForm(
    String query,
    List<({String text, List<StatementHighlight> highlights})> passages,
  ) async {
    final forms = {
      for (final (:text, :highlights) in passages)
        for (final span in highlights) text.substring(span.start, span.end),
    };
    if (forms.isEmpty) return const {};
    final rows = await _database
        .customSelect(
          r'''
SELECT f.form, q.term, q.term = d.term AS exact
FROM unnest($2::text[]) AS f(form)
CROSS JOIN LATERAL public.statement_search_tokens(f.form) d
JOIN (SELECT DISTINCT term, dutch, english, russian
      FROM public.statement_search_tokens($1)) q
  ON q.term = d.term OR q.dutch = d.dutch OR q.english = d.english OR q.russian = d.russian
''',
          variables: [
            Variable.withString(query),
            Variable(TypedValue(Type.textArray, forms.toList())),
          ],
        )
        .get();
    final matches = <String, Set<QueryTermMatch>>{};
    for (final row in rows) {
      (matches[row.read<String>('form').toLowerCase()] ??= {}).add((
        term: row.read<String>('term'),
        exact: row.read<bool>('exact'),
      ));
    }
    return matches;
  }

  static FieldSearchRequestHit _request(QueryRow row) => (
    id: row.read<String>('id'),
    authorId: row.read<String>('author_id'),
    title: row.read<String>('title'),
    status: row.read<int>('status'),
    hidden: row.read<bool>('hidden'),
    lastActivityAt: DateTime.parse(row.read<String>('activity_at')).toUtc(),
  );

  static FieldSearchPostHit _post(QueryRow row) => (
    id: row.read<String>('id'),
    authorId: row.read<String>('author_id'),
    rootExcerpt: row.read<String>('root_excerpt'),
    status: row.read<int>('status'),
    hidden: row.read<bool>('hidden'),
    lastActivityAt: DateTime.parse(row.read<String>('activity_at')).toUtc(),
    expiresAt: switch (row.readNullable<String>('expires_at')) {
      final String at => DateTime.parse(at).toUtc(),
      null => null,
    },
  );
}

/// Whether the viewer (`$1`) can offer the Request (`$5`) to the user `u`: the
/// people whom `beaconForward` accepts, without those already involved.
const _canReceiveSql = r'''
AND u.id <> $1
    AND u.id IN (SELECT id FROM visible UNION SELECT id FROM bond)
    AND NOT EXISTS (SELECT 1 FROM public.beacon b
                    WHERE b.id = $5 AND b.user_id = u.id)
    AND NOT EXISTS (SELECT 1 FROM public.beacon_forward_edge f
                    WHERE f.beacon_id = $5 AND f.sender_id = $1
                      AND f.recipient_id = u.id AND f.cancelled_at IS NULL)
    AND NOT EXISTS (SELECT 1 FROM public.beacon_help_offer o
                    WHERE o.beacon_id = $5 AND o.user_id = u.id
                      AND o.status IN (0, 1))
    AND NOT EXISTS (SELECT 1 FROM public.inbox_item i
                    WHERE i.beacon_id = $5 AND i.user_id = u.id AND i.status = 2)''';

/// How the query of `q` matches the text of a candidate `c`. The words of a
/// title and of its description form no phrase together.
const _wordingSql =
    '''
SELECT m.matched_terms, m.total_terms, m.highlights,
  m.matched_terms = m.total_terms AND EXISTS (
    SELECT 1 FROM unnest(ARRAY[c.title, c.body]) AS part
    WHERE strpos((${PersonVisibilityRepository.tokenPhrase}(part)),
                 (${PersonVisibilityRepository.tokenPhrase}(q.query))) > 0
  ) AS exact_phrase
FROM public.statement_search_match(q.query, c.text) m''';

/// strpos treats percent/underscore as literal text, unlike LIKE. The same
/// fold is used for every group and every word must match, as on the client.
String _matches(String text) =>
    '''
NOT EXISTS (
  SELECT 1 FROM unnest(\$3::text[]) word
  WHERE strpos(replace(replace(lower(COALESCE($text, '')), 'ё', 'е'), '@', ''), word) = 0
)''';
