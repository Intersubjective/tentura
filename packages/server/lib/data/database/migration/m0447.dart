part of '_migrations.dart';

/// A personal change reloads only the viewer's sessions. ON CONFLICT's
/// unsuccessful WHERE and a DELETE matching no rows fire no row trigger.
final m0447 = Migration('0447', [
  r'''
CREATE FUNCTION public.field_hidden_changed() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  viewer text := CASE WHEN TG_OP = 'DELETE' THEN OLD.viewer_id ELSE NEW.viewer_id END;
BEGIN
  IF TG_OP <> 'UPDATE' OR NEW IS DISTINCT FROM OLD THEN
    -- Like dashboard_activation, 'global' means refresh the whole Field;
    -- a nonempty recipient array scopes fanout. User IDs denote blocks.
    PERFORM public.emit_realtime_entity_change('constellation_field', 'global', 'update', ARRAY[viewer]);
  END IF;
  RETURN NULL;
END
$$
''',
  '''
CREATE TRIGGER field_hidden_changed AFTER INSERT OR UPDATE OR DELETE ON public.field_hidden
FOR EACH ROW EXECUTE FUNCTION public.field_hidden_changed()
''',
]);
