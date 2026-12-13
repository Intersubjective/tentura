@Tags(['pg'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import '../../../tool/mcp_conformance/probe.dart';
import 'mcp_confirmation_pg_fixture.dart' show expectConfirmationRequired;
import 'mcp_people_read_pg_fixture.dart' show JsonObject;
import 'mcp_pg_fixture.dart';

const _tool = 'tentura_profile_update';
const _owner = 'Uoauthbrowser';

Future<void> main() => McpPgFixture.register('profile_update', (fixture) {
  group('Editing your profile through MCP', () {
    setUp(() async {
      final oauth = fixture().oauth;
      await oauth.query(
        '''
UPDATE public."user"
SET display_name = 'Garden organizer', description = 'Original bio',
    handle = 'garden_organizer'
WHERE id = @owner
''',
        {'owner': _owner},
      );
      await oauth.query(
        '''
INSERT INTO public.user_privacy_setting (user_id, enabled)
VALUES (@owner, false)
ON CONFLICT (user_id) DO UPDATE SET enabled = EXCLUDED.enabled
''',
        {'owner': _owner},
      );
      await oauth.query(
        '''
INSERT INTO public.account_credential (id, account_id, type, identifier)
VALUES ('Cprofile', @owner, 'email_otp', 'organizer@example.com')
ON CONFLICT (id) DO NOTHING
''',
        {'owner': _owner},
      );
    });

    Future<JsonObject> profile() async {
      final rows = await fixture().oauth.query(
        '''
SELECT u.display_name, u.description, u.handle,
       COALESCE(p.enabled, true) AS discoverability, c.identifier AS email
FROM public."user" AS u
LEFT JOIN public.user_privacy_setting AS p ON p.user_id = u.id
LEFT JOIN public.account_credential AS c
  ON c.account_id = u.id AND c.type = 'email_otp'
WHERE u.id = @owner
''',
        {'owner': _owner},
      );
      return rows.single.toColumnMap();
    }

    Future<String> issue({
      List<String> scopes = const ['profile.write'],
      bool requireConfirmation = false,
    }) async {
      final harness = fixture();
      final issued = await harness.issue(scopes: scopes);
      if (!requireConfirmation) {
        final rows = await harness.oauth.query(
          '''
UPDATE public.agent_grant
SET policy = jsonb_set(policy, '{confirm_mode}', '"none"'::jsonb)
WHERE user_id = @owner
RETURNING policy->>'confirm_mode'
''',
          {'owner': _owner},
        );
        expect(rows.single.single, 'none');
      }
      return issued.access;
    }

    Future<http.Response> update(String token, JsonObject arguments) =>
        fixture().probe.post(
          'tools/call',
          token: token,
          revision: '2025-11-25',
          params: {'name': _tool, 'arguments': arguments},
        );

    void expectApplied(http.Response response) {
      expect(
        requireResult(response)['isError'],
        isNot(true),
        reason: response.body,
      );
    }

    test(
      'updates display name and turns email discoverability on and off',
      () async {
        final token = await issue();
        final before = await profile();
        for (final (operation, name, discoverability) in [
          ('turn-on', 'Garden coordinator', true),
          ('turn-off', 'Community gardener', false),
        ]) {
          expectApplied(
            await update(token, {
              'operation_id': operation,
              'display_name': name,
              'discoverability': discoverability,
            }),
          );
          expect(await profile(), {
            ...before,
            'display_name': name,
            'discoverability': discoverability,
          });
        }
      },
    );

    test('updates the stored bio and handle together', () async {
      final token = await issue();
      final before = await profile();
      expectApplied(
        await update(token, {
          'operation_id': 'edit-bio-and-handle',
          'bio': 'New bio',
          'handle': 'new_handle',
        }),
      );
      expect(await profile(), {
        ...before,
        'description': 'New bio',
        'handle': 'new_handle',
      });
    });

    test('a bio-only edit preserves omitted profile fields', () async {
      final token = await issue();
      final before = await profile();
      expectApplied(
        await update(token, {
          'operation_id': 'edit-only-bio',
          'bio': 'Only bio',
        }),
      );
      expect(await profile(), {...before, 'description': 'Only bio'});
    });

    test(
      'rejects a malformed handle without applying the other edits',
      () async {
        final token = await issue();
        final before = await profile();
        const edits = {'display_name': 'New name', 'bio': 'Changed bio'};
        final rejected = await update(token, {
          ...edits,
          'operation_id': 'bad-handle',
          'handle': 'A!',
        });
        expect(await profile(), before);
        expect(rejected.statusCode, 200, reason: rejected.body);
        expect(
          jsonDecode(rejected.body),
          allOf(
            containsPair('jsonrpc', '2.0'),
            containsPair('id', probeId),
            anyOf(
              allOf(
                isNot(contains('result')),
                containsPair(
                  'error',
                  allOf(
                    containsPair('code', isA<int>()),
                    containsPair('message', isA<String>()),
                  ),
                ),
              ),
              allOf(
                isNot(contains('error')),
                containsPair('result', containsPair('isError', isTrue)),
              ),
            ),
          ),
          reason:
              'A malformed handle must return an error, not a successful no-op.',
        );
        // A valid handle on the same tool must work; an unknown tool also
        // returns a JSON-RPC error, but cannot distinguish these two requests.
        expectApplied(
          await update(token, {
            ...edits,
            'operation_id': 'valid-handle',
            'handle': 'garden_coordinator',
          }),
        );
        expect(await profile(), {
          ...before,
          'display_name': edits['display_name'],
          'description': edits['bio'],
          'handle': 'garden_coordinator',
        });
      },
    );

    for (final (field, value) in [
      ('unknown_field', 'not supported'),
      ('email', 'replacement@example.com'),
      ('password', 'not-a-real-password'),
      ('delete_account', true),
    ]) {
      test('refuses $field without changing the account or profile', () async {
        final token = await issue();
        final before = await profile();
        expect(before['email'], 'organizer@example.com');
        const edits = {
          'display_name': 'New name',
          'bio': 'Changed bio',
          'handle': 'garden_coordinator',
          'discoverability': true,
        };
        final rejected = await update(token, {
          ...edits,
          'operation_id': 'extra-field',
          field: value,
        });
        expect(await profile(), before);
        requireRpcError(rejected, -32602);
        // Without this control, an unregistered tool would pass with -32602.
        expectApplied(
          await update(token, {
            ...edits,
            'operation_id': 'allowed-fields-only',
          }),
        );
      });
    }

    test(
      'challenges a people-only grant for profile.write without saving',
      () async {
        final token = await issue(scopes: ['people.write']);
        final before = await profile();
        final denied = await update(token, {
          'operation_id': 'missing-scope',
          'display_name': 'Unauthorized name',
        });
        expect(await profile(), before);
        requireInsufficientScope(denied, 'profile.write');
      },
    );

    test(
      'saves an outward edit only after confirmation of the same operation',
      () async {
        final token = await issue(requireConfirmation: true);
        final before = await profile();
        const arguments = {
          'operation_id': 'confirm-profile-edit',
          'display_name': 'Confirmed name',
        };
        final pending = await update(token, arguments);
        expect(await profile(), before);
        final operation = expectConfirmationRequired(pending);
        expect(operation, arguments['operation_id']);
        expectApplied(
          await update(token, {
            ...arguments,
            'operation_id': operation,
            'confirm': true,
          }),
        );
        expect(await profile(), {...before, 'display_name': 'Confirmed name'});
      },
    );
  });
});
