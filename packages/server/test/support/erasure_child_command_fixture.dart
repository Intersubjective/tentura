import 'package:postgres/postgres.dart';

Future<void> seedErasureChildCommand(
  Session writer, {
  required String actor,
  required String command,
}) async {
  await writer.execute(
    Sql.named('''
INSERT INTO public.beacon_child_commands
  (actor_user_id, client_command_id, normalized_input_hash, result_state)
VALUES (@actor, @command, 'test-input-hash', 0)
'''),
    parameters: {'actor': actor, 'command': command},
  );
}

Future<int> erasureAccountCount(Session writer, String id) async {
  final rows = await writer.execute(
    Sql.named('SELECT count(*) FROM public."user" WHERE id = @id'),
    parameters: {'id': id},
  );
  return rows.single.single! as int;
}
