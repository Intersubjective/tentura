import 'dart:io';

import 'package:injectable/injectable.dart' show Environment;

import 'package:tentura_server/data/database/tentura_db.dart';
import 'package:tentura_server/data/repository/phantom_repository.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';
import 'package:tentura_server/env.dart';

Future<void> main(List<String> args) async {
  final lookup = _parseLookup(args);
  if (lookup == null) {
    stderr.writeln('''
Usage:
  dart run bin/utils/delete_phantom.dart --email EMAIL
  dart run bin/utils/delete_phantom.dart --owner OWNER_ID --name DISPLAY_NAME
''');
    exitCode = 64;
    return;
  }
  final target = Platform.environment['POSTGRES_DBNAME'];
  if (target == null || target.trim().isEmpty) {
    stderr.writeln('Set POSTGRES_DBNAME to the database to operate on.');
    exitCode = 64;
    return;
  }

  final env = Env(
    environment: Environment.test,
    pgDatabase: target,
    printEnv: false,
    isDebugModeOn: false,
  );
  final database = TenturaDb(env);
  try {
    final repository = PhantomRepository(database, env);
    final (method, deleted) = switch (lookup) {
      _ByEmail(:final email) => ('email', repository.eraseByEmail(email)),
      _ByName(:final owner, :final name) => (
        'name+owner',
        repository.eraseByName(owner, name),
      ),
    };
    var found = false;
    await for (final entry in deleted) {
      found = true;
      stdout.writeln(
        'erasure id=${entry.id} owner=${entry.ownerId} method=$method',
      );
    }
    if (!found) stdout.writeln('No matching phantom eligible for deletion.');
  } finally {
    await database.close();
  }
}

_Lookup? _parseLookup(List<String> args) {
  switch (args) {
    case ['--email', final input]:
      final email = normalizeAuthEmail(input);
      return email.isEmpty ? null : _ByEmail(email);
    case ['--owner', final ownerId, '--name', final name] ||
        ['--name', final name, '--owner', final ownerId]:
      final owner = ownerId.trim();
      final displayName = name.trim();
      return owner.isEmpty || displayName.isEmpty
          ? null
          : _ByName(owner, displayName);
    default:
      return null;
  }
}

sealed class _Lookup {
  const _Lookup();
}

final class _ByEmail extends _Lookup {
  const _ByEmail(this.email);

  final String email;
}

final class _ByName extends _Lookup {
  const _ByName(this.owner, this.name);

  final String owner;
  final String name;
}
