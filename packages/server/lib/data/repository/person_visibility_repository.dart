import 'dart:typed_data';

import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:injectable/injectable.dart';
import 'package:logging/logging.dart';

import 'package:tentura_server/consts/semantic_index_consts.dart';
import 'package:tentura_server/domain/port/person_visibility_repository_port.dart';
import 'package:tentura_server/domain/policy/search_rank_policy.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart';

import '../database/db_pipeline_trace.dart';
import '../database/tentura_db.dart';
import 'person_note_repository.dart';
import 'statement_revision_projection.dart';

/// Mutual IDs via symmetric `person_are_mutually_visible` (m0161 / D14);
/// co-participant bond via `person_bond*` (m0173).
@LazySingleton(as: PersonVisibilityRepositoryPort)
class PersonVisibilityRepository implements PersonVisibilityRepositoryPort {
  PersonVisibilityRepository(this._database);

  static final _log = Logger('PersonVisibilityRepository');

  final TenturaDb _database;

  Future<bool> _hasMeritRank() async {
    final row = await _database
        .customSelect(
          "SELECT to_regprocedure('public.mr_mutual_scores(text, text)') "
          'IS NOT NULL AS present',
        )
        .getSingle();
    return row.read<bool>('present');
  }

  /// Reads the columns ego, peer and context of the enclosing query. Caller
  /// values (including context) are always bound.
  static const mutualPeer = '''
ego <> peer
  AND public.person_are_mutually_visible(ego, peer, context)
  AND NOT public.block_hides(ego, peer)
''';

