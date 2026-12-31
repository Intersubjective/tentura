part of '_migrations.dart';

/// Retire the label ledger without turning its contents into statements.
/// Reuse the last definitions so the audience, block and ranking predicates
/// stay identical. CREATE OR REPLACE keeps the surviving functions' grants.
final m0440 = Migration('0440', [
  m0193.statements
      .singleWhere(
        (sql) =>
            sql.contains('CREATE FUNCTION public.attention_provenance_data('),
      )
      .replaceFirst('CREATE FUNCTION', 'CREATE OR REPLACE FUNCTION')
      .replaceFirst(RegExp(r'  sender_reason_slugs AS \([\s\S]*?\n  \),\n'), '')
      .replaceAll(RegExp(r'    LEFT JOIN sender_reason_slugs .*\n'), '')
      .replaceFirst("      'reasonSlugs', coalesce(srs.slugs, '{}'),\n", '')
      .replaceFirst(",\n      coalesce(srs.slugs, '{}') AS reason_slugs", '')
      .replaceFirst(",\n            'reasonSlugs', reason_slugs", ''),
  '''
COMMENT ON FUNCTION public.attention_provenance_data(text,text,text,text,boolean)
IS 'Forward senders, count, strongest note and latest note share the same filtered edges.'
''',
  m0326.statements[1].replaceFirst(
    '''
  ELSIF entity_type = 'person_capability_event' THEN
    entity_id := COALESCE(NEW.subject_user_id, OLD.subject_user_id);
    user_ids := ARRAY[
      COALESCE(NEW.subject_user_id, OLD.subject_user_id),
      COALESCE(NEW.observer_user_id, OLD.observer_user_id)
    ];

''',
    '\n',
  ),
  m0329.statements.single.replaceFirst(
    '''
    OR OLD.primary_need_slug IS DISTINCT FROM NEW.primary_need_slug
    OR OLD.needs IS DISTINCT FROM NEW.needs
''',
    '\n',
  ),
  r'''
CREATE OR REPLACE FUNCTION public.beacon_help_offer_mark_edited() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status = 0 AND NEW.status = 0 AND NEW.message IS DISTINCT FROM OLD.message THEN
    NEW.edited_at := now();
  ELSE
    NEW.edited_at := OLD.edited_at;
  END IF;
  RETURN NEW;
END;
$$
''',
  r'''
DO $$
DECLARE
  entry record;
BEGIN
  FOR entry IN
    SELECT id, owner_id FROM public.phantom_merge WHERE undo ? 'copiedLabels'
  LOOP
    PERFORM set_config('tentura.owner_scopes', jsonb_build_array(entry.owner_id)::text, true);
    UPDATE public.phantom_merge SET undo = undo - 'copiedLabels' WHERE id = entry.id;
  END LOOP;
END;
$$
''',
  'DROP FUNCTION public.cap_cell_rebuild(text,text,text,integer,double precision,double precision)',
  'DROP FUNCTION public.cap_cell_lock(text,text,text)',
  'DROP FUNCTION public.cap_generation_bump(text,text,text)',
  'DROP FUNCTION public.cap_strength(double precision,double precision,timestamptz,double precision)',
  // DROP removes the owned triggers, constraints, indexes and ACLs. No CASCADE:
  // a dependency outside these tables must be handled explicitly.
  '''
DROP TABLE public.capability_evidence_edge, public.capability_evidence_generation,
  public.capability_routing_mute, public.ego_witness_window,
  public.beacon_closure_acknowledgement, public.phantom_capability_label,
  public.person_capability_event
''',
  'ALTER TABLE public.beacon DROP COLUMN primary_need_slug, DROP COLUMN needs',
  'ALTER TABLE public.beacon_help_offer DROP COLUMN help_type',
]);
