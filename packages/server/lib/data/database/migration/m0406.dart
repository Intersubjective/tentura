part of '_migrations.dart';

/// Even an open poll has recipients who may see counts but not voters.
/// Preserve fanout and let the viewer-specific room read disclose identities.
final m0406 = Migration('0406', [
  m0322.statements
      .singleWhere(
        (sql) => sql.startsWith(
          'CREATE OR REPLACE FUNCTION public.emit_realtime_entity_change(',
        ),
      )
      .replaceFirst(
        "'actor_user_id', actor_user_id",
        "'actor_user_id', CASE WHEN p_entity <> 'room_poll' THEN actor_user_id END",
      ),
]);
