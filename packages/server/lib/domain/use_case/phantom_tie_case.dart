import 'package:injectable/injectable.dart';
import 'package:tentura_root/domain/entity/phantom_tie.dart';

import 'package:tentura_server/utils/id.dart';

import '../entity/person_subject.dart';
import '../exception.dart';
import '../port/lock_step_hook.dart';
import '../port/owner_graph_transaction_port.dart';
import '../port/phantom_tie_repository_port.dart';

@lazySingleton
final class PhantomTieCase {
  const PhantomTieCase(
    this._ownerGraph,
    this._repository, {
    this._lockStepHook,
  });

  final OwnerGraphTransactionPort _ownerGraph;
  final PhantomTieRepositoryPort _repository;
  final LockStepHook? _lockStepHook;

  Future<String> create({
    required String author,
    required PersonSubject from,
    required PersonSubject to,
    required PhantomTieKind kind,
    Future<void> Function(String id)? onWritten,
  }) async {
    if (from.userId case final fromUser?) {
      if (fromUser != author || to.userId != null) {
        throw const IdWrongException(
          description: 'Invalid suggested tie endpoints',
        );
      }
    }
    final owners = {author, ...await _repository.phantomOwners(from, to)};
    final id = generateId('PTI');
    return _ownerGraph.run(owners, author, (scope) async {
      await _lockStepHook?.pause(LockStepHook.tieAfterScope);
      final written =
          await _repository.create(
            scope,
            id: id,
            author: author,
            from: from,
            to: to,
            kind: kind,
          ) ??
          (throw const IdNotFoundException(
            description: 'Suggested tie endpoint is unavailable',
          ));
      await onWritten?.call(written);
      return written;
    });
  }

  Future<bool> delete(
    String author,
    String id, {
    Future<void> Function(String id)? onWritten,
  }) => _ownerGraph.run(
    {author},
    author,
    (scope) async {
      if (!await _repository.delete(scope, author, id)) {
        throw const IdNotFoundException(description: 'Suggested tie not found');
      }
      await onWritten?.call(id);
      return true;
    },
  );

  Future<List<PhantomTie>> list(String author) => _repository.list(author);
}
