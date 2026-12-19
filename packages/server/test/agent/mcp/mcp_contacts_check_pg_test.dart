@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/use_case/contact_check_case.dart';
import 'package:tentura_server/env.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/account_limit_override_fixture.dart';
import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/pg_wait.dart';
import '../authorize/oauth_authorize_pg_fixture.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart' show JsonObject, readToolOutput;
import 'mcp_transport_fixture.dart';

const _tool = 'tentura_contacts_check';
const _matchedAccount = 'U0123456789ab';
const _matchedEmail = 'alice@example.com';
const _missingEmail = 'absent@example.com';
const _onTentura = 'on_tentura';
const _notFound = 'not_found';
const _unknown = 'unknown';

typedef _ContactResult = ({String email, String result});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_CONTACTS_CHECK_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_contacts_check',
  );
  final skip = await pgSkipReason(target);

  group('Checking contacts in batches', () {
    late McpProbe probe;
    late OAuthAuthorizeFixture db;
    late String owner;
    late String token;
    var accountNumber = 0;

    Future<String> createAccount() async {
      final number = ++accountNumber;
      final id = 'U${number.toRadixString(16).padLeft(12, '0')}';
      await _insertAccount(db, id, number);
      return id;
    }

    Future<String> issueFor(String account) async {
      final code = await db.approveCode(
        browserSession: await db.session(user: account),
        scopes: ['tentura.read'],
      );
      return (await expectIssuedTokens(await db.redeem(code))).access;
    }

    setUpAll(() async {
      db = await startTokenFixture(
        target,
        maxConnectionCount: 4,
        contactMatchHmacKeys: '1:contact-batch-test-key',
      );
      probe = createMcpProbe(
        db.api,
        Uri.parse(db.origin),
        requestContext: const {},
      );
      await _insertAccount(db, _matchedAccount, 0);
      final hash = getIt<Env>().contactMatchKeyRing.hashNormalizedEmailForWrite(
        _matchedEmail,
      );
      await db.query(
        '''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES ('V0123456789ab', @id, 'email', @email, 'email',
        decode(@hash, 'hex'), @version)
''',
        {
          'id': _matchedAccount,
          'email': _matchedEmail,
          'hash': hash.digest.toString(),
          'version': hash.version,
        },
      );
      await db.query(
        'INSERT INTO public.user_privacy_setting (user_id, enabled) '
        'VALUES (@id, true)',
        {'id': _matchedAccount},
      );
    });

    setUp(() async {
      await db.reset();
      await _setQuotaDay(db, '2040-01-02');
      owner = await createAccount();
      token = await issueFor(owner);
    });

    Future<int> usage({String? account, int daysAgo = 0}) async {
      final rows = await db.query(
        '''
SELECT coalesce(sum(count), 0) FROM public.contact_check_usage
WHERE user_id = @owner AND day = public.utc_today() - @daysAgo::int
''',
        {'owner': account ?? owner, 'daysAgo': daysAgo},
      );
      return rows.single.single! as int;
    }

    Future<void> limit(int checks) async {
      await insertAccountLimitOverride(
        db.writer,
        owner,
        contactCheckDaily: checks,
      );
    }

    Future<void> expectCachedEmails(Iterable<String> emails) async {
      final keys = getIt<Env>().contactMatchKeyRing;
      final cache = await db.query(
        '''
SELECT encode(match_hmac, 'hex') FROM public.contact_check_cache
WHERE owner_id = @owner
''',
        {'owner': owner},
      );
      expect(
        cache.map((row) => row.single),
        unorderedEquals([
          for (final email in emails)
            keys.hashNormalizedEmailForWrite(email).digest.toString(),
        ]),
        reason: 'Only definite answers should be cached for $owner: $emails',
      );
    }

    Future<http.Response> call(
      List<String> emails, {
      String? access,
      McpProbe? via,
    }) => (via ?? probe).post(
      'tools/call',
      token: access ?? token,
      revision: '2025-11-25',
      params: {
        'name': _tool,
        'arguments': {'emails': emails},
      },
    );

    Future<List<_ContactResult>> check(
      List<String> emails, {
      String? access,
      McpProbe? via,
    }) async => _readResults(
      requireResult(await call(emails, access: access, via: via)),
      emails,
    );

    group('Selected circle discovery', () {
      tearDown(() async {
        final changes = await db.query(
          'SELECT (SELECT count(*) FROM public.vote_user WHERE subject = @owner), '
          '(SELECT count(*) FROM public.phantom WHERE owner_id = @owner)',
          {'owner': owner},
        );
        expect(changes.single.toList(), [
          0,
          0,
        ], reason: 'Discovery creates neither trust nor people');
      });

      Future<JsonObject> keyed(List<JsonObject> contacts) async =>
          readToolOutput(
            await probe.post(
              'tools/call',
              token: token,
              revision: legacyRevision,
              params: {
                'name': _tool,
                'arguments': {'contacts': contacts},
              },
            ),
          );

      test(
        'echoes each key even for duplicates and preserves the exact legacy response',
        () async {
          const contacts = [
            {'client_key': 'k1', 'email': _matchedEmail},
            {'client_key': 'k2', 'email': _missingEmail},
            {'client_key': 'k3', 'email': _matchedEmail},
          ];
          expect(await keyed(contacts), {
            'results': [
              {...contacts[0], 'result': _onTentura},
              {...contacts[1], 'result': _notFound},
              {...contacts[2], 'result': _onTentura},
            ],
          });
          expect(readToolOutput(await call([_matchedEmail, _missingEmail])), {
            'results': [
              {'email': _matchedEmail, 'result': _onTentura},
              {'email': _missingEmail, 'result': _notFound},
            ],
          });
          expect(await usage(), 2);
        },
      );

      test(
        'a cached match after email discovery opt-out is indistinguishable from an absent email',
        () async {
          expect((await check([_matchedEmail])).single.result, _onTentura);
          await db.query(
            'UPDATE public.user_privacy_setting SET enabled = false WHERE user_id = @id',
            {'id': _matchedAccount},
          );
          addTearDown(() async {
            await db.query(
              'UPDATE public.user_privacy_setting SET enabled = true WHERE user_id = @id',
              {'id': _matchedAccount},
            );
          });
          const contacts = [
            {'client_key': 'known', 'email': _matchedEmail},
            {'client_key': 'other', 'email': _missingEmail},
          ];
          expect(await keyed(contacts), {
            'results': [
              for (final row in contacts) {...row, 'result': _notFound},
            ],
          });
        },
      );

      test(
        'a keyed check after the last daily debit returns unknown, never a miss',
        () async {
          await limit(1);
          expect((await check([_missingEmail])).single.result, _notFound);
          const contact = {'client_key': 'k1', 'email': _matchedEmail};
          expect(await keyed([contact]), {
            'results': [
              {...contact, 'result': _unknown},
            ],
          });
          expect(await usage(), 1);
          await expectCachedEmails([_missingEmail]);
        },
      );
    });

    test(
      'returns a match and a miss by input email and charges two checks',
      () async {
        expect(
          await getIt<ContactCheckCase>().hasVisibleEmailMatch(owner, [
            _matchedEmail,
          ]),
          isTrue,
          reason: 'The verified and discoverable contact fixture must match',
        );
        expect(await usage(), 0);

        expect(await check([_matchedEmail, _missingEmail]), [
          (email: _matchedEmail, result: _onTentura),
          (email: _missingEmail, result: _notFound),
        ]);
        expect(await usage(), 2);
      },
    );

    test('omits account IDs from structured and text match results', () async {
      const emails = [_matchedEmail];
      final result = requireResult(await call(emails));
      expect(_readResults(result, emails).single.result, _onTentura);

      final content = result['content'];
      expect(content, [containsPair('type', 'text')]);
      final text =
          ((content! as List<Object?>).single! as Map<String, Object?>)['text'];
      expect(text, isA<String>());
      expect(jsonDecode(text! as String), result['structuredContent']);
      for (final output in [jsonEncode(result['structuredContent']), text]) {
        expect(output, isNot(contains(_matchedAccount)));
        expect(
          output,
          isNot(matches(RegExp(r'\bU[0-9a-f]{12}\b', caseSensitive: false))),
        );
      }
    });

    test(
      'reuses a fresh result for free and charges again after 24 hours',
      () async {
        const emails = [_matchedEmail];
        final first = await check(emails);
        expect(first.single.result, _onTentura);
        expect(await usage(), 1);
        expect(await check(emails), first);
        expect(await usage(), 1);

        final aged = await db.query(
          '''
UPDATE public.contact_check_cache
SET checked_at = now() - interval '25 hours'
WHERE owner_id = @owner
RETURNING match_hmac
''',
          {'owner': owner},
        );
        expect(aged, hasLength(1));

        expect(await check(emails), first);
        expect(await usage(), 2);
      },
    );

    test(
      'charges each owner independently for checking the same email',
      () async {
        const emails = [_matchedEmail];
        final otherOwner = await createAccount();
        await db.query('DELETE FROM public.oauth_authorize_tx');
        final otherToken = await issueFor(otherOwner);
        expect(await usage(account: otherOwner), 0);

        final first = await check(emails);
        expect(first.single.result, _onTentura);
        expect(await usage(), 1);
        expect(await check(emails, access: otherToken), first);
        expect(await usage(account: otherOwner), 1);
        expect(await usage(), 1);
      },
    );

    test(
      'returns unknown for malformed addresses without spending quota',
      () async {
        expect(
          await check([
            'not-an-email',
            _matchedEmail,
            '+31612345678',
            _missingEmail,
          ]),
          [
            (email: 'not-an-email', result: _unknown),
            (email: _matchedEmail, result: _onTentura),
            (email: '+31612345678', result: _unknown),
            (email: _missingEmail, result: _notFound),
          ],
        );
        expect(await usage(), 2);
      },
    );

    test(
      'normalizes duplicate addresses and charges once for both inputs',
      () async {
        const variant = ' Alice@Example.COM ';
        expect(await check([variant, _matchedEmail]), [
          (email: variant, result: _onTentura),
          (email: _matchedEmail, result: _onTentura),
        ]);
        expect(await usage(), 1);
      },
    );

    test(
      'accepts 100 addresses and rejects 101 without a result or debit',
      () async {
        expect(
          (await check(_absentEmails('maximum', 100))).map((row) => row.result),
          everyElement(_notFound),
        );
        expect(await usage(), 100);
        expectMcpError(await call(_absentEmails('oversize', 101)), -32602);
        expect(await usage(), 100);
      },
    );

    test(
      'returns unknown for every address when no quota is available',
      () async {
        await limit(0);

        expect(await check([_matchedEmail, _missingEmail]), [
          (email: _matchedEmail, result: _unknown),
          (email: _missingEmail, result: _unknown),
        ]);
        expect(await usage(), 0);
      },
    );

    test(
      'uses the last three checks and retries unanswered emails on a new UTC day',
      () async {
        await limit(4);
        expect((await check([_missingEmail])).single.result, _notFound);
        expect(await usage(), 1);

        final answers = await check(_absentEmails('partial', 5));
        final unanswered = [
          for (final row in answers)
            if (row.result == _unknown) row.email,
        ];
        expect(unanswered, hasLength(2));
        expect(answers.where((row) => row.result == _notFound), hasLength(3));
        expect(await usage(), 4);

        await expectCachedEmails([
          _missingEmail,
          for (final row in answers)
            if (row.result == _notFound) row.email,
        ]);

        await _setQuotaDay(db, '2040-01-03');
        expect(await usage(), 0);
        expect((await check(unanswered)).map((row) => row.result), [
          _notFound,
          _notFound,
        ]);
        expect(await usage(), 2);
        expect(await usage(daysAgo: 1), 4);
      },
    );

    test('concurrent batches share the effective daily quota', () async {
      await limit(3);
      expect(await usage(), 0);
      final secondProbe = createMcpProbe(
        db.api,
        Uri.parse(db.origin),
        requestContext: const {},
      );
      final replies = await Future.wait([
        check(_absentEmails('first', 2)),
        check(_absentEmails('second', 2), via: secondProbe),
      ]).timeout(kCompletionWait);

      final answers = replies.expand((batch) => batch);
      expect(
        answers.map((row) => row.result),
        unorderedEquals([_notFound, _notFound, _notFound, _unknown]),
      );
      expect(await usage(), 3);
      // Check the addresses that received the three charged answers.
      await expectCachedEmails([
        for (final row in answers)
          if (row.result == _notFound) row.email,
      ]);
    });
  }, skip: skip);
}

