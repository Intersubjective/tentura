import 'dart:convert';
import 'dart:math' show max;

import 'package:postgres/postgres.dart' show Type, TypedValue;
import 'package:tentura_root/domain/constellation/constellation_anchor.dart'
    show ConstellationAnchorPhantomTarget;
import 'package:tentura_root/domain/entity/beacon_hierarchy_owner_summary.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/consts/constellation_consts.dart';
import 'package:tentura_server/domain/constellation/constellation_field_selection.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/port/constellation_field_repository_port.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';

import '../database/tentura_db.dart' hide ConstellationAnchor;
import 'constellation_anchor_projection_reader.dart';
import 'constellation_field_repository.dart';
import 'field_activity_eligibility_sql.dart';
import 'phantom_tie_repository.dart';
import 'room_unread_sql.dart';
import 'shared_phantom_sql.dart';

/// Builds [ConstellationFieldSnapshot] inside an existing read snapshot transaction.
final class ConstellationFieldSnapshotReader {
  ConstellationFieldSnapshotReader(
    this._database,
    this._profiles, {
    this._snapshotOpenProbe,
  });

  final TenturaDb _database;
  final UserProfileBatchLookup _profiles;
  final Future<void> Function(TenturaDb db)? _snapshotOpenProbe;

  late final _anchors = ConstellationAnchorProjectionReader(
    _database,
    _profiles,
  );

