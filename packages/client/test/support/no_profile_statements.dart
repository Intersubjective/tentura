// For app graphs assembled by hand that reach the own profile route, which
// reads statements: the production use case over a server that has none.

import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/port/capability_repository_port.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/statement/domain/entity/statement.dart';
import 'package:tentura/features/statement/domain/port/statement_repository_port.dart';
import 'package:tentura/features/statement/domain/use_case/statement_session_case.dart';

import '../features/auth/auth_test_helpers.dart';
import '../features/contacts/contacts_case_test.dart';
import 'fake_person_shared_context_port.dart';
import 'test_realtime_sync.dart';

ProfileStatementsCase noProfileStatements() {
  final auth = StreamingAuthLocal();
  final authCase = buildTestAuthCase(auth, EmptyAuthRemote());
  final sync = buildTestRealtimeSync();
  final names = ContactNameStore();
  final log = Logger('NoProfileStatements');
  final contacts = ContactsCase(
    FakeContactsRepository(),
    authCase,
    names,
    sync.case_,
    env: const Env(),
    logger: log,
  );
  final statements = _NoStatementRows();
  final session = StatementSessionCase(
    statements,
    authCase,
    env: const Env(),
    logger: log,
  );
  addTearDown(() async {
    await session.dispose();
    await contacts.dispose();
    await sync.port.dispose();
    await names.dispose();
    await auth.dispose();
  });
  return ProfileStatementsCase(
    statements,
    _Profiles(),
    ProfileViewCase(
      _Profiles(),
      _Likes(),
      _Capabilities(),
      contacts,
      sync.case_,
      FakePersonSharedContextPort(),
      env: const Env(),
      logger: log,
    ),
    session,
  );
}

final class _NoStatementRows extends Fake implements StatementRepositoryPort {
  @override
  Future<List<ProfileStatement>> profileList({
    required String subjectId,
  }) async => const [];
}

final class _Profiles extends Fake implements ProfileRepositoryPort {}

final class _Likes extends Fake implements LikeRemoteRepository {}

final class _Capabilities extends Fake implements CapabilityRepositoryPort {
  @override
  Stream<void> get changes => const Stream.empty();
}
