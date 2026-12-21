import '../database/tentura_db.dart';

/// The viewer's Hasura user_context membership, keyed by (user_id, context_name).
final class AgentContextRepository {
  const AgentContextRepository(this._db);
  final TenturaDb _db;

  Future<List<String>> list(String owner) => _db
      .customSelect(
        r'SELECT context_name FROM public.user_context WHERE user_id = $1 ORDER BY context_name',
        variables: [Variable.withString(owner)],
      )
      .map((row) => row.read<String>('context_name'))
      .get();

  Future<int> setMembership(
    String owner,
    String name, {
    required bool add,
  }) async {
    await _db.customUpdate(
      add
          ? r'INSERT INTO public.user_context (user_id, context_name) VALUES ($1, $2) ON CONFLICT DO NOTHING'
          : r'DELETE FROM public.user_context WHERE user_id = $1 AND context_name = $2',
      variables: [Variable.withString(owner), Variable.withString(name)],
      updateKind: add ? UpdateKind.insert : UpdateKind.delete,
    );
    final row = await _db
        .customSelect(
          r'SELECT count(*) AS total FROM public.user_context WHERE user_id = $1',
          variables: [Variable.withString(owner)],
        )
        .getSingle();
    return row.read<int>('total');
  }
}