  Future<ConstellationFieldSnapshot> read({
    required String viewerId,
    required String context,
    required ConstellationFieldReadParams params,
  }) async {
    final loadedAt = DateTime.now().toUtc();
    await _snapshotOpenProbe?.call(_database);
    if (viewerId.trim().isEmpty) {
      return ConstellationFieldSnapshot(
        loadedAt: loadedAt,
        context: context,
        peers: const [],
        edges: const [],
        requests: const [],
        peersCapped: false,
        requestsCapped: false,
      );
    }

    // The viewer's mutually visible, unblocked peers, in id order. Computed
    // once per snapshot; every query below takes it as an array instead of
    // re-deriving it (each derivation is a MeritRank round-trip).
    final visiblePeerIds = await _anchors.visiblePeers(
      viewerId: viewerId,
      context: context,
    );
    final anchorProjection = await _anchors.readForVisiblePeers(
      viewerId: viewerId,
      context: context,
      filters: params.filters,
      visiblePeerIds: visiblePeerIds,
      trustEdges: () => _trustEdges(
        viewerId: viewerId,
        context: context,
        visiblePeerIds: visiblePeerIds,
      ),
      peerProfiles: _peerProfiles,
    );

    if (params.projection == ConstellationProjection.anchors) {
      return ConstellationFieldSnapshot(
        loadedAt: loadedAt,
        context: context,
        peers: const [],
        edges: const [],
        requests: const [],
        peersCapped: false,
        requestsCapped: false,
        anchorProjection: anchorProjection,
      );
    }

    final reservedPeerIds = <String>{
      for (final peer in anchorProjection.pinnedPeers) peer.id,
      for (final peer in anchorProjection.supportPeers) peer.id,
      for (final request in anchorProjection.pinnedRequests)
        if (!request.isPlaceholder) request.authorId,
    };

    // Everyone the viewer trusts directly is on the field (#246) and outside
    // the peer cap (Q6): a visible one as an ordinary peer, any other as a
    // contact node without content (Q5).
    final (:directContactIds, :phantoms, :foreignPhantoms, :ties) =
        await _readFieldGraph(viewerId, anchorProjection, visiblePeerIds);
    final visibleSet = visiblePeerIds.toSet();
    final directVisibleIds = <String>{
      for (final id in directContactIds)
        if (visibleSet.contains(id)) id,
    };

    // Bond (B) and temporary (T) peers outside the visible set are on the
    // field with full content; visible > bond > temporary > contactOnly.
    final bondContexts = await _bondContexts(viewerId, visibleSet);
    final temporaryBeacons = await _temporaryBeacons(
      viewerId,
      excluding: {...visibleSet, ...bondContexts.keys},
    );
    final contactOnlyIds = <String>{
      for (final id in directContactIds)
        if (!visibleSet.contains(id) &&
            !bondContexts.containsKey(id) &&
            !temporaryBeacons.containsKey(id))
          id,
    };
    final population = {
      ...visibleSet,
      ...directContactIds,
      ...bondContexts.keys,
      ...temporaryBeacons.keys,
    };

    final kept = await _cappedPeerIds(
      viewerId: viewerId,
      context: context,
      peerBudget: max(0, kConstellationPeerCap - phantoms.length),
      visiblePeerIds: visiblePeerIds,
      reservedPeerIds: reservedPeerIds,
      directContactIds: directContactIds.toSet(),
      bondPeerIds: bondContexts.keys.toSet(),
      temporaryPeerIds: temporaryBeacons.keys.toSet(),
    );
    bondContexts.removeWhere((id, _) => !kept.ids.contains(id));
    temporaryBeacons.removeWhere((id, _) => !kept.ids.contains(id));
    final graphPeerIds = {
      ...directVisibleIds.where(reservedPeerIds.contains),
      ...kept.ids.where(visibleSet.contains),
    };

    final ownRequests = await _ownRequests(
      viewerId: viewerId,
      showClosed: params.filters.showClosed,
      participatedOnly: params.filters.participatedOnly,
    );

    final postFeed = await _postsAndMemberWebs(
      viewerId: viewerId,
      visiblePeerIds: visiblePeerIds,
    );

    final reservedBeaconIds = {
      for (final request in anchorProjection.pinnedRequests) request.id,
    };

    final peerRequestsRaw = await _discoverableRequests(
      viewerId: viewerId,
      visiblePeerIds: visiblePeerIds,
      cap: kConstellationRequestCap,
      excludeBeaconIds: reservedBeaconIds,
      showClosed: params.filters.showClosed,
      participatedOnly: params.filters.participatedOnly,
    );
    final requestsCapped = peerRequestsRaw.length > kConstellationRequestCap;
    final peerRequests = requestsCapped
        ? peerRequestsRaw.sublist(0, kConstellationRequestCap)
        : peerRequestsRaw;

    final knownRequestIds = {
      for (final r in [...ownRequests, ...peerRequests]) r.id,
      ...reservedBeaconIds,
    };
    final temporaryRequests = await _temporaryRequests(
      viewerId: viewerId,
      beaconIds: {
        for (final id in temporaryBeacons.values)
          if (!knownRequestIds.contains(id)) id,
      },
      showClosed: params.filters.showClosed,
    );

    final requests = [...ownRequests, ...peerRequests, ...temporaryRequests];

    // The graph only draws edges among its capped peers and the viewer. Reuse
    // the full set when the anchor projection already loaded it; otherwise
    // ask for these nodes only, which returns the same rows (an edge's tier
    // depends on its own endpoints only).
    final edgeNodeIds = {...graphPeerIds, viewerId};
    final allTrustEdges = _allTrustEdges;
    final visibleEdges = allTrustEdges == null
        ? await _repo.trustEdges(
            viewerId: viewerId,
            context: context,
            nodeIds: edgeNodeIds,
          )
        : [
            for (final edge in await allTrustEdges)
              if (edgeNodeIds.contains(edge.src) &&
                  edgeNodeIds.contains(edge.dst))
                edge,
          ];
    // A contact node carries the viewer's own trust edge and nothing else:
    // trust edges only ever join visible nodes, so it has none of its own.
    final edges = contactOnlyIds.isEmpty
        ? visibleEdges
        : ([
            ...visibleEdges,
            for (final id in contactOnlyIds)
              ConstellationEdgeRecord(src: viewerId, dst: id, tier: 1),
          ]..sort(_compareEdges));

    final profileIds = {
      ...graphPeerIds,
      ...reservedPeerIds,
      ...contactOnlyIds,
      ...bondContexts.keys,
      ...temporaryBeacons.keys,
    };
    for (final request in requests) {
      profileIds.add(request.authorId);
    }
    for (final post in postFeed.posts) {
      profileIds.add(post.authorId);
    }
    for (final web in postFeed.memberWebs) {
      profileIds.add(web.personId);
    }

    final peers = [
      for (final peer in await _peerProfiles(profileIds))
        if (visibleSet.contains(peer.id))
          peer
        else if (bondContexts.containsKey(peer.id))
          peer.withPresence(
            ConstellationPeerPresence.bond,
            bondContexts: bondContexts[peer.id]!,
          )
        else if (temporaryBeacons.containsKey(peer.id))
          peer.withPresence(
            ConstellationPeerPresence.temporary,
            temporaryBeaconId: temporaryBeacons[peer.id],
          )
        else if (contactOnlyIds.contains(peer.id))
          peer.asContactOnly()
        else if (reservedPeerIds.contains(peer.id) && peer.id != viewerId)
          peer.withPresence(ConstellationPeerPresence.pinnedOnly)
        else
          peer,
    ];
    final peerIds = {for (final peer in peers) peer.id};
    final tieNodeIds = {
      viewerId,
      ...peerIds,
      for (final phantom in phantoms) phantom.id,
      for (final phantom in foreignPhantoms) phantom.id,
    };
    final shownPeerIds = peerIds.difference({viewerId}).toList();
    population
      ..addAll(shownPeerIds)
      ..remove(viewerId);
    final (
      seen,
      linkHints,
    ) = params.projection == ConstellationProjection.people
        ? (const <String, DateTime?>{}, const <ConstellationLinkHint>[])
        : await _readFirstSeenAndLinkHints(
            viewerId,
            shownPeerIds,
            population,
            loadedAt,
          );
    final fieldPeers = await _withFieldDetails(
      viewerId,
      peers,
      shownPeerIds,
      seen,
      loadedAt,
    );

    return ConstellationFieldSnapshot(
      loadedAt: loadedAt,
      context: context,
      peers: fieldPeers,
      edges: edges,
      requests: requests,
      admittedHelpers: await _admittedHelpers(viewerId, requests),
      peersCapped: kept.capped,
      peerPopulation: population.length,
      requestsCapped: requestsCapped,
      posts: postFeed.posts,
      memberWebs: postFeed.memberWebs,
      linkHints: linkHints,
      phantoms: phantoms,
      foreignPhantoms: foreignPhantoms,
      ownTieIds: {
        for (final entry in ties)
          if (entry.isOwn) entry.tie.id,
      },
      ties: [
        for (final (:isOwn, :tie) in ties)
          if (isOwn ||
              (tieNodeIds.contains(tie.fromId) &&
                  tieNodeIds.contains(tie.toId)))
            tie,
      ],
      directContactIds: [
        for (final id in directContactIds)
          if (peerIds.contains(id)) id,
      ],
      anchorProjection: contactOnlyIds.isEmpty
          ? anchorProjection
          : _withPinnedContactNodes(anchorProjection, contactOnlyIds),
    );
  }