List<_ContactResult> _readResults(
  Map<String, Object?> reply,
  List<String> emails,
) {
  expect(reply['isError'], isNot(true), reason: jsonEncode(reply));
  final structured = reply['structuredContent'];
  expect(structured, {'results': hasLength(emails.length)});
  final rows =
      (structured! as Map<String, Object?>)['results']! as List<Object?>;
  return [
    for (final (index, email) in emails.indexed) _readRow(rows[index], email),
  ];
}

_ContactResult _readRow(Object? value, String email) {
  expect(value, {
    'email': email,
    'result': isIn([_onTentura, _notFound, _unknown]),
  });
  final row = value! as Map<String, Object?>;
  return (email: email, result: row['result']! as String);
}

List<String> _absentEmails(String prefix, int count) =>
    List.generate(count, (index) => '$prefix-$index@example.com');

Future<void> _insertAccount(
  OAuthAuthorizeFixture db,
  String id,
  int number,
) async {
  await db.query(
    'INSERT INTO public."user" (id, display_name, public_key) '
    'VALUES (@id, @id, @key)',
    {
      'id': id,
      'key': pgTestPublicKey('${number ~/ 9}mcp-contact-check', number % 9 + 1),
    },
  );
}

Future<void> _setQuotaDay(OAuthAuthorizeFixture db, String day) async {
  // Pin database quota accounting independently of cache age and wall time.
  await db.writer.execute('''
CREATE OR REPLACE FUNCTION public.utc_today() RETURNS date
LANGUAGE sql STABLE AS \$\$ SELECT DATE '$day' \$\$
''');
}
