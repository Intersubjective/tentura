@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/disposable_pg_target.dart';
import '../token/oauth_token_pg_fixture.dart';
import 'mcp_confirmation_pg_fixture.dart' show expectConfirmationRequired;
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_MCP_PHANTOM_FEEDBACK_TEST_DB',
    defaultNamePrefix: 'tentura_test_mcp_phantom_feedback',
  );
  final skip = await pgSkipReason(target);

  group('MCP feedback for changes to saved people', () {
    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String owner;
    late String token;

    setUpAll(() async {
      harness = McpPgFixture(
        await startTokenFixture(
          target,
          contactMatchHmacKeys: '1:phantom-feedback-test-key',
        ),
        requestContext: const {},
      );
      people = PeopleReadPgFixture(harness);
    });

    setUp(() async {
      await harness.oauth.reset();
      owner = await people.createUser('Field owner');
      token = await people.token(owner, scopes: tokenScopes);
    });

    Future<http.Response> call(String name, JsonObject arguments) =>
        callPeopleReadTool(harness, token, name, arguments);

    Future<http.Response> prepare(
      String operation,
      String person,
      String request, {
      bool confirm = false,
    }) => call('tentura_invites_prepare', {
      'operation_id': operation,
      'person_ids': [person],
      'request_id': request,
      if (confirm) 'confirm': true,
    });

    // Naming a Request queues its share, which needs requests.write too.
    Future<void> allowRequestShares() async => token = await people.token(
      owner,
      scopes: [...tokenScopes, 'requests.write'],
    );

    Future<bool> pendingShare(String person, String request) async =>
        (await harness.oauth.query(
          '''
SELECT 1 FROM public.phantom_pending_forward
WHERE sender_id = @owner AND phantom_id = @person
  AND beacon_id = @request AND state = 'pending'
''',
          {'owner': owner, 'person': person, 'request': request},
        )).isNotEmpty;

    test(
      'an invite for a new recipient with my own Request carries the Request '
      'in the link or queues its share',
      () async {
        await allowRequestShares();
        final person = await people.createPhantom(owner, 'Sam');
        const title = 'Plant trees in the park';
        final request = await people.createRequest(owner, title);
        // No previous forward or invitation. The grant requires confirmation
        // for outward tools, so follow the challenge before reading the draft.
        final first = await prepare('prepare-park-invite', person, request);
        expect(expectConfirmationRequired(first), 'prepare-park-invite');
        final response = await prepare(
          'prepare-park-invite',
          person,
          request,
          confirm: true,
        );
        // The caller's own open Request is shareable: refusing it is wrong.
        final output = readToolOutput(response);
        final row = jsonRows(output['results']).single;
        expect(row['person_id'], person);
        expect(row['reason'], isNull, reason: response.body);
        final queued = await pendingShare(person, request);
        final link = row['link'] is String
            ? Uri.parse(row['link']! as String)
            : null;
        final linked =
            link != null &&
            RegExp(r'^/invite/[^/]+$').hasMatch(link.path) &&
            link.queryParameters['r'] == request;
        // The Request is carried by the link that opens it, by a queued share
        // delivered on signup, or by both: a person's link gets ?r= from its
        // pending share. Neither means it was dropped.
        expect(
          queued || linked,
          isTrue,
          reason:
              'queued share: $queued, link with r=$request: $linked; '
              '${response.body}',
        );
        if (linked) {
          expect(
            row['request_title'],
            anyOf(title, containsPair('text', title)),
            reason: response.body,
          );
        }
      },
    );

    test(
      'an invite with a Request the caller cannot share is refused, '
      'naming the Request',
      () async {
        await allowRequestShares();
        final person = await people.createPhantom(owner, 'Sam');
        // Well-formed, but no such Request exists.
        final request = generateId('B');
        Future<void> expectRefused(http.Response response) async {
          if (jsonDecode(response.body) case {
            'error': final JsonObject error,
          }) {
            requireRpcError(response, -32602);
            expect(
              error['message'],
              matches(RegExp(r'\bRequest\b|request_id')),
              reason: response.body,
            );
          } else {
            final result = requireResult(response);
            expect(result['isError'], isTrue, reason: response.body);
            expect(
              jsonEncode([result['content'], result['structuredContent']]),
              matches(RegExp(r'\bRequest\b|request_id')),
              reason: response.body,
            );
          }
          expect(response.body, isNot(contains('/invite/')));
          expect(await pendingShare(person, request), isFalse);
        }

        // Validation may refuse before the challenge; otherwise the confirmed
        // retry must be refused. A draft that silently drops it never passes.
        final first = await prepare('prepare-missing-request', person, request);
        final body = jsonDecode(first.body) as JsonObject;
        final challenged =
            ((body['result'] as JsonObject?)?['structuredContent']
                as JsonObject?)?['code'] ==
            'confirmation_required';
        if (!challenged) return expectRefused(first);
        await expectRefused(
          await prepare(
            'prepare-missing-request',
            person,
            request,
            confirm: true,
          ),
        );
      },
    );

    group('Removing a person under negative-only confirmation', () {
      late String person;

      setUp(() async {
        await harness.oauth.query(
          '''
UPDATE public.agent_grant
SET policy = policy || '{"confirm_mode":"negative_only"}'::jsonb
WHERE user_id = @owner
''',
          {'owner': owner},
        );
        person = await people.createPhantom(owner, 'Robin');
      });

      Future<http.Response> remove({bool confirm = false}) => call(
        'tentura_person_remove',
        {
          'operation_id': 'remove-robin',
          'person_id': person,
          if (confirm) 'confirm': true,
        },
      );

      Future<bool> saved() async => (await harness.oauth.query(
        'SELECT 1 FROM public.phantom WHERE owner_id = @owner AND id = @id',
        {'owner': owner, 'id': person},
      )).isNotEmpty;

      test(
        'the challenge explains the confirm flag and its matching retry deletes the person',
        () async {
          final challenge = await remove();
          expect(expectConfirmationRequired(challenge), 'remove-robin');
          expect(await saved(), isTrue);

          final receipt = readToolOutput(await remove(confirm: true));
          expect(receipt['person_id'], person);
          expect(await saved(), isFalse);
          expect(
            challenge.body,
            matches(
              RegExp(r'\bconfirm\b.{0,30}\btrue\b', caseSensitive: false),
            ),
            reason:
                'Tell the caller to repeat this operation with confirm: true',
          );
        },
      );

      test(
        'a confirmation without a pending removal explains how to start one',
        () async {
          final response = await remove(confirm: true);
          expect(await saved(), isTrue);
          final result = requireResult(response);
          expect(result['isError'], isTrue);
          expect(
            response.body,
            matches(
              RegExp(
                r'\b(without|omit\w*|leave out|drop)\b.{0,20}\bconfirm\b'
                r'|\bconfirm\b\W{0,6}(=|:|to|set to)?\W{0,6}\bfalse\b',
                caseSensitive: false,
              ),
            ),
            reason:
                'Tell the caller to start with a call without confirm '
                '(or confirm: false); a bare refusal does not say how to '
                'recover',
          );
        },
      );
    });

    // people_add is a private write even under all_outward. It takes an
    // operation ID, not a confirmation flag or a prior contacts_check call.
    Future<http.Response> add(String email) => call('tentura_people_add', {
      'operation_id': generateId('op'),
      'rows': [
        {
          'name': 'My saved contact',
          'emails': [email],
        },
      ],
    });

    Future<String> verified(String email, {required bool visible}) async {
      final id = await people.createUser('Private account name');
      final hash = getIt<Env>().contactMatchKeyRing.hashNormalizedEmailForWrite(
        email,
      );
      await harness.oauth.query(
        '''
INSERT INTO public.account_verified_contact
  (id, account_id, kind, value, last_source, match_hmac, hmac_key_version)
VALUES (@contact, @id, 'email', @email, 'email', decode(@hash, 'hex'), @version)
''',
        {
          'contact': generateId('V'),
          'id': id,
          'email': email,
          'hash': [
            for (final byte in hash.digest.bytes)
              byte.toRadixString(16).padLeft(2, '0'),
          ].join(),
          'version': hash.version,
        },
      );
      await harness.oauth.query(
        'INSERT INTO public.user_privacy_setting (user_id, enabled) '
        'VALUES (@id, @visible)',
        {'id': id, 'visible': visible},
      );
      return id;
    }

    test(
      'adding an email already on Tentura gives the invite hint without '
      'identifying the account',
      () async {
        const email = 'discoverable@example.com';
        final matchedId = await verified(email, visible: true);
        final matched = (await harness.oauth.query(
          'SELECT public_key FROM public."user" WHERE id = @id',
          {'id': matchedId},
        )).single;
        const hint = 'Already on Tentura - send them an invite yourself.';
        final wholeHint = matches(
          RegExp(r'^Already on Tentura [-–—] send them an invite yourself\.$'),
        );
        final response = await add(email);
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        // The structured row for this contact carries the hint as one whole
        // per-row message (UI import M5 keeps the saved person and marks it),
        // not as a phrase somewhere in prose.
        final output = result['structuredContent']! as JsonObject;
        final rows = [
          for (final list in output.values)
            if (list is List<Object?>) ...jsonRows(list),
        ].where((row) => row['rowIndex'] == 0).toList();
        expect(rows, hasLength(1), reason: response.body);
        final messages = rows.single.entries
            .where((field) => field.key != 'id' && field.value is String)
            .map((field) => field.value);
        expect(
          messages.where((message) => wholeHint.matches(message, {})),
          hasLength(1),
          reason: 'Row 0 must carry "$hint" as a field: ${response.body}',
        );
        // The text the model reads carries it too.
        expect(
          jsonEncode(result['content']),
          contains('send them an invite yourself.'),
          reason: response.body,
        );
        // The hint is the only thing the caller learns about the account.
        for (final secret in [
          matchedId,
          'Private account name',
          if (matched[0] case final String publicKey) publicKey,
        ]) {
          expect(response.body, isNot(contains(secret)));
        }
        expect(
          response.body,
          isNot(
            matches(
              RegExp(
                '"(user_id|account_id|profile_id|matched_user|user|account|'
                r'profile|avatar|image_id|has_picture)"\s*:',
              ),
            ),
          ),
          reason: 'No account-linked field may appear in the add result',
        );
      },
    );

    // Issue-781 plan §9 (M5): only accounts whose "People who have my email
    // can see I'm on Tentura" setting is ON match; the UI import gives no hint
    // otherwise, so the MCP tool must not either.
    test(
      'adding an email of a hidden or unknown account gives no on-Tentura hint',
      () async {
        const hidden = 'private@example.com';
        final hiddenId = await verified(hidden, visible: false);
        for (final email in [hidden, 'absent@example.com']) {
          final response = await add(email);
          final result = requireResult(response);
          expect(result['isError'], isNot(true), reason: response.body);
          expect(response.body, isNot(contains(hiddenId)));
          expect(response.body, isNot(contains('Private account name')));
          expect(response.body, isNot(contains('Already on Tentura')));
        }
      },
    );

    test(
      'adding a person without tags adds no tag the result does not name',
      () async {
        final response = await add('new-contact@example.com');
        final result = requireResult(response);
        expect(result['isError'], isNot(true), reason: response.body);
        final output = result['structuredContent']! as JsonObject;
        final id = jsonRows(output['created']).single['id']! as String;
        final person = readToolOutput(
          await call(personGetTool, {'person_id': id}),
        );
        expect(person['id'], id);
        // This owner had no tags before the call. Check what is actually
        // visible in the Field, not just what the write receipt claims.
        final tags = readToolOutput(await call(tagsListTool, {}));
        final names = jsonRows(tags['tags']).map(
          (tag) => (tag['name']! as JsonObject)['text'],
        );
        // Either no tag was added, or every added tag is named in the result
        // the caller reads (the tool's text and structured output).
        final described = jsonEncode([
          result['content'],
          result['structuredContent'],
        ]);
        expect(
          names.where((name) => !described.contains('$name')),
          isEmpty,
          reason:
              'An unrequested tag must be absent or named in the result: '
              '${response.body}',
        );
      },
    );
  }, skip: skip);
}
