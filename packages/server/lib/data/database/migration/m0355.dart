part of '_migrations.dart';

/// Removal requests use the same private Field invalidation as entry changes.
final m0355 = Migration('0355', [
  r'''
CREATE OR REPLACE FUNCTION public.notify_phantom_change() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE
  _owner_id text;
  _marker_key text;
BEGIN
  IF TG_TABLE_NAME = 'phantom_removal_request' THEN
    SELECT owner_id INTO _owner_id FROM public.phantom WHERE id = NEW.phantom_id;
  ELSE
    _owner_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.owner_id ELSE NEW.owner_id END;
  END IF;

  _marker_key := 'tentura.phantom_hint_' || md5(_owner_id);
  IF current_setting(_marker_key, true) = 'done'
     OR NOT EXISTS (SELECT 1 FROM public."user" WHERE id = _owner_id) THEN
    RETURN NULL;
  END IF;
  PERFORM set_config(_marker_key, 'done', true);

  PERFORM public.emit_realtime_entity_change_strict(
    'phantom', _owner_id, 'update', ARRAY[_owner_id]
  );
  RETURN NULL;
END;
$$
''',
  '''
CREATE CONSTRAINT TRIGGER phantom_removal_request_notify_trg
AFTER INSERT ON public.phantom_removal_request
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION public.notify_phantom_change()
''',
]);
