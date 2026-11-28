import 'package:tentura_root/domain/entity/phantom_tie.dart';

import '../entity/person_subject.dart';
import 'owner_graph_transaction_port.dart';

abstract interface class PhantomTieRepositoryPort {
  Future<Set<String>> phantomOwners(PersonSubject from, PersonSubject to);

  /// Rechecks the active endpoints and destination visibility under the scope.
  /// Returns null when an endpoint is unavailable to the author.
  Future<String?> create(
    OwnerGraphScope scope, {
    required String id,
    required String author,
    required PersonSubject from,
    required PersonSubject to,
    required PhantomTieKind kind,
  });

  Future<bool> delete(OwnerGraphScope scope, String author, String id);

  Future<List<PhantomTie>> list(String author);
}
