import 'dart:async';

import 'package:postgres/postgres.dart';

import 'package:tentura_server/data/service/server_session.dart';
import 'package:tentura_server/env.dart';

/// This process as a run of the native encoder (m0425). While a native call
/// may be running its row says so, and the next server takes a dead run with
/// that mark for a crash.
final class EncoderRunRepository {
  EncoderRunRepository._(this._env);

  /// Null in safe mode: the library must not be opened. Otherwise the run is
  /// marked already, for loading, until [loaded].
  static Future<EncoderRunRepository?> start(Env env) async {
    final run = EncoderRunRepository._(env);
    final started = await run._session.execute(
      'SELECT public.start_semantic_encoder_run()',
    );
    final id = started.single.single as int?;
    if (id == null) return null;
    run.id = id;
    return run;
  }

  /// Ends run [id] of this process while its own isolate is stuck.
  static Future<void> endStuck(Env env, int id) =>
      ServerSession(env).execute(_end, {'id': id});

  static const _end = 'SELECT public.end_semantic_encoder_run(@id::integer)';

  final Env _env;
  late final int id;
  late final _session = ServerSession(_env, onReopen: _resume);

  var _calls = 0;
  Future<void>? _marked;

  /// Without this session the run looked dead, so its row may be gone, or be
  /// going: only under the lock can no other server delete the restored one.
  Future<void> _resume(Connection connection) async {
    await connection.execute('SELECT pg_advisory_lock(425, $id)');
    await connection.execute(
      'INSERT INTO public.semantic_encoder_run (id) '
      'OVERRIDING SYSTEM VALUE VALUES ($id) ON CONFLICT DO NOTHING',
    );
  }

  void loaded() => _unmark();

  /// Runs [call], which uses the library, with the run marked. [settled] tells
  /// whether the library is idle once no call is waiting for it any more. If
  /// the mark cannot be written, [call] does not run and this throws.
  Future<T> guard<T>(
    Future<T> Function() call, {
    required bool Function() settled,
  }) async {
    _calls++;
    try {
      await (_marked ??= _session.execute(
        'UPDATE public.semantic_encoder_run SET native_since = now() '
        'WHERE id = @id',
        {'id': id},
      ));
      return await call();
    } finally {
      if (--_calls == 0) {
        _marked = null;
        if (settled()) _unmark();
      }
    }
  }

  /// Nobody waits for this. A mark that stays is renewed or removed by the
  /// next call.
  void _unmark() => _session.execute(
    'UPDATE public.semantic_encoder_run SET native_since = NULL WHERE id = @id',
    {'id': id},
  ).ignore();

  /// Gives back this run's jobs. What happens to the process now is no crash.
  Future<void> end() => _session.execute(_end, {'id': id});
}
