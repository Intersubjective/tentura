/// Eligibility shared by the Field projection and actions on shared entries.
const sharedPhantomPredicateSql = r'''
p.owner_id <> $1 AND p.merged_at IS NULL AND p.merged_user_id IS NULL
AND NOT EXISTS (
  SELECT 1 FROM public.phantom_viewer_hide h
  WHERE h.viewer_id = $1 AND h.phantom_id = p.id
)
''';

/// When the visible peer set has not already been loaded, bind the viewer
/// to $1 and the Field context to $3.
const visibleSharedPhantomPredicateSql =
    r'''
p.owner_id = ANY(public.person_visible_peer_ids_tx($1, $3))
AND NOT public.block_hides($1, p.owner_id)
AND
'''
    '$sharedPhantomPredicateSql';
