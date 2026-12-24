/// Switch for showing one owner's entries and ties to other people, on every
/// surface. Off by owner decision until #901 is designed: only the owner sees
/// them. Set to `true` to share them again (#781 architecture, D2).
const sharedPhantomsEnabledSql = 'false';

/// Eligibility shared by the Field projection and actions on shared entries.
String sharedPhantomPredicateSql({String viewerSql = r'$1'}) =>
    '''
$sharedPhantomsEnabledSql
AND p.owner_id <> $viewerSql AND p.merged_at IS NULL AND p.merged_user_id IS NULL
AND NOT EXISTS (
  SELECT 1 FROM public.phantom_viewer_hide h
  WHERE h.viewer_id = $viewerSql AND h.phantom_id = p.id
)
''';

/// Eligibility when the visible peer set has not already been loaded.
String visibleSharedPhantomPredicateSql({
  String viewerSql = r'$1',
  String contextSql = r'$3',
}) =>
    '''
p.owner_id = ANY(public.person_visible_peer_ids_tx($viewerSql, $contextSql))
AND NOT public.block_hides($viewerSql, p.owner_id)
AND ${sharedPhantomPredicateSql(viewerSql: viewerSql)}
''';
