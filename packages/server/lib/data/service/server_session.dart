import 'package:postgres/postgres.dart';

import 'package:tentura_server/env.dart';

/// One database session outside the pool: opened by the first statement, and
/// again by the next one after it broke.
final class ServerSession {
  ServerSession(this._env, {this._onReopen});

  final Env _env;
  final Future<void> Function(Connection)? _onReopen;
  Future<Connection>? _connection;
  var _opened = false;

  /// Statements run in the order of the calls.
  Future<Result> execute(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final connection = await (_connection ??= _open());
    return connection.execute(Sql.named(sql), parameters: parameters);
  }

  Future<Connection> _open() async {
    try {
      final connection = await Connection.open(
        _env.pgEndpoint,
        settings: _env.pgEndpointSettings,
      );
      connection.closed.whenComplete(() => _connection = null).ignore();
      if (_opened) {
        try {
          await _onReopen?.call(connection);
        } on Object {
          // What it took must not outlive it, such as an advisory lock.
          await connection.close();
          rethrow;
        }
      }
      _opened = true;
      return connection;
    } on Object {
      _connection = null;
      rethrow;
    }
  }
}
