@Tags(['pg', 'multi-connection'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shelf_plus/shelf_plus.dart';
import 'package:test/test.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_wait.dart';
import '../client/agent_client_pg_fixture.dart';
import 'oauth_authorize_pg_fixture.dart';
import 'oauth_page_test_support.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_OAUTH_AUTHORIZE_DECISION_TEST_DB',
    defaultNamePrefix: 'tentura_test_oauth_authorize_post',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late OAuthAuthorizeFixture fixture;
  late String issuer;
  setUpAll(() async {
    fixture = await OAuthAuthorizeFixture.start(
      target,
      setUpDatabase: (target) =>
          setUpAgentClientDatabase(target, maxConnectionCount: 2),
    );
    issuer = await fixture.issuer();
  });
  setUp(() => fixture.reset());

  Future<Map<String, String>> expectRedirect(
    Response response, {
    String state = authorizeState,
    String? error,
  }) async {
    expect(
      response.statusCode,
      302,
      reason:
          'a valid decision must redirect to the client: '
          '${await response.readAsString()}',
    );
    final location = response.headers['location'];
    expect(location, isNotNull);
    final destination = Uri.parse(location!);
    final query = Map<String, String>.of(destination.queryParameters);
    expect(query.remove('state'), state);
    expect(query.remove('iss'), issuer);
    expect(query.remove('error'), error);
    final code = query.remove('code');
    expect(code, error == null ? isNotEmpty : isNull);
    expect(
      destination.replace(queryParameters: query),
      Uri.parse(authorizeRedirect),
    );
    return destination.queryParameters;
  }

  Future<void> expectRefused(Response response) async {
    expect(
      response.statusCode,
      inInclusiveRange(400, 499),
      reason: await response.readAsString(),
    );
  }

  Future<Response> approve(
    BrowserSession session,
    Consent consent, {
    List<String> scopes = authorizeScopes,
  }) => fixture.decide(
    tx: consent.tx,
    session: session,
    csrf: consent.csrf,
    scopes: scopes,
    originHeader: fixture.origin,
  );

  Future<void> expectFreshApproval(BrowserSession session) async {
    const state = 'valid approval after refusal';
    final consent = await fixture.consent(session, state: state);
    await expectRedirect(await approve(session, consent), state: state);
    await fixture.expectIssued(grants: 1, codes: 1);
  }

  group('OAuth consent decision', () {
    test(
      'refuses missing and wrong CSRF tokens and consumes approval once',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);
        for (final csrf in [null, '${consent.csrf}-wrong']) {
          await expectRefused(
            await fixture.decide(
              tx: consent.tx,
              session: session,
              csrf: csrf,
              originHeader: fixture.origin,
            ),
          );
          await fixture.expectIssued(grants: 0, codes: 0);
        }

        await expectRedirect(await approve(session, consent));
        await fixture.expectIssued(grants: 1, codes: 1);
        await expectRefused(await approve(session, consent));
        await fixture.expectIssued(grants: 1, codes: 1);
      },
    );

    test(
      'gives concurrent submissions of one approval only one code and grant',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);

        var pending = Future<List<Response>>.value([]);
        try {
          await fixture.writer.runTx((blocker) async {
            // Allow the consent reads, but hold both claims before either can
            // consume the consent. A single-connection pool can't get here.
            await blocker.execute(
              'LOCK TABLE public.oauth_authorize_tx IN SHARE MODE',
            );
            var finished = false;
            pending = Future.wait([
              for (var i = 0; i < 2; i++)
                approve(session, consent).whenComplete(() => finished = true),
            ])..ignore();

            final elapsed = Stopwatch()..start();
            while (!finished && elapsed.elapsed < kStableStateWait) {
              final waiting = await blocker.execute('''
SELECT count(DISTINCT pid)
FROM pg_locks
WHERE database = (SELECT oid FROM pg_database WHERE datname = current_database())
  AND relation = 'public.oauth_authorize_tx'::regclass
  AND NOT granted
''');
              if (waiting.single.single == 2) return;
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            fail(
              'Both approvals must wait in PostgreSQL on separate connections',
            );
          });
        } finally {
          // Drain both requests after unlocking without masking a barrier
          // failure. On success, the await below propagates request errors.
          await pending.onError<Object>((_, _) => []);
        }

        final results = await pending;
        final redirects = results.where(
          (response) => response.statusCode == 302,
        );
        expect(
          redirects,
          hasLength(1),
          reason: 'decision HTTP statuses: ${results.map((r) => r.statusCode)}',
        );
        await expectRedirect(redirects.single);
        await expectRefused(results.singleWhere((r) => r.statusCode != 302));
        await fixture.expectIssued(grants: 1, codes: 1);
      },
      timeout: Timeout(kStableStateWait + kCompletionWait),
    );

    test(
      'Allow grants discussion reading only when the user ticks it',
      () async {
        Future<Object?> grantedScopes({
          required bool tickDiscussionRead,
        }) async {
          final session = await fixture.session();
          final page = await expectOAuthHtml(
            await fixture.authorize(session: session),
          );
          final discussionRead = consentScopes(page).singleWhere(
            (box) => box.attributes['value'] == 'discussions.read',
          );
          if (tickDiscussionRead) discussionRead.attributes['checked'] = '';
          final submit = page.querySelector(
            '[name="decision"][value="approve"]',
          );
          expect(submit, isNotNull, reason: 'the Allow submit control');
          final form = RenderedOAuthForm.fromSubmit(
            page,
            submit!,
            Uri.parse(fixture.origin).resolve('/oauth/authorize'),
          );
          await expectRedirect(await form.send(fixture, session));
          final grants = await fixture.query(
            'SELECT scopes FROM public.agent_grant',
          );
          return grants.single.single;
        }

        final defaults = await grantedScopes(tickDiscussionRead: false);
        await fixture.reset();
        final optedIn = await grantedScopes(tickDiscussionRead: true);

        expect(
          {'unchanged': defaults, 'discussion read ticked': optedIn},
          {
            'unchanged': unorderedEquals(
              authorizeScopes.where((scope) => scope != 'discussions.read'),
            ),
            'discussion read ticked': unorderedEquals(authorizeScopes),
          },
        );
      },
    );

    test('grants only the six scopes still selected at approval', () async {
      const selected = [
        'tentura.read',
        'discussions.read',
        'discussions.write',
        'people.write',
        'requests.write',
        'trust.write',
      ];
      final session = await fixture.session();
      final consent = await fixture.consent(session);
      final request = await fixture.query(
        'SELECT scopes FROM public.oauth_authorize_tx',
      );
      expect(request.single.single, unorderedEquals(authorizeScopes));

      await expectRedirect(await approve(session, consent, scopes: selected));
      await fixture.expectIssued(grants: 1, codes: 1);
      final grants = await fixture.query(
        'SELECT scopes FROM public.agent_grant',
      );
      expect(grants.single.single, unorderedEquals(selected));
    });

    test(
      'refuses a transaction that has never been bound to a session',
      () async {
        final session = await fixture.session();
        await expectAuthorizeAccepted(await fixture.authorize());
        final transactions = await fixture.query(
          'SELECT id::text, session_id FROM public.oauth_authorize_tx',
        );
        final tx = transactions.single[0]! as String;
        expect(transactions.single[1], isNull);

        await expectRefused(
          await fixture.decide(
            tx: tx,
            session: session,
            csrf: 'guessed-csrf',
            originHeader: fixture.origin,
          ),
        );
        await fixture.expectIssued(grants: 0, codes: 0);
        expect(
          await fixture.query(
            'SELECT id::text, session_id FROM public.oauth_authorize_tx',
          ),
          [
            [tx, null],
          ],
        );
        await expectFreshApproval(session);
      },
    );

    test(
      'refuses the CSRF token from another session for the same account',
      () async {
        final first = await fixture.session();
        final second = await fixture.session();
        expect(second.id, isNot(first.id));
        final consent = await fixture.consent(first);

        await expectRefused(await approve(second, consent));
        await fixture.expectIssued(grants: 0, codes: 0);
        await expectFreshApproval(second);
      },
    );

    test(
      'refuses an authenticated decision from a cross-site origin',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);

        await expectRefused(
          await fixture.decide(
            tx: consent.tx,
            session: session,
            csrf: consent.csrf,
            originHeader: 'https://other.example.test',
            fetchSite: 'cross-site',
          ),
        );
        await fixture.expectIssued(grants: 0, codes: 0);
        await expectFreshApproval(session);
      },
    );

    test(
      'redirects with code, state and issuer and keeps a separate grant for each approval',
      () async {
        final session = await fixture.session();
        const firstScopes = ['tentura.read', 'people.write'];
        final first = await fixture.consent(session);
        final redirect = await expectRedirect(
          await approve(session, first, scopes: firstScopes),
        );
        await fixture.expectIssued(grants: 1, codes: 1);

        final firstResult = await fixture.query(
          'SELECT * FROM public.agent_grant',
        );
        final firstGrant = firstResult.single.toColumnMap();
        expect(firstGrant['user_id'], session.user);
        expect(firstGrant['client_id'], fixture.clientId);
        expect(firstGrant['resource'], fixture.resource);
        expect(firstGrant['scopes'], unorderedEquals(firstScopes));
        expect(firstGrant['policy'], authorizePolicy);
        expect(
          firstGrant['terms_version'],
          isA<String>().having((v) => v.trim(), 'version', isNotEmpty),
        );
        expect(firstGrant['created_at'], isA<DateTime>());
        final code = await fixture.query(
          'SELECT grant_id FROM public.agent_auth_code WHERE code_hash = @hash',
          {'hash': sha256.convert(utf8.encode(redirect['code']!)).toString()},
        );
        expect(code.single.single, firstGrant['id']);

        const state = 'another approval';
        const secondScopes = ['tentura.read', 'trust.write'];
        final second = await fixture.consent(session, state: state);
        await expectRedirect(
          await approve(session, second, scopes: secondScopes),
          state: state,
        );
        await fixture.expectIssued(grants: 2, codes: 2);
        final grants = (await fixture.query(
          'SELECT * FROM public.agent_grant',
        )).map((row) => row.toColumnMap());
        expect(
          grants.singleWhere((grant) => grant['id'] == firstGrant['id']),
          firstGrant,
        );
        final secondGrant = grants.singleWhere(
          (grant) => grant['id'] != firstGrant['id'],
        );
        expect(secondGrant['client_id'], fixture.clientId);
        expect(secondGrant['user_id'], session.user);
        expect(secondGrant['scopes'], unorderedEquals(secondScopes));
      },
    );

    test(
      'denial redirects with access_denied and prevents a later approval',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);
        await expectRedirect(
          await fixture.decide(
            tx: consent.tx,
            session: session,
            csrf: consent.csrf,
            decision: 'deny',
            originHeader: fixture.origin,
          ),
          error: 'access_denied',
        );
        await fixture.expectIssued(grants: 0, codes: 0);
        await expectRefused(await approve(session, consent));
        await fixture.expectIssued(grants: 0, codes: 0);
      },
    );

    test(
      'refuses a decision after the authorization transaction expires',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);
        await fixture.query(
          "UPDATE public.oauth_authorize_tx SET expires_at = now() - interval '1 minute' "
          'WHERE id = @tx::uuid',
          {'tx': consent.tx},
        );

        await expectRefused(await approve(session, consent));
        await fixture.expectIssued(grants: 0, codes: 0);
        await expectFreshApproval(session);
      },
    );

    for (final (label, update) in const [
      ('has been revoked', 'revoked_at = now()'),
      ('has expired', "expires_at = now() - interval '1 minute'"),
    ]) {
      test(
        'refuses consent when its bound browser session $label',
        () async {
          final session = await fixture.session();
          final consent = await fixture.consent(session);
          await fixture.query(
            'UPDATE public.account_session SET $update WHERE id = @id',
            {'id': session.id},
          );

          await expectRefused(await approve(session, consent));
          await fixture.expectIssued(grants: 0, codes: 0);
          await expectFreshApproval(await fixture.session());
        },
      );
    }

    test(
      'accepts a same-origin Origin header without Fetch Metadata',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);

        await expectRedirect(
          await fixture.decide(
            tx: consent.tx,
            session: session,
            csrf: consent.csrf,
            originHeader: fixture.origin,
          ),
        );
        await fixture.expectIssued(grants: 1, codes: 1);
      },
    );

    test(
      'requires origin evidence and accepts same-origin Fetch Metadata on its own',
      () async {
        final session = await fixture.session();
        final consent = await fixture.consent(session);

        await expectRefused(
          await fixture.decide(
            tx: consent.tx,
            session: session,
            csrf: consent.csrf,
          ),
        );
        await fixture.expectIssued(grants: 0, codes: 0);

        await expectRedirect(
          await fixture.decide(
            tx: consent.tx,
            session: session,
            csrf: consent.csrf,
            fetchSite: 'same-origin',
          ),
        );
        await fixture.expectIssued(grants: 1, codes: 1);
      },
    );
  });
}