  @override
  Future<Set<String>> mutuallyVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  }) async {
    if (viewerId.isEmpty) {
      return {};
    }
    final candidates = peerIds
        .where((id) => id.isNotEmpty && id != viewerId)
        .toSet();
    if (candidates.isEmpty) {
      return {};
    }

    final rows = await _database
        .customSelect(
          '''
SELECT DISTINCT peer AS peer_id
FROM unnest(\$3::text[]) AS c(peer)
CROSS JOIN (SELECT \$1::text AS ego, \$2::text AS context) v
WHERE $mutualPeer
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(context),
            Variable(TypedValue(Type.textArray, candidates.toList())),
          ],
        )
        .get();

    return rows.map((row) => row.read<String>('peer_id')).toSet();
  }

  @override
  Future<List<VisibleStatementRevision>> discoverStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  }) => _readStatements(
    _StatementPolicy.discovery,
    viewerId,
    context,
    candidates,
  );

  @override
  Future<List<VisibleStatementRevision>> readProfileStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  }) =>
      _readStatements(_StatementPolicy.profile, viewerId, context, candidates);

  @override
  Future<List<StatementSearchHit>> searchStatements({
    required String viewerId,
    required String context,
    required String query,
  }) async {
    if (viewerId.isEmpty || query.trim().isEmpty) return const [];
    return _database.withJoinedTransaction(() async {
      await DbSpanDatabase.suppressPrivateTextLogging(_database);
      final rows = await DbSpanDatabase.withoutStatementLogging(
        () => _database
            .customSelect(
              '''
WITH authorized AS MATERIALIZED (
WITH visibility_context AS (SELECT \$3::text AS context), candidates AS MATERIALIZED (
$visibleStatementSelect
JOIN public.statement_lexical l ON l.statement_id = s.id AND l.revision_id = r.id
  AND l.keys && (SELECT public.field_content_keys(\$2))
$_currentStatement AND $_discoveryScope
UNION ALL
$_ownNotes
  AND public.field_content_keys(n.body) && (SELECT public.field_content_keys(\$2))
)
$_beforePairs$_discoveryPairs$_afterPairs
)
SELECT a.*, m.*, strpos(($tokenPhrase(a.body)), ($tokenPhrase(\$2))) > 0 AS exact_phrase
FROM authorized a
CROSS JOIN LATERAL public.statement_search_match(\$2, a.body) m
WHERE m.matched_terms > 0
ORDER BY a.id
''',
              variables: [
                Variable.withString(viewerId),
                Variable.withString(query),
                Variable.withString(context),
              ],
            )
            .get(),
      );
      return [
        for (final row in rows)
          (
            statement: _passageFromRow(row),
            matchedTerms: row.read<int>('matched_terms'),
            totalTerms: row.read<int>('total_terms'),
            exactPhrase: row.read<bool>('exact_phrase'),
            highlights: highlightsFromRow(row),
          ),
      ];
    });
  }

  static SearchPassage _passageFromRow(QueryRow row) =>
      row.readNullable<int>('revision_number') == null
      ? OwnNotePassage(
          statementId: row.read<String>('id'),
          revisionId: row.read<String>('revision_id'),
          authorId: row.read<String>('author_id'),
          subjectId: row.read<String>('subject_id'),
          text: row.read<String>('body'),
        )
      : visibleStatementFromRow(row);

  /// Every current passage that [viewerId] may discover. A passage has an
  /// embedding only [withEmbeddings] and once this release has indexed it.
  Future<
    List<
      ({
        SearchPassage statement,
        List<StatementEmbedding> embeddings,
      })
    >
  >
  discoverableStatements({
    required String viewerId,
    required String context,
    required bool withEmbeddings,
  }) async {
    // The set of people whom the viewer sees bounds the pairs to check; the
    // same wall as for the other reads still decides.
    final rows = await _database
        .customSelect(
          '''
WITH authorized AS MATERIALIZED (
WITH visibility_context AS (SELECT \$2::text AS context), seen AS MATERIALIZED (
  SELECT unnest(public.person_visible_peer_ids_tx(\$1, \$2)) AS id
), candidates AS MATERIALIZED (
$visibleStatementSelect
$_currentStatement AND $_discoveryScope
  AND (s.author_id = \$1 OR s.author_id IN (SELECT id FROM seen))
  AND s.subject_id IN (SELECT id FROM seen)
UNION ALL
$_ownNotes
  AND coalesce(n.subject_user_id, m.user_id) IN (SELECT id FROM seen)
)
$_beforePairs$_discoveryPairs$_afterPairs
)
SELECT a.*, v.vector, v.mean
  ${withEmbeddings ? ', v.passage_vectors, v.passage_means' : ''}
FROM authorized a
LEFT JOIN public.current_search_index_vectors() v ON \$3::boolean
  AND v.encoder_version = '$kEncoderVersion' AND v.background_version = '$kBackgroundVersion'
  AND v.source_type = 'statement' AND v.source_id IN (a.id, 'published:' || a.id)
  AND v.source_revision = a.revision_id
ORDER BY a.id
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(context),
            Variable.withBool(withEmbeddings),
          ],
        )
        .get();
    return [
      for (final row in rows)
        if (_passageFromRow(row) case final statement)
          (
            statement: statement,
            embeddings: [
              if (vectorFromRow(row) case final vector?)
                (
                  statement: statement,
                  vector: vector,
                  mean: row.read<double>('mean'),
                ),
              if (row.data['passage_vectors'] case final List<Object?> vectors)
                for (final (i, bytes) in vectors.indexed)
                  (
                    statement: statement,
                    vector: _unpack(bytes! as Uint8List),
                    mean:
                        (row.data['passage_means']! as List<Object?>)[i]!
                            as double,
                  ),
            ],
          ),
    ];
  }

  static List<double>? vectorFromRow(QueryRow row) {
    final bytes = row.readNullable<Uint8List>('vector');
    if (bytes == null) return null;
    return _unpack(bytes);
  }

  static List<double> _unpack(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    return [
      for (var i = 0; i < bytes.length; i += Float32List.bytesPerElement)
        data.getFloat32(i, Endian.little),
    ];
  }

  static List<StatementHighlight> highlightsFromRow(QueryRow row) =>
      row.read<List<Object?>>('highlights').map(_highlight).toList();

  // Tokens never include spaces. Padding both ends makes even the first and
  // last words whole-token comparisons; strpos interprets no metacharacters.
  static const tokenPhrase = '''
SELECT ' ' || string_agg(term, ' ' ORDER BY start_utf16) || ' '
 FROM public.statement_search_tokens''';

  static StatementHighlight _highlight(Object? span) => switch (span) {
    {'start': final int start, 'end': final int end, 'kind': final String kind}
        when kind == 'exact' || kind == 'inflected' =>
      (start: start, end: end, kind: kind),
    _ => throw const FormatException('Invalid statement highlight'),
  };

  @override
  Future<List<VisibleStatementRevision>> readOwnedStatements({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  }) => _readStatements(_StatementPolicy.owner, viewerId, context, candidates);

  @override
  Future<List<VisibleStatementRevision>> readSelfDescriptions({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  }) => _readStatements(_StatementPolicy.self, viewerId, context, candidates);

  @override
  Future<List<VisibleStatementRevision>> readStatementsForReview({
    required String viewerId,
    required String context,
    required List<StatementCandidate> candidates,
  }) => _readStatements(_StatementPolicy.review, viewerId, context, candidates);

  // One SELECT pins the snapshot. Bind each revision to its actual parties
  // before requesting visibility, even for IDs obtained on an earlier page.
  Future<List<VisibleStatementRevision>> _readStatements(
    _StatementPolicy policy,
    String viewerId,
    String context,
    List<StatementCandidate> candidates,
  ) async {
    if (viewerId.isEmpty || candidates.isEmpty) return const [];
    final batch = candidates.toSet();
    final pairs = policy.pairs;
    final rows = await _database
        .customSelect(
          '''
WITH ${pairs == null ? '' : r'visibility_context AS (SELECT $5::text AS context), '}candidates AS MATERIALIZED (
$visibleStatementSelect
JOIN unnest(\$2::text[], \$3::text[], \$4::text[]) AS input(revision, author, subject)
  ON (r.id, s.author_id, s.subject_id) = (input.revision, input.author, input.subject)
$_currentStatement AND ${policy.scope}
)
${pairs == null ? 'SELECT * FROM candidates' : '$_beforePairs$pairs$_afterPairs'}
ORDER BY created_at DESC, id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(
              TypedValue(Type.textArray, [for (final c in batch) c.revisionId]),
            ),
            Variable(
              TypedValue(Type.textArray, [for (final c in batch) c.authorId]),
            ),
            Variable(
              TypedValue(Type.textArray, [for (final c in batch) c.subjectId]),
            ),
            if (pairs != null) Variable.withString(context),
            if (policy == _StatementPolicy.review) pendingCutoff(),
          ],
        )
        .get();
    return rows.map(visibleStatementFromRow).toList();
  }

  // Same columns as visibleStatementSelect. A note has no revision_number,
  // review or Request. Linked notes follow only an active owner-scoped merge.
  static const _ownNotes =
      '''
SELECT n.search_id AS id, n.owner_id AS author_id, NULL AS withdrawn_at,
       n.search_id || ':' || n.revision AS revision_id,
       coalesce(n.subject_user_id, m.user_id) AS subject_id, NULL AS revision_number,
       n.body, n.updated_at AS created_at, NULL AS decision, NULL AS decided_at,
       false AS removed, NULL AS request_id, NULL AS request_title
FROM public.person_note n
LEFT JOIN public.phantom p ON p.id = n.subject_phantom_id AND p.owner_id = n.owner_id
${PersonNoteRepository.activeMergeJoin}
WHERE n.owner_id = \$1 AND n.body ~ '[^[:space:]]' AND coalesce(n.subject_user_id, m.user_id) <> \$1
''';

  // Both preselected IDs and lexical candidates pass through this same wall.
  // Constants, not functions: raw_sql_prepare_pg_test only checks SQL it can
  // read without running it.
  static const _currentStatement = r'''
JOIN public."user" author ON author.id = s.author_id
JOIN public."user" subject ON subject.id = s.subject_id
JOIN public."user" viewer ON viewer.id = $1
WHERE r.id IN (s.current_revision_id, s.published_revision_id) AND s.withdrawn_at IS NULL
 ''';

  // Share the seeker's author/subject union and check each subject under
  // their own identity. The canonical predicate memoizes scores per ego and
  // context; deduplicating pairs first also bounds explicit trust lookups.
  // The enclosing query defines candidates and visibility_context, and puts
  // the policy's (ego, peer) rows between the two halves.
  static const _beforePairs = '''
, required_pairs AS MATERIALIZED (
  SELECT s.id, p.ego, p.peer FROM candidates s
  CROSS JOIN LATERAL (VALUES ''';
  static const _afterPairs =
      '''
) p(ego, peer)
  WHERE p.ego <> p.peer
), distinct_pairs AS MATERIALIZED (
  SELECT DISTINCT ego, peer FROM required_pairs
), visible AS MATERIALIZED (
  SELECT ego, peer FROM distinct_pairs
  CROSS JOIN visibility_context
  WHERE $mutualPeer
)
SELECT * FROM candidates WHERE id NOT IN (
  SELECT id FROM required_pairs LEFT JOIN visible USING (ego, peer)
  WHERE visible.peer IS NULL
)
''';

  @override
  Future<Set<String>> bondPeerIds({required String viewerId}) async {
    if (viewerId.isEmpty) {
      return {};
    }

    final rows = await _database
        .customSelect(
          r'SELECT peer_id FROM public.person_bond_peers($1)',
          variables: [Variable.withString(viewerId)],
        )
        .get();

    return rows.map((row) => row.read<String>('peer_id')).toSet();
  }

  @override
  Future<Set<String>> personVisiblePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
    required String context,
  }) async {
    if (viewerId.isEmpty) {
      return {};
    }
    final candidates = peerIds
        .where((id) => id.isNotEmpty && id != viewerId)
        .toSet();
    if (candidates.isEmpty) {
      return {};
    }

    // Checked up front (not by catching 42883): Post checks run inside the
    // publish transaction, where a failed statement would abort it.
    final hasMeritRank = await _hasMeritRank();
    if (!hasMeritRank) {
      _log.warning(
        'mr_mutual_scores() is missing: MeritRank is unavailable, so only '
        'reciprocal explicit trust and bonds make peers visible',
      );
    }
    final reach = hasMeritRank
        ? r'public.person_are_mutually_visible($1, c.peer_id, $2)'
        : r'public.person_reciprocal_explicit_trust($1, c.peer_id)';
    final rows = await _database
        .customSelect(
          r'''
SELECT DISTINCT c.peer_id
FROM unnest($3::text[]) AS c(peer_id)
WHERE c.peer_id <> $1
  AND NOT public.block_hides($1, c.peer_id)
  AND (''' +
              reach +
              r'''
       OR public.person_bond($1, c.peer_id))
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(context),
            Variable(TypedValue(Type.textArray, candidates.toList())),
          ],
        )
        .get();

    return rows.map((row) => row.read<String>('peer_id')).toSet();
  }

  @override
  Future<List<SharedContext>> sharedContexts({
    required String viewerId,
    required String peerId,
  }) async {
    if (peerId.isEmpty) return const [];
    final shared = await sharedContextsBatch(
      viewerId: viewerId,
      peerIds: [peerId],
    );
    return shared[peerId] ?? const [];
  }

  @override
  Future<Map<String, List<SharedContext>>> sharedContextsBatch({
    required String viewerId,
    required List<String> peerIds,
  }) async {
    if (viewerId.isEmpty || peerIds.isEmpty) return const {};
    final rows = await _database
        .customSelect(
          r'''
SELECT p.peer_id, c.beacon_id, c.title
FROM unnest($2::text[]) AS p(peer_id)
CROSS JOIN LATERAL public.person_shared_contexts($1, p.peer_id) c
ORDER BY p.peer_id, c.beacon_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, peerIds)),
          ],
        )
        .get();
    final result = <String, List<SharedContext>>{};
    for (final row in rows) {
      (result[row.read<String>('peer_id')] ??= []).add((
        beaconId: row.read<String>('beacon_id'),
        title: row.read<String>('title'),
      ));
    }
    return result;
  }

  @override
  Future<bool> blockedByViewer({
    required String viewerId,
    required String peerId,
  }) async {
    final row = await _database
        .customSelect(
          r'SELECT EXISTS (SELECT 1 FROM public.user_block WHERE blocker_id = $1 AND blocked_id = $2) AS blocked',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(peerId),
          ],
        )
        .getSingle();
    return row.read<bool>('blocked');
  }

  @override
  Future<List<String>> mutualConnectionIds({
    required String viewerId,
    required String peerId,
  }) async {
    // Reciprocal explicit trust is sufficient for mutual visibility. Filter
    // both pairs before limiting, so a hidden peer cannot displace a result.
    final rows = await _database
        .customSelect(
          r'''
SELECT v.object AS id FROM public.vote_user v
WHERE v.subject = $1 AND v.amount > 0 AND v.object NOT IN ($1, $2)
  AND public.person_reciprocal_explicit_trust($1, v.object)
  AND public.person_reciprocal_explicit_trust($2, v.object)
  AND NOT public.block_hides($1, v.object)
  AND NOT public.block_hides($2, v.object)
  AND NOT public.block_hides($1, $2)
ORDER BY v.object LIMIT 20
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withString(peerId),
          ],
        )
        .get();
    return [for (final row in rows) row.read<String>('id')];
  }
}

const _latest = 'r.id = s.current_revision_id';
const _published =
    "r.id = s.published_revision_id AND d.removed_at IS NULL AND d.decision = 'approved'";
const _discoveryScope =
    's.subject_id <> \$1 AND (CASE WHEN s.author_id = \$1 THEN $_latest ELSE $_published END)';
const _discoveryPairs =
    r'($1, s.author_id), ($1, s.subject_id), (s.subject_id, s.author_id)';

/// Search excludes the viewer as subject; a profile does not. Both require visibility
/// between every distinct pair (including subject and author).
enum _StatementPolicy {
  profile(_published, pairs: _discoveryPairs),
  discovery(_discoveryScope, pairs: _discoveryPairs),
  owner('$_latest AND s.author_id = \$1 AND s.subject_id <> \$1'),
  self('$_latest AND s.author_id = \$1 AND s.subject_id = \$1'),
  review(
    's.subject_id = \$1 AND s.author_id <> \$1 AND (($_published) OR '
    '($_latest AND d.decision IS NULL AND r.created_at > \$6::timestamptz))',
    pairs: '(s.subject_id, s.author_id)',
  );

  const _StatementPolicy(this.scope, {this.pairs});
  final String scope;
  final String? pairs;
}
