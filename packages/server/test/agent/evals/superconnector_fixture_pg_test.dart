@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../../../tool/agent_eval_fixture.dart';
import '../../support/disposable_pg_target.dart';

typedef _SavedContact = ({
  String kind,
  String id,
  String name,
  String? email,
});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_EVAL_FIXTURE_TEST_DB',
    defaultNamePrefix: 'tentura_test_eval_fixture',
  );
  final skip = await pgSkipReason(target);

  late final DisposablePgWriterSession session;
  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    addTearDown(() => tearDownDisposablePgWriter(session: session));
  });

  test(
    'seeding creates one superconnector and preserves its 60 saved contacts on retry',
    () async {
      final initialAccounts = await _accounts(session.writer);
      final readContacts = await session.writer.prepare(_savedContactsQuery);
      addTearDown(readContacts.dispose);

      final ownerId = await seedSuperconnector(target.databaseEnv);
      expect(
        initialAccounts.map((account) => account.id),
        isNot(contains(ownerId)),
      );
      final accounts = await _accounts(session.writer);
      final owner = accounts.where((account) => account.id == ownerId);
      expect(owner, hasLength(1), reason: 'The account must exist in Postgres');
      expect(
        accounts.where((account) => account.name == owner.single.name),
        hasLength(1),
        reason: 'The fixture should create only one superconnector account',
      );

      final contacts = await _savedContacts(readContacts, ownerId);
      expect(_contactIdentities(contacts), hasLength(60));
      final addresses = {
        for (final contact in contacts)
          if (contact.email case final String email)
            (contact.kind, contact.id, email.trim().toLowerCase()),
      };
      final emails = addresses.map((address) => address.$3);
      expect(
        emails.toSet().length,
        lessThan(addresses.length),
        reason: 'Two distinct saved contacts should share an email',
      );
      final emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
      expect(
        emails,
        anyElement(isNot(matches(emailPattern))),
        reason: 'The saved fixture should include a malformed email',
      );

      final verifiedEmails = await _verifiedEmails(session.writer);
      final valid = emails.where(emailPattern.hasMatch).toSet();
      expect(
        verifiedEmails.where(
          (row) => row.accountId != ownerId && valid.contains(row.email),
        ),
        isNotEmpty,
        reason: 'A contact should belong to another existing Tentura account',
      );

      expect(await seedSuperconnector(target.databaseEnv), ownerId);
      final reseededContacts = await _savedContacts(readContacts, ownerId);
      expect(_contactIdentities(reseededContacts), hasLength(60));
      expect(reseededContacts, contacts);
      expect(await _accounts(session.writer), accounts);
      expect(await _verifiedEmails(session.writer), verifiedEmails);
    },
    skip: skip,
  );
}

// A contact can have multiple email points. Count each saved person once
// while retaining all email values in the snapshot.
Set<(String, String)> _contactIdentities(List<_SavedContact> contacts) => {
  for (final contact in contacts) (contact.kind, contact.id),
};

final _savedContactsQuery = Sql.named('''
SELECT 'phantom' AS kind, p.id, p.display_name AS name, e.value AS email
FROM public.phantom AS p
LEFT JOIN public.phantom_contact_point AS e
  ON e.phantom_id = p.id AND e.kind = 'email'
WHERE p.owner_id = @owner AND p.merged_user_id IS NULL
UNION ALL
SELECT 'user' AS kind, c.subject_id, c.contact_name, e.value
FROM public.user_contact AS c
LEFT JOIN public.account_verified_contact AS e
  ON e.account_id = c.subject_id AND e.kind = 'email'
WHERE c.viewer_id = @owner
ORDER BY email, name, kind, id
''');

Future<List<_SavedContact>> _savedContacts(
  Statement readContacts,
  String ownerId,
) async => [
  for (final row in await readContacts.run({'owner': ownerId}))
    (
      kind: row[0]! as String,
      id: row[1]! as String,
      name: row[2]! as String,
      email: row[3] as String?,
    ),
];

Future<List<({String id, String? name})>> _accounts(Connection writer) async =>
    [
      for (final row in await writer.execute('''
SELECT id, display_name
FROM public."user"
ORDER BY id
'''))
        (id: row[0]! as String, name: row[1] as String?),
    ];

Future<List<({String accountId, String email})>> _verifiedEmails(
  Connection writer,
) async => [
  for (final row in await writer.execute('''
SELECT c.account_id, lower(trim(c.value))
FROM public.account_verified_contact AS c
JOIN public."user" AS u ON u.id = c.account_id
WHERE c.kind = 'email'
ORDER BY c.account_id, lower(trim(c.value))
'''))
    (accountId: row[0]! as String, email: row[1]! as String),
];