  /// Mirror the preview's Hasura permissions on the final, capped rows.
  /// Filter before both windows so even the total cannot reveal hidden people.
  Future<Map<String, ConstellationAdmittedHelpers>> _admittedHelpers(
    String viewerId,
    List<ConstellationRequestRecord> requests,
  ) async {
    // beacon_can_read_admitted_helpers delegates to beacon_can_read_content.
    // Reuse that exact decision for pins in this snapshot, including denials.
    final known = _anchors.pinnedBeaconReadability;
    final ids = [
      for (final r in requests)
        if (!r.isPlaceholder && known[r.id] != false) r.id,
    ];
    final checked = [
      for (final id in ids)
        if (known[id] == true) id,
    ];
    if (ids.isEmpty) return const {};
    final rows = await _database
        .customSelect(
          r'''
WITH readable AS MATERIALIZED (
  SELECT id FROM public.beacon
  WHERE id = ANY($2::text[]) AND kind = 0
    AND CASE WHEN id = ANY($3::text[]) THEN true
             ELSE public.beacon_can_read_admitted_helpers(id, $1) END
), ranked AS (
  SELECT h.beacon_id, h.user_id, u.display_name, u.image_id::text AS avatar,
         count(*) OVER (PARTITION BY h.beacon_id)::int AS total,
         row_number() OVER (PARTITION BY h.beacon_id ORDER BY h.user_id) AS rn
  FROM readable b
  JOIN public.beacon_admitted_helper h ON h.beacon_id = b.id
  JOIN public."user" u ON u.id = h.user_id
  WHERE NOT public.user_hidden_for_viewer(u, json_build_object('x-hasura-user-id', $1::text))
    AND u.display_name ~ '[^[:space:]]'
)
SELECT * FROM ranked WHERE rn <= 3 ORDER BY beacon_id, rn
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, ids)),
            Variable(TypedValue(Type.textArray, checked)),
          ],
        )
        .get();
    final result = <String, ConstellationAdmittedHelpers>{};
    for (final row in rows) {
      final summary = result.putIfAbsent(
        row.read<String>('beacon_id'),
        () => (
          total: row.read<int>('total'),
          people: <BeaconHierarchyOwnerSummary>[],
        ),
      );
      summary.people.add(
        BeaconHierarchyOwnerSummary(
          id: row.read<String>('user_id'),
          displayName: row.read<String>('display_name'),
          avatarImageId: row.readNullable<String>('avatar'),
        ),
      );
    }
    return result;
  }

  /// Reads contacts, active entries and candidate ties in one statement.
  Future<
    ({
      List<String> directContactIds,
      List<PhantomRecord> phantoms,
      List<ForeignPhantomRecord> foreignPhantoms,
      List<({bool isOwn, PhantomTie tie})> ties,
    })
  >
  _readFieldGraph(
    String viewerId,
    ConstellationAnchorProjection projection,
    List<String> visiblePeerIds,
  ) async {
    final pinnedIds = {
      for (final anchor in projection.anchors)
        if (anchor.target case ConstellationAnchorPhantomTarget(:final id)) id,
    };
    final rows = await _database
        .customSelect(
          r'''
WITH blocked_people AS (
  SELECT blocked_id AS id FROM public.user_block WHERE blocker_id = $1
  UNION ALL
  SELECT blocker_id AS id FROM public.user_block WHERE blocked_id = $1
), foreign_phantoms AS (
  SELECT p.id, p.display_name, p.owner_id, p.created_at
  FROM public.phantom p
  WHERE p.owner_id = ANY($2::text[]) AND
'''
          '${sharedPhantomPredicateSql()}'
          r'''
  ORDER BY p.created_at DESC, p.id
  LIMIT $3
)
SELECT vu.object AS id, 'contact' AS row_type, NULL::text AS display_name,
       NULL::text AS emoji, NULL::text AS created_at,
       NULL::text[] AS own_tag_ids, NULL::text AS invite_created_at,
       NULL::text AS private_avatar_object_key, NULL::text AS kind,
       NULL::text AS from_id, NULL::text AS to_id,
       NULL::timestamptz AS tie_created_at, false AS removal_requested,
       NULL::text AS owner_id, NULL::text AS owner_display_name,
       NULL::timestamptz AS foreign_created_at, NULL::text[] AS removal_askers,
       NULL::text AS pending_link_user_id,
       NULL::text[] AS emails, NULL::text[] AS phones
FROM public.vote_user vu
INNER JOIN public."user" u ON u.id = vu.object
WHERE vu.subject = $1
  AND vu.amount > 0
  AND vu.object <> $1
  AND NOT EXISTS (SELECT 1 FROM blocked_people WHERE id = vu.object)
UNION ALL
SELECT p.id, 'phantom', p.display_name, p.emoji, p.created_at::text,
       ARRAY(
         SELECT m.tag_id FROM public.phantom_tag_member m
         WHERE m.phantom_id = p.id AND m.owner_id = p.owner_id
         ORDER BY m.tag_id
       ),
       (
         SELECT i.created_at::text FROM public.invitation i
         WHERE i.phantom_id = p.id AND i.user_id = p.owner_id
           AND i.invited_id IS NULL
       ),
       (
         SELECT a.object_key FROM public.person_private_avatar a
         WHERE a.owner_id = p.owner_id AND a.subject_phantom_id = p.id
       ), NULL, NULL, NULL, NULL, p.removal_requested_at IS NOT NULL,
       NULL, NULL, NULL,
       ARRAY(
         SELECT json_build_object(
           'askerId', u.id, 'askerDisplayName', u.display_name
         )::text FROM public.phantom_removal_request r
         JOIN public."user" u ON u.id = r.asker_id
         WHERE r.phantom_id = p.id
         ORDER BY r.created_at, r.asker_id
       ),
       (
         SELECT l.user_id FROM public.phantom_link_proposal l
         WHERE l.owner_id = p.owner_id AND l.phantom_id = p.id
           AND l.state = 'pending'
       ),
       ARRAY(SELECT c.value FROM public.phantom_contact_point c
             WHERE c.phantom_id = p.id AND c.kind = 'email' AND c.value IS NOT NULL
             ORDER BY c.ordinal),
       ARRAY(SELECT c.value FROM public.phantom_contact_point c
             WHERE c.phantom_id = p.id AND c.kind = 'phone' AND c.value IS NOT NULL
             ORDER BY c.ordinal)
FROM public.phantom p
WHERE p.owner_id = $1 AND p.merged_at IS NULL AND p.merged_user_id IS NULL
UNION ALL
SELECT p.id, 'foreign_phantom', p.display_name, NULL, NULL, NULL, NULL, NULL,
       NULL, NULL, NULL, NULL, false, p.owner_id, u.display_name, p.created_at, NULL,
       NULL, NULL, NULL
FROM foreign_phantoms p
JOIN public."user" u ON u.id = p.owner_id
UNION ALL
SELECT id, 'tie', NULL, NULL, NULL, NULL, NULL, NULL,
       kind, from_id, to_id, created_at, false, author_id, NULL, NULL, NULL, NULL, NULL, NULL
'''
          'FROM (${phantomTieRowsSql(forField: true)}) AS ties\n'
          '''
WHERE NOT EXISTS (
  SELECT 1 FROM blocked_people WHERE id IN (ties.from_id, ties.to_id)
)
ORDER BY tie_created_at NULLS FIRST, foreign_created_at DESC NULLS LAST, id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, visiblePeerIds)),
            Variable.withInt(kConstellationForeignPhantomCap),
          ],
        )
        .get();
    final directContactIds = <String>[];
    final phantoms = <PhantomRecord>[];
    final foreignPhantoms = <ForeignPhantomRecord>[];
    final ties = <({bool isOwn, PhantomTie tie})>[];
    for (final row in rows) {
      final rowType = row.read<String>('row_type');
      if (rowType == 'tie') {
        ties.add((
          isOwn: row.read<String>('owner_id') == viewerId,
          tie: phantomTieFromRow(row),
        ));
      } else if (rowType == 'phantom') {
        final id = row.read<String>('id');
        final inviteCreatedAt = row.readNullable<String>('invite_created_at');
        phantoms.add(
          PhantomRecord(
            id: id,
            displayName: row.read<String>('display_name'),
            emoji: row.readNullable<String>('emoji'),
            emails: List<String>.unmodifiable(
              row.read<List<Object?>>('emails'),
            ),
            phones: List<String>.unmodifiable(
              row.read<List<Object?>>('phones'),
            ),
            ownTagIds: List<String>.unmodifiable(
              row.read<List<Object?>>('own_tag_ids'),
            ),
            pinState: pinnedIds.contains(id) ? PhantomPinState.pinned : null,
            inviteCreatedAt: inviteCreatedAt == null
                ? null
                : DateTime.parse(inviteCreatedAt).toUtc(),
            createdAt: DateTime.parse(row.read<String>('created_at')).toUtc(),
            privateAvatarObjectKey: row.readNullable<String>(
              'private_avatar_object_key',
            ),
            removalRequested: row.read<bool>('removal_requested'),
            pendingLinkUserId: row.readNullable<String>('pending_link_user_id'),
            removalRequests: [
              for (final request
                  in row.read<List<Object?>>('removal_askers').cast<String>())
                if (jsonDecode(request) case {
                  'askerId': final String id,
                  'askerDisplayName': final String name,
                })
                  (askerId: id, askerDisplayName: name),
            ],
          ),
        );
      } else if (rowType == 'foreign_phantom') {
        foreignPhantoms.add(
          ForeignPhantomRecord(
            id: row.read<String>('id'),
            displayName: row.read<String>('display_name'),
            ownerId: row.read<String>('owner_id'),
            ownerDisplayName: row.read<String>('owner_display_name'),
          ),
        );
      } else {
        directContactIds.add(row.read<String>('id'));
      }
    }
    return (
      directContactIds: directContactIds,
      phantoms: phantoms,
      foreignPhantoms: foreignPhantoms,
      ties: ties,
    );
  }

  /// Bond peers (people sharing a live Request with the viewer) outside
  /// [visibleSet], each with the titled Requests they share.
  Future<Map<String, List<ConstellationBondContext>>> _bondContexts(
    String viewerId,
    Set<String> visibleSet,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT b.peer_id, c.beacon_id, c.title
FROM public.person_bond_peers($1) b
CROSS JOIN LATERAL public.person_shared_contexts($1, b.peer_id) c
ORDER BY b.peer_id, c.beacon_id
''',
          variables: [Variable.withString(viewerId)],
        )
        .get();
    final result = <String, List<ConstellationBondContext>>{};
    for (final row in rows) {
      final peerId = row.read<String>('peer_id');
      if (visibleSet.contains(peerId)) {
        continue;
      }
      (result[peerId] ??= []).add(
        ConstellationBondContext(
          beaconId: row.read<String>('beacon_id'),
          title: row.read<String>('title'),
        ),
      );
    }
    return result;
  }

  /// Temporarily visible peers (forward holders and authors) not in
  /// [excluding], each with the forwarded Request that explains them.
  Future<Map<String, String>> _temporaryBeacons(
    String viewerId, {
    required Set<String> excluding,
  }) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT peer_id, beacon_id
FROM public.person_temporary_forward_peers($1)
ORDER BY peer_id, direction, beacon_id
''',
          variables: [Variable.withString(viewerId)],
        )
        .get();
    final result = <String, String>{};
    for (final row in rows) {
      final peerId = row.read<String>('peer_id');
      if (!excluding.contains(peerId)) {
        result.putIfAbsent(peerId, () => row.read<String>('beacon_id'));
      }
    }
    return result;
  }

  /// The forwarded Requests behind temporary peers, only those the viewer
  /// can read; the author's other Requests are not added.
  Future<List<ConstellationRequestRecord>> _temporaryRequests({
    required String viewerId,
    required Set<String> beaconIds,
    required bool showClosed,
  }) async {
    if (beaconIds.isEmpty) {
      return const [];
    }
    final statuses = constellationFieldBeaconStatuses(
      showClosed: showClosed,
    ).toList()..sort();
    final rows = await _database
        .customSelect(
          '''
SELECT $constellationRequestSelectColumns
FROM public.beacon b
$constellationRequestCoverJoins
WHERE b.id IN (SELECT public.beacon_readable_ids(\$1, \$2::text[]))
  AND b.status = ANY(\$3::int[])
  AND public.field_item_visible(\$1, b.kind, b.id)
ORDER BY b.user_id, b.id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, beaconIds.toList()..sort())),
            Variable(TypedValue(Type.integerArray, statuses)),
          ],
        )
        .get();
    return rows.map(readConstellationRequestRow).toList(growable: false);
  }

  /// A pinned contact node is the same identity-only record as in the
  /// snapshot's peers.
  static ConstellationAnchorProjection _withPinnedContactNodes(
    ConstellationAnchorProjection projection,
    Set<String> contactOnlyIds,
  ) => ConstellationAnchorProjection(
    revision: projection.revision,
    anchors: projection.anchors,
    pinnedPeers: [
      for (final peer in projection.pinnedPeers)
        if (contactOnlyIds.contains(peer.id) && peer.pinState == null)
          peer.asContactOnly()
        else
          peer,
    ],
    pinnedRequests: projection.pinnedRequests,
    supportPeers: projection.supportPeers,
    supportEdges: projection.supportEdges,
    serverFilteredBeaconIds: projection.serverFilteredBeaconIds,
    serverFilteredBeaconCount: projection.serverFilteredBeaconCount,
  );

  static int _compareEdges(
    ConstellationEdgeRecord a,
    ConstellationEdgeRecord b,
  ) {
    final src = a.src.compareTo(b.src);
    if (src != 0) {
      return src;
    }
    final dst = a.dst.compareTo(b.dst);
    return dst != 0 ? dst : a.tier.compareTo(b.tier);
  }

  ConstellationFieldRepository get _repo =>
      ConstellationFieldRepository(_database, _profiles);

  Future<List<ConstellationEdgeRecord>>? _allTrustEdges;

  final _profileById = <String, ConstellationPeerRecord?>{};

  /// Trust edges among the viewer and every visible peer, fetched at most
  /// once per snapshot, for the anchors' support closure (path resolution
  /// over the whole visible graph). A smaller node set filters it when it is
  /// already loaded: edges only ever join allowed nodes (the viewer and its
  /// visible peers), so the subset query would return exactly those rows.
  Future<List<ConstellationEdgeRecord>> _trustEdges({
    required String viewerId,
    required String context,
    required List<String> visiblePeerIds,
  }) => _allTrustEdges ??= _repo.trustEdges(
    viewerId: viewerId,
    context: context,
    nodeIds: {...visiblePeerIds, viewerId},
  );

  /// Profiles in id order; ids already fetched in this snapshot are reused.
  Future<List<ConstellationPeerRecord>> _peerProfiles(Set<String> ids) async {
    final missing = ids.where((id) => !_profileById.containsKey(id)).toSet();
    if (missing.isNotEmpty) {
      final fetched = await _repo.peerProfiles(ids: missing);
      for (final id in missing) {
        _profileById[id] = null;
      }
      for (final profile in fetched) {
        _profileById[profile.id] = profile;
      }
    }
    return [
      for (final id in ids.toList()..sort()) ?_profileById[id],
    ];
  }

  /// Posts the viewer authored or was admitted to (role 6), open and unexpired
  /// or pinned by the viewer (including closed Posts), plus their member webs.
  /// Members outside the viewer's visible peer set are only counted.
  Future<
    ({
      List<ConstellationPostRecord> posts,
      List<ConstellationMemberWebRecord> memberWebs,
    })
  >
  _postsAndMemberWebs({
    required String viewerId,
    required List<String> visiblePeerIds,
  }) async {
    // The anchor read already checked these beacon ids against the read wall.
    final known = _anchors.pinnedBeaconReadability;
    final readable = [
      for (final e in known.entries)
        if (e.value) e.key,
    ];
    final unreadable = [
      for (final e in known.entries)
        if (!e.value) e.key,
    ];
    final postRows = await _database
        .customSelect(
          '''
SELECT
  b.id,
  b.user_id AS author_id,
  b.expires_at,
  b.status,
  $constellationCoverThumbColumns,
  ${fieldPostHasUnreadSql()} AS has_unread,
  $constellationLastActivitySql AS last_activity_at,
  left(COALESCE(root.body, ''), \$2::int) AS root_excerpt,
  (b.id = ANY(\$3::text[]) OR EXISTS (
    SELECT 1 FROM public.beacon_pinned pin
    WHERE pin.beacon_id = b.id AND pin.user_id = \$1
  )) AS is_pinned
FROM public.beacon b
LEFT JOIN public.beacon_room_message root ON root.id = b.post_root_message_id
$constellationCoverThumbJoin
WHERE b.kind = 1
  AND public.field_item_visible(\$1, b.kind, b.id)
  AND CASE
    WHEN b.id = ANY(\$3::text[]) THEN true
    WHEN b.id = ANY(\$4::text[]) THEN false
    ELSE ${constellationBeaconContentReadableSql(viewerParam: r'$1', beaconAlias: 'b')}
  END
  AND $fieldPostOnMapSql
ORDER BY last_activity_at DESC, b.id
''',
          variables: [
            Variable.withString(viewerId),
            Variable.withInt(kConstellationPostExcerptLength),
            Variable(TypedValue(Type.textArray, [...readable]..sort())),
            Variable(TypedValue(Type.textArray, [...unreadable]..sort())),
          ],
        )
        .get();
    if (postRows.isEmpty) {
      return (
        posts: const <ConstellationPostRecord>[],
        memberWebs: const <ConstellationMemberWebRecord>[],
      );
    }

    final postIds = [for (final row in postRows) row.read<String>('id')];
    final memberRows = await _database
        .customSelect(
          r'''
SELECT m.beacon_id, m.person_id, bool_or(m.is_inside) AS is_inside
FROM (
  SELECT b.id AS beacon_id, b.user_id AS person_id, true AS is_inside
  FROM public.beacon b
  WHERE b.id = ANY($2::text[])
  UNION ALL
  SELECT bp.beacon_id, bp.user_id, true
  FROM public.beacon_participant bp
  WHERE bp.beacon_id = ANY($2::text[])
    AND bp.room_access = 3
    AND EXISTS (
      SELECT 1 FROM public.beacon_room_seen s
      WHERE s.beacon_id = bp.beacon_id AND s.user_id = bp.user_id
        AND s.thread_item_id IS NULL
    )
  UNION ALL
  SELECT e.beacon_id, e.recipient_id, false
  FROM public.beacon_forward_edge e
  WHERE e.beacon_id = ANY($2::text[]) AND e.cancelled_at IS NULL
) m
WHERE m.person_id <> $1
GROUP BY m.beacon_id, m.person_id
ORDER BY m.beacon_id, m.person_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, postIds)),
          ],
        )
        .get();

    final visible = visiblePeerIds.toSet();
    final memberWebs = <ConstellationMemberWebRecord>[];
    final hiddenByPost = <String, int>{};
    for (final row in memberRows) {
      final beaconId = row.read<String>('beacon_id');
      final personId = row.read<String>('person_id');
      if (visible.contains(personId)) {
        memberWebs.add(
          ConstellationMemberWebRecord(
            beaconId: beaconId,
            personId: personId,
            state: row.read<bool>('is_inside')
                ? ConstellationMemberWebState.inside
                : ConstellationMemberWebState.forwarded,
          ),
        );
      } else {
        hiddenByPost[beaconId] = (hiddenByPost[beaconId] ?? 0) + 1;
      }
    }

    return (
      posts: [
        for (final row in postRows)
          ConstellationPostRecord(
            id: row.read<String>('id'),
            authorId: row.read<String>('author_id'),
            lastActivityAt: readCustomSelectTimestamptz(
              row.data['last_activity_at'],
            )!,
            rootExcerpt: row.read<String>('root_excerpt'),
            coverThumb: readConstellationImage(row, 'cover_thumb'),
            isPinned: row.read<bool>('is_pinned'),
            hiddenReachCount: hiddenByPost[row.read<String>('id')] ?? 0,
            expiresAt: readCustomSelectTimestamptz(row.data['expires_at']),
            status: row.read<int>('status'),
            hasUnread: row.read<bool>('has_unread'),
          ),
      ],
      memberWebs: memberWebs,
    );
  }

  /// People the viewer has not been recorded as seeing yet, from the last
  /// [read]; the caller records them after the snapshot closes.
  List<String> unseenPeerIds = const [];

  /// True when the viewer has yet to complete the initial backfill.
  bool firstSeenBackfill = false;

  /// The peers kept under [peerBudget], reserved ones aside:
  /// own-tagged > direct contacts > bond / temporary > BFS depth over the
  /// visible trust graph > id.
  Future<({Set<String> ids, bool capped})> _cappedPeerIds({
    required String viewerId,
    required String context,
    required int peerBudget,
    required List<String> visiblePeerIds,
    required Set<String> reservedPeerIds,
    required Set<String> directContactIds,
    required Set<String> bondPeerIds,
    required Set<String> temporaryPeerIds,
  }) async {
    final candidates = {
      for (final id in [
        ...visiblePeerIds,
        ...bondPeerIds,
        ...temporaryPeerIds,
      ])
        if (!reservedPeerIds.contains(id)) id,
    };
    if (candidates.length <= peerBudget) {
      return (ids: candidates, capped: false);
    }

    final ownTagged = (await _ownTagIds(viewerId, candidates)).keys.toSet();
    final edges = await _trustEdges(
      viewerId: viewerId,
      context: context,
      visiblePeerIds: visiblePeerIds,
    );
    final adjacency = <String, List<String>>{};
    for (final edge in edges) {
      (adjacency[edge.src] ??= []).add(edge.dst);
      (adjacency[edge.dst] ??= []).add(edge.src);
    }
    final depth = <String, int>{viewerId: 0};
    final queue = [viewerId];
    for (var i = 0; i < queue.length; i++) {
      for (final next in adjacency[queue[i]] ?? const <String>[]) {
        if (!depth.containsKey(next)) {
          depth[next] = depth[queue[i]]! + 1;
          queue.add(next);
        }
      }
    }
    int tier(String id) => ownTagged.contains(id)
        ? 0
        : directContactIds.contains(id)
        ? 1
        : bondPeerIds.contains(id) || temporaryPeerIds.contains(id)
        ? 2
        : 3;
    final ranked = candidates.toList()
      ..sort((a, b) {
        final byTier = tier(a).compareTo(tier(b));
        if (byTier != 0) {
          return byTier;
        }
        final byDepth = (depth[a] ?? 1 << 30).compareTo(depth[b] ?? 1 << 30);
        return byDepth != 0 ? byDepth : a.compareTo(b);
      });
    return (ids: ranked.take(peerBudget).toSet(), capped: true);
  }

  /// The viewer's own tag ids per person among [personIds].
  Future<Map<String, List<String>>> _ownTagIds(
    String viewerId,
    Iterable<String> personIds,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT person_id, tag_id
FROM public.person_tag_member
WHERE owner_id = $1 AND person_id = ANY($2::text[])
ORDER BY person_id, tag_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, personIds.toList())),
          ],
        )
        .get();
    final result = <String, List<String>>{};
    for (final row in rows) {
      (result[row.read<String>('person_id')] ??= []).add(
        row.read<String>('tag_id'),
      );
    }
    return result;
  }

  /// [peers] with the viewer's tags, first-seen times, linked entries, and photos.
  Future<List<ConstellationPeerRecord>> _withFieldDetails(
    String viewerId,
    List<ConstellationPeerRecord> peers,
    List<String> ids,
    Map<String, DateTime?> seen,
    DateTime loadedAt,
  ) async {
    if (ids.isEmpty) return peers;
    final own = await _ownTagIds(viewerId, ids);
    final rows = await _database
        .customSelect(
          r'''
SELECT peer_id, kind::int AS kind, NULL::text AS merged_phantom_id,
       NULL::text AS private_avatar_object_key, false AS removal_requested
FROM public.person_auto_tags($1, $2::text[])
UNION ALL
SELECT merged_user_id, NULL::int, id, NULL::text, removal_requested
FROM (
  SELECT DISTINCT ON (p.merged_user_id) p.merged_user_id, p.id,
         p.removal_requested_at IS NOT NULL AS removal_requested
  FROM public.phantom p
  JOIN public.phantom_merge m ON m.id = p.current_merge_id
    AND m.phantom_id = p.id AND m.owner_id = p.owner_id
    AND m.user_id = p.merged_user_id AND m.origin = p.merge_origin
  WHERE p.owner_id = $1 AND p.merged_user_id = ANY($2::text[])
    AND p.merged_at IS NOT NULL AND m.undone_at IS NULL
  ORDER BY p.merged_user_id, p.merged_at DESC, p.id
) current_merges
UNION ALL
SELECT subject_user_id, NULL::int, NULL::text, object_key, false
FROM public.person_private_avatar
WHERE owner_id = $1 AND subject_user_id = ANY($2::text[])
ORDER BY peer_id, kind
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, ids)),
          ],
        )
        .get();
    final auto = <String, Set<int>>{};
    final mergedPhantoms = <String, ({String id, bool removalRequested})>{};
    final avatarKeys = <String, String>{};
    for (final row in rows) {
      final peerId = row.read<String>('peer_id');
      if (row.readNullable<String>('merged_phantom_id') case final phantomId?) {
        mergedPhantoms[peerId] = (
          id: phantomId,
          removalRequested: row.read<bool>('removal_requested'),
        );
      } else if (row.readNullable<String>('private_avatar_object_key')
          case final key?) {
        avatarKeys[peerId] = key;
      } else {
        (auto[peerId] ??= {}).add(row.read<int>('kind'));
      }
    }
    // The first response already shows later arrivals as New, even though
    // their first-seen rows are written after this read-only snapshot closes.
    // The viewer's first-ever population is backfilled and never lights up.
    if (!firstSeenBackfill) {
      for (final id in unseenPeerIds) {
        seen[id] = loadedAt;
        (auto[id] ??= {}).add(PersonAutoTagKind.newOnField.smallintValue);
      }
    }
    return [
      for (final peer in peers)
        if (peer.id == viewerId)
          peer
        else
          peer.withFieldDetails(
            ownTagIds: own[peer.id] ?? const [],
            autoTagKinds: (auto[peer.id] ?? const <int>{}).toList(),
            firstSeenAt: seen[peer.id],
            mergedPhantom: mergedPhantoms[peer.id],
            privateAvatarObjectKey: avatarKeys[peer.id],
          ),
    ];
  }

  Future<(Map<String, DateTime?>, List<ConstellationLinkHint>)>
  _readFirstSeenAndLinkHints(
    String viewerId,
    List<String> shownPeerIds,
    Set<String> population,
    DateTime loadedAt,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
WITH initialization AS (
  SELECT COALESCE((
    SELECT backfill_pending FROM public.person_field_first_seen_init
    WHERE viewer_id = $1
  ), true) AS pending
), named_phantoms AS (
  SELECT id, created_at,
         substring(lower(display_name) FROM '^[[:space:]]*([^[:space:]]+)') AS first_name
  FROM public.phantom
  WHERE owner_id = $1 AND merged_at IS NULL
), sightings AS (
  SELECT s.peer_id,
         CASE WHEN isfinite(s.first_seen_at) THEN s.first_seen_at END AS seen_at
  FROM public.person_field_first_seen s
  CROSS JOIN initialization i
  WHERE s.viewer_id = $1
    AND s.peer_id = ANY(CASE WHEN i.pending THEN $2::text[] ELSE $3::text[] END)
), hints AS (
  SELECT p.id AS peer_id, h.id AS phantom_id
  FROM named_phantoms h
  JOIN public."user" p ON p.id = ANY($2::text[])
  LEFT JOIN public.user_contact c ON c.viewer_id = $1 AND c.subject_id = p.id
  LEFT JOIN public.person_field_first_seen s ON s.viewer_id = $1 AND s.peer_id = p.id
  CROSS JOIN initialization i
  WHERE char_length(h.first_name) >= 2
    AND h.first_name IN (
      substring(lower(p.display_name) FROM '^[[:space:]]*([^[:space:]]+)'),
      substring(lower(c.contact_name) FROM '^[[:space:]]*([^[:space:]]+)')
    )
    AND COALESCE(s.first_seen_at, CASE WHEN i.pending
      THEN '-infinity'::timestamptz ELSE $4::timestamptz END) > h.created_at
    AND NOT EXISTS (
      SELECT 1
      FROM public.phantom linked
      JOIN public.phantom_merge m ON m.id = linked.current_merge_id
        AND m.phantom_id = linked.id AND m.owner_id = linked.owner_id
        AND m.user_id = linked.merged_user_id AND m.origin = linked.merge_origin
      WHERE linked.owner_id = $1 AND linked.merged_user_id = p.id
        AND linked.merged_at IS NOT NULL AND m.undone_at IS NULL
    )
    AND NOT EXISTS (
      SELECT 1 FROM public.phantom_link_hint_dismissal d
      WHERE d.phantom_id = h.id AND d.user_id = p.id
    )
)
SELECT i.pending, m.peer_id, m.seen_at, m.phantom_id
FROM initialization i
LEFT JOIN (
  SELECT peer_id, seen_at, NULL::text AS phantom_id FROM sightings
  UNION ALL
  SELECT peer_id, NULL::timestamptz, phantom_id FROM hints
) m ON true
ORDER BY m.phantom_id, m.peer_id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.textArray, population.toList())),
            Variable(TypedValue(Type.textArray, shownPeerIds)),
            Variable.withString(loadedAt.toIso8601String()),
          ],
        )
        .get();
    // The outer join returns the marker even when there are no peers.
    firstSeenBackfill = rows.first.read<bool>('pending');
    final seen = <String, DateTime?>{};
    final linkHints = <ConstellationLinkHint>[];
    for (final row in rows) {
      final peerId = row.readNullable<String>('peer_id');
      if (peerId == null) continue;
      final phantomId = row.readNullable<String>('phantom_id');
      if (phantomId == null) {
        seen[peerId] = readCustomSelectTimestamptz(row.data['seen_at']);
      } else {
        linkHints.add((phantomId: phantomId, userId: peerId));
      }
    }
    unseenPeerIds = [
      for (final id in firstSeenBackfill ? population : shownPeerIds)
        if (!seen.containsKey(id)) id,
    ];
    return (seen, linkHints);
  }

  Future<List<ConstellationRequestRecord>> _ownRequests({
    required String viewerId,
    required bool showClosed,
    required bool participatedOnly,
  }) async {
    final statuses = constellationFieldBeaconStatuses(showClosed: showClosed);
    final statusArray = statuses.toList()..sort();
    final participation = participatedOnly
        ? constellationViewerParticipatesSql(
            viewerParam: r'$1',
            beaconAlias: 'b',
          )
        : null;
    final rows = await _database
        .customSelect(
          '''
SELECT $constellationRequestSelectColumns
FROM public.beacon b
$constellationRequestCoverJoins
WHERE b.user_id = \$1
  AND public.field_item_visible(\$1, b.kind, b.id)
  AND b.kind = 0
  AND b.status = ANY(\$2::int[])
  AND b.published_at IS NOT NULL
  ${participation == null ? '' : 'AND ($participation)'}
ORDER BY b.id
''',
          variables: [
            Variable.withString(viewerId),
            Variable(TypedValue(Type.integerArray, statusArray)),
          ],
        )
        .get();
    return rows.map(readConstellationRequestRow).toList(growable: false);
  }

  Future<List<ConstellationRequestRecord>> _discoverableRequests({
    required String viewerId,
    required List<String> visiblePeerIds,
    required int cap,
    required Set<String> excludeBeaconIds,
    required bool showClosed,
    required bool participatedOnly,
  }) async {
    if (cap <= 0) {
      return const [];
    }
    final statuses = constellationFieldBeaconStatuses(showClosed: showClosed);
    final statusArray = statuses.toList()..sort();
    final participation = participatedOnly
        ? constellationViewerParticipatesSql(
            viewerParam: r'$1',
            beaconAlias: 'b',
          )
        : null;
    final statusVariable = Variable(TypedValue(Type.integerArray, statusArray));
    final excludedVariable = Variable(
      TypedValue(Type.textArray, excludeBeaconIds.toList()..sort()),
    );
    final peersVariable = Variable(TypedValue(Type.textArray, visiblePeerIds));

    // Keyset scan by activity DESC, id ASC: each batch passing the cheap
    // row predicates is checked for readability set-wise, and the key
    // advances past every examined candidate, readable or not, so each one is
    // asked about at most once and the scan stops at cap + 1 eligible rows.
    final eligible = <ConstellationRequestRecord>[];
    ({DateTime activityAt, String id})? cursor;
    while (eligible.length <= cap) {
      final after = cursor;
      final candidates = await _database
          .customSelect(
            '''
SELECT b.id, $constellationLastActivitySql::text AS activity_at
FROM public.beacon b
WHERE b.user_id = ANY(\$2::text[])
  AND public.field_item_visible(\$1, b.kind, b.id)
  AND b.is_discoverable
  AND b.kind = 0
  AND b.status = ANY(\$3::int[])
  AND b.published_at IS NOT NULL
  AND NOT public.block_hides(\$1, b.user_id)
  AND NOT (b.id = ANY(\$4::text[]))
  ${participation == null ? '' : 'AND ($participation)'}
  ${after == null ? '' : '''
  AND ($constellationLastActivitySql < \$6::timestamptz
    OR ($constellationLastActivitySql = \$6::timestamptz AND b.id > \$7))'''}
ORDER BY $constellationLastActivitySql DESC, b.id
LIMIT \$5
''',
            variables: [
              Variable.withString(viewerId),
              peersVariable,
              statusVariable,
              excludedVariable,
              Variable.withInt(kConstellationDiscoverableScanBatch),
              if (after != null) ...[
                Variable(TypedValue(Type.timestampTz, after.activityAt)),
                Variable.withString(after.id),
              ],
            ],
          )
          .get();
      if (candidates.isEmpty) {
        break;
      }
      final batchIds = [for (final row in candidates) row.read<String>('id')];
      cursor = (
        activityAt: DateTime.parse(
          candidates.last.read<String>('activity_at'),
        ).toUtc(),
        id: batchIds.last,
      );

      final rows = await _database
          .customSelect(
            '''
SELECT $constellationRequestSelectColumns
FROM public.beacon b
$constellationRequestCoverJoins
WHERE b.id IN (SELECT public.beacon_readable_ids(\$1, \$2::text[]))
ORDER BY last_activity_at DESC, b.id
''',
            variables: [
              Variable.withString(viewerId),
              Variable(TypedValue(Type.textArray, batchIds)),
            ],
          )
          .get();
      eligible.addAll(rows.map(readConstellationRequestRow));
      if (candidates.length < kConstellationDiscoverableScanBatch) {
        break;
      }
    }
    return eligible.length > cap ? eligible.sublist(0, cap + 1) : eligible;
  }
}
