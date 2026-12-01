/// Eligibility shared by the Field projection and actions on shared entries.
const sharedPhantomPredicateSql = r'''
p.owner_id <> $1 AND p.merged_at IS NULL AND p.merged_user_id IS NULL
AND NOT EXISTS (
  SELECT 1 FROM public.phantom_viewer_hide h
  WHERE h.viewer_id = $1 AND h.phantom_id = p.id
)
''';
