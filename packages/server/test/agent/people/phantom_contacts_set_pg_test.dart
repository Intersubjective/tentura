@Tags(['pg'])
library;

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../client/agent_client_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_PHANTOM_CONTACTS_SET_TEST_DB',
    defaultNamePrefix: 'tentura_test_phantom_contacts_set',
  );
  final skip = await pgSkipReason(target);

  late Connection db;
  setUpAll(() async {
    db = await setUpAgentClientDatabase(
      target,
      contactMatchHmacKeys: '1:private-contact-test-key',
    );
  });

  test(
    'An owner can add a matchable email without keeping its value or spending a check',
    () async {
      const owner = 'U000000000033';
      const email = 'x@example.com';
      await db.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@owner, 'Owner', @key)
'''),
        parameters: {'owner': owner, 'key': pgTestPublicKey('contacts-set', 1)},
      );
      final people = getIt<PhantomCase>();
      final id = await people.create(ownerId: owner, name: 'Alice');
      Future<int> usage() async {
        final rows = await db.execute(
          Sql.named('''
SELECT coalesce(sum(count), 0) FROM public.contact_check_usage
WHERE user_id = @owner
'''),
          parameters: {'owner': owner},
        );
        return rows.single.single! as int;
      }

      final before = await usage();
      // Dispatch dynamically so the missing case method fails at the call,
      // not while loading the suite. Exercise the real owner-scoped case.
      await ((people as dynamic).phantomContactsSet(
            ownerId: owner,
            id: id,
            emails: const [email],
            keepContacts: false,
          )
          as Future<void>);

      final points = await db.execute(
        Sql.named('''
SELECT kind, value, match_hmac, hmac_key_version
FROM public.phantom_contact_point WHERE phantom_id = @id
'''),
        parameters: {'id': id},
      );
      final hash = getIt<Env>().contactMatchKeyRing.hashNormalizedEmailForWrite(
        email,
      );
      expect(points.map((row) => row.toList()), [
        ['email', null, hash.digest.bytes, hash.version],
      ]);
      expect(await usage(), before);
    },
    skip: skip,
  );
}
